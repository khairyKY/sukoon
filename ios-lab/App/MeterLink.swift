import Combine
import CoreBluetooth
import CryptoKit
import Foundation
import SukoonCore

/// Finds and reads standard Bluetooth glucose meters for the signed-in user's logbook.
@MainActor
final class MeterLink: NSObject, ObservableObject {
    static let shared = MeterLink()

    @Published private(set) var state = MeterState()
    @Published private(set) var saveFailed = false

    /// The next radio operation, once Bluetooth is ready and the old connection has closed.
    private enum Request { case search, connect }

    /// The procedures on the current connection.
    private enum Transfer { case none, subscribing, count, records, complete }

    private static let service = bluetoothID(GlucoseProfile.service)
    private static let measurement = bluetoothID(GlucoseProfile.measurement)
    private static let context = bluetoothID(GlucoseProfile.context)
    private static let racp = bluetoothID(GlucoseProfile.racp)

    private let defaults = UserDefaults.standard
    private weak var app: AppModel?
    private var changes: AnyCancellable?
    private var owner: UUID?
    private var pairedAddress: String?
    private var lastSequence = -1

    private var central: CBCentralManager?
    private var device: CBPeripheral?
    private var closing = false
    private var foundDevices: [String: CBPeripheral] = [:]
    private var pending: Request?
    private var timeout: Task<Void, Never>?

    private var transfer = Transfer.none
    private var subscriptions: [CBCharacteristic] = []
    private var control: CBCharacteristic?
    private var requestedRange = false
    private var tests: [Int: GlucoseProfile.Measurement] = [:]
    private var meals: [Int: GlucoseProfile.Meal] = [:]

    private override init() { super.init() }

    /// The meter page calls this on entry. Call it at app startup to resume an existing pairing without opening the page.
    func start(_ app: AppModel) {
        if self.app !== app {
            self.app = app
            changes = app.objectWillChange.sink { [weak self] _ in
                Task { @MainActor in self?.updateAccount() }
            }
        }
        updateAccount()
    }

    func search() {
        updateAccount()
        guard owner != nil else { return }
        foundDevices.removeAll()
        saveFailed = false
        state = MeterSync.search(state, scannerAvailable: true, allowed: true)
        queue(.search)
    }

    func pair(_ meter: MeterState.FoundMeter) {
        updateAccount()
        guard let owner else { return }
        guard foundDevices[meter.address] != nil else { return fail("meter_err_bluetooth") }
        if meter.address != pairedAddress {
            defaults.removeObject(forKey: pairingKey(owner))
            pairedAddress = nil
            lastSequence = -1
            state = MeterSync.pair(state, address: meter.address, name: meter.name, deviceAvailable: true)
        } else {
            state.name = meter.name
            state.found = []
        }
        syncNow()
    }

    func syncNow() {
        updateAccount()
        guard owner != nil, let address = state.address else { return }
        saveFailed = false
        state.error = nil
        state.phase = address == pairedAddress ? .waiting : .pairing
        queue(.connect)
    }

    func forget() {
        updateAccount()
        guard let owner else { return }
        pending = nil
        stopWork()
        defaults.removeObject(forKey: pairingKey(owner))
        foundDevices.removeAll()
        pairedAddress = nil
        lastSequence = -1
        saveFailed = false
        state = MeterSync.forget(state)
    }

    private var currentOwner: UUID? {
        guard let app, app.signedIn == true, app.own, !app.source.isMadeUp else { return nil }
        return app.me
    }

    private func updateAccount() {
        let next = currentOwner
        guard owner != next else { return }
        pending = nil
        stopWork()
        owner = next
        foundDevices.removeAll()
        pairedAddress = nil
        lastSequence = -1
        saveFailed = false
        state = MeterState()

        guard let next, let kept = defaults.object(forKey: pairingKey(next)) else { return }
        guard let saved = kept as? [String: Any],
              let address = saved["id"] as? String, UUID(uuidString: address) != nil else {
            return fail("meter_err_bluetooth")
        }
        pairedAddress = address
        let sequence = saved["sequence"] as? Int ?? -1
        lastSequence = (-1...Int(UInt16.max)).contains(sequence) ? sequence : -1
        state = MeterState(address: address, name: saved["name"] as? String, phase: .waiting,
                           hasService: saved["service"] as? Bool, onMeter: saved["count"] as? Int,
                           lastSync: saved["sync"] as? Date, imported: saved["imported"] as? Int ?? 0)
        queue(.connect)
    }

    private func pairingKey(_ owner: UUID) -> String { "meter.pairing.\(owner.uuidString)" }

    private func keepPairing() {
        guard let owner, owner == currentOwner, let address = pairedAddress, address == state.address else { return }
        var saved: [String: Any] = ["id": address, "name": state.name ?? S("meter_title"),
                                    "sequence": lastSequence, "imported": state.imported]
        saved["service"] = state.hasService
        saved["count"] = state.onMeter
        saved["sync"] = state.lastSync
        defaults.set(saved, forKey: pairingKey(owner))
    }

    private func queue(_ request: Request) {
        pending = request
        stopWork()
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
        runPending()
    }

    private func runPending() {
        guard let central, let request = pending, owner != nil, owner == currentOwner else { return }
        switch central.state {
        case .unknown, .resetting: return
        case .unauthorized: return fail("meter_err_permission")
        case .poweredOn: break
        default: return fail("meter_err_bluetooth")
        }
        guard device == nil else { return }
        pending = nil
        switch request {
        case .search:
            central.scanForPeripherals(withServices: [Self.service])
            later(MeterSync.searchFor) { $0.endSearch() }
        case .connect:
            guard let address = state.address, let id = UUID(uuidString: address),
                  let peer = foundDevices[address] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
                return fail("meter_err_bluetooth")
            }
            device = peer
            peer.delegate = self
            if state.phase == .pairing { watchTransfer() }
            if peer.state == .connected { connected(peer) } else { central.connect(peer) }
        }
    }

    private func endSearch() {
        central?.stopScan()
        state = MeterSync.stopSearch(state)
        if state.address == pairedAddress, pairedAddress != nil {
            state.phase = .waiting
            queue(.connect)
        }
    }

    private func stopWork() {
        timeout?.cancel()
        timeout = nil
        if central?.isScanning == true { central?.stopScan() }
        transfer = .none
        subscriptions.removeAll()
        control = nil
        tests.removeAll()
        meals.removeAll()
        guard !closing || central?.state != .poweredOn else { return }
        guard let central, central.state == .poweredOn, let device, device.state != .disconnected else {
            self.device?.delegate = nil
            self.device = nil
            closing = false
            return
        }
        closing = true
        device.delegate = nil
        central.cancelPeripheralConnection(device)
    }

    private func fail(_ key: String) {
        pending = nil
        stopWork()
        state = MeterSync.fail(state, key)
        keepPairing()
    }

    private func later(_ seconds: TimeInterval, _ action: @escaping (MeterLink) -> Void) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, let self { action(self) }
        }
    }

    private func watchTransfer() {
        let seconds: TimeInterval = state.phase == .pairing ? 90 : 45
        later(seconds) { $0.linkFailed(nil) }
    }

    private func isCurrent(_ peer: CBPeripheral) -> Bool {
        device === peer && !closing && owner != nil && owner == currentOwner
    }

    private func connected(_ peer: CBPeripheral) {
        guard isCurrent(peer) else { return }
        if state.phase != .pairing { state = MeterSync.connected(state) }
        transfer = .subscribing
        watchTransfer()
        peer.discoverServices([Self.service])
    }

    private func ended(_ peer: CBPeripheral, error: Error?) {
        guard device === peer else { return }
        let wasClosing = closing
        let complete = transfer == .complete
        peer.delegate = nil
        device = nil
        closing = false
        if owner != currentOwner {
            updateAccount()
        } else if wasClosing {
            runPending()
        } else if complete && error == nil {
            queue(.connect)
        } else {
            linkFailed(error)
        }
    }

    private func linkFailed(_ error: Error?) {
        if state.phase == .pairing || Self.needsPairing(error) {
            pending = nil
            stopWork()
            state = MeterSync.pairingFailed(state)
        } else {
            fail("meter_err_sync")
        }
    }

    private static func needsPairing(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        if error.domain == CBErrorDomain {
            return error.code == CBError.Code.peerRemovedPairingInformation.rawValue
        }
        guard error.domain == CBATTErrorDomain else { return false }
        return [CBATTError.Code.insufficientAuthentication, .insufficientAuthorization,
                .insufficientEncryption, .insufficientEncryptionKeySize].contains { $0.rawValue == error.code }
    }

    private func subscribeNext(_ peer: CBPeripheral) {
        watchTransfer()
        if let next = subscriptions.first {
            peer.setNotifyValue(true, for: next)
        } else if let control {
            transfer = .count
            peer.writeValue(GlucoseProfile.requestCount(), for: control, type: .withResponse)
        } else {
            fail("meter_err_no_service")
        }
    }

    private func requestRecords(_ peer: CBPeripheral, after sequence: Int) {
        guard let control else { return fail("meter_err_no_service") }
        transfer = .records
        requestedRange = sequence >= 0
        tests.removeAll()
        meals.removeAll()
        watchTransfer()
        peer.writeValue(MeterSync.requestRecords(after: sequence), for: control, type: .withResponse)
    }

    private func beginRecords(_ peer: CBPeripheral, count: Int?) {
        if let count { state = MeterSync.counted(state, records: count) } else { state.onMeter = nil }
        state = MeterSync.connected(state)
        pairedAddress = state.address
        keepPairing()

        // The profile's sequence filter includes its operand.
        let first = lastSequence >= 0 && lastSequence < Int(UInt16.max) ? lastSequence + 1 : -1
        requestRecords(peer, after: first)
    }

    private func racpReply(_ data: Data, from peer: CBPeripheral) {
        guard let reply = GlucoseProfile.racpReply(data) else { return fail("meter_err_sync") }
        let request = data[data.startIndex + 2]
        switch (transfer, reply) {
        case (.count, .count(let records)):
            beginRecords(peer, count: records)
        case (.count, .done(_, let code)) where request == 0x04 && (code == 0x02 || code == 0x06):
            beginRecords(peer, count: code == 0x06 ? 0 : nil)
        case (.records, .done(let ok, let code)) where request == 0x01:
            if ok {
                finish(peer)
            } else if requestedRange && (code == 0x04 || code == 0x09) {
                requestRecords(peer, after: -1)
            } else {
                state = MeterSync.finished(state, ok: false)
                fail(state.error ?? "meter_err_sync")
            }
        default:
            fail("meter_err_sync")
        }
    }

    private func finish(_ peer: CBPeripheral) {
        guard isCurrent(peer), let app else { return }
        guard !app.logbookBroken else { return failedSave() }

        let now = app.now
        let existing = app.mine.filter { $0.kind == .fingerstick }
        let known = Set(existing.map(\.id))
        let received = tests.values.sorted { $0.sequence < $1.sequence }
        let entries = received.compactMap { test -> LogEntry? in
            let id = Self.recordID(test, meter: peer.identifier)
            guard !known.contains(id) else { return nil }
            let result = MeterSync.save(state, received: [test], meals: meals, existing: existing,
                                        lastSeq: lastSequence, now: now, makeId: { id })
            guard var entry = result.entries.first else { return nil }
            entry.note = entry.note.map { S($0) }
            return entry
        }
        if !entries.isEmpty && !app.log(entries) { return failedSave() }

        lastSequence = max(lastSequence, received.last?.sequence ?? -1)
        timeout?.cancel()
        timeout = nil
        transfer = .complete
        tests.removeAll()
        meals.removeAll()
        var synced = MeterSync.disconnected(state)
        synced.lastSync = now
        synced.imported = entries.count
        synced.error = nil
        state = synced
        keepPairing()
    }

    private func failedSave() {
        pending = nil
        stopWork()
        state.phase = .idle
        saveFailed = true
    }

    private static func bluetoothID(_ uuid: UUID) -> CBUUID {
        CBUUID(string: String(uuid.uuidString.dropFirst(4).prefix(4)))
    }

    /// Stable IDs let a retry recognize entries saved before the sequence checkpoint was written.
    private static func recordID(_ test: GlucoseProfile.Measurement, meter: UUID) -> UUID {
        let clock = test.at
        let fields = [clock.year, clock.month, clock.day, clock.hour, clock.minute, clock.second]
        let stamp = fields.map { String($0 ?? 0) }.joined(separator: "/")
        let key = "\(meter.uuidString)/\(test.sequence)/\(stamp)"
        let bytes = Array(SHA256.hash(data: Data(key.utf8)))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5],
                           (bytes[6] & 0x0F) | 0x80, bytes[7], (bytes[8] & 0x3F) | 0x80,
                           bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

extension MeterLink: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if pending == nil, pairedAddress != nil,
               state.error == "meter_err_bluetooth" || state.error == "meter_err_permission" {
                syncNow()
            } else {
                runPending()
            }
        case .unknown:
            break
        default:
            guard pending != nil || device != nil || state.phase == .searching else { return }
            fail(central.state == .unauthorized ? "meter_err_permission" : "meter_err_bluetooth")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peer: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard central.isScanning, state.phase == .searching, owner != nil, owner == currentOwner else { return }
        let address = peer.identifier.uuidString
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let fallback = peer.name ?? S("meter_title")
        // This scan only delivers peripherals matching the glucose service filter.
        foundDevices[address] = peer
        state = MeterSync.scan(state, address: address, scanName: name, deviceName: fallback,
                               services: [GlucoseProfile.service])
    }

    func centralManager(_ central: CBCentralManager, didConnect peer: CBPeripheral) {
        connected(peer)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peer: CBPeripheral, error: Error?) {
        ended(peer, error: error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peer: CBPeripheral, error: Error?) {
        ended(peer, error: error)
    }
}

extension MeterLink: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peer: CBPeripheral, didDiscoverServices error: Error?) {
        guard isCurrent(peer), transfer == .subscribing else { return }
        if let error { return linkFailed(error) }
        guard let service = peer.services?.first(where: { $0.uuid == Self.service }) else {
            state = MeterSync.servicesDiscovered(state, hasService: false, hasRacp: false)
            return fail("meter_err_no_service")
        }
        state.hasService = true
        watchTransfer()
        peer.discoverCharacteristics([Self.measurement, Self.context, Self.racp], for: service)
    }

    func peripheral(_ peer: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard isCurrent(peer), transfer == .subscribing, service.uuid == Self.service else { return }
        if let error { return linkFailed(error) }
        let characteristics = service.characteristics ?? []
        let measurement = characteristics.first { $0.uuid == Self.measurement && $0.properties.contains(.notify) }
        let context = characteristics.first { $0.uuid == Self.context }
        let racp = characteristics.first { $0.uuid == Self.racp && $0.properties.contains([.indicate, .write]) }
        state = MeterSync.servicesDiscovered(state, hasService: true, hasRacp: racp != nil)
        guard let measurement, let racp else { return fail("meter_err_no_service") }
        control = racp
        subscriptions = [measurement]
        if let context { subscriptions.append(context) }
        subscriptions.append(racp)
        subscribeNext(peer)
    }

    func peripheral(_ peer: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard isCurrent(peer), transfer == .subscribing, subscriptions.first === characteristic else { return }
        guard error == nil, characteristic.isNotifying else { return linkFailed(error) }
        subscriptions.removeFirst()
        subscribeNext(peer)
    }

    func peripheral(_ peer: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard isCurrent(peer), characteristic === control, transfer == .count || transfer == .records,
              let error else { return }
        linkFailed(error)
    }

    func peripheral(_ peer: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard isCurrent(peer), characteristic.service?.uuid == Self.service else { return }
        let uuid = characteristic.uuid
        guard transfer == .records || (transfer == .count && uuid == Self.racp) else { return }
        guard error == nil, let data = characteristic.value else { return linkFailed(error) }

        switch uuid {
        case Self.measurement:
            guard let test = GlucoseProfile.measurement(data) else { return fail("meter_err_sync") }
            if test.sequence > lastSequence { tests[test.sequence] = test }
            watchTransfer()
        case Self.context:
            guard let context = GlucoseProfile.context(data) else { return fail("meter_err_sync") }
            if context.sequence > lastSequence { meals[context.sequence] = context.meal }
            watchTransfer()
        case Self.racp:
            racpReply(data, from: peer)
        default:
            break
        }
    }
}
