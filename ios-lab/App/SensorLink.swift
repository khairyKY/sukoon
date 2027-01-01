import CoreBluetooth
import SukoonCore

/// Which sensor a link may look for, and how it logs in.
struct Target {
    let service, write, notify: CBUUID
    /// Lets iOS start the app again for this sensor. nil: a closed app stays closed.
    let restoreID: String?
    /// nil: anything offering `service` will do. Only the pretend sensor may be found that way.
    let isIt: ((_ name: String?, _ manufacturerData: [UInt8]?) -> Bool)?
    /// The next login and its number, saved before it is sent. nil: no tries left.
    let nextLogin: () -> (count: Int, payload: [UInt8]?)?

    /// The laptop's pretend sensor, on Bluetooth IDs of the lab's own: this can't find a real Libre.
    static func fake(restoreID: String?, nextLogin: @escaping () -> (count: Int, payload: [UInt8]?)?) -> Target {
        Target(service: CBUUID(string: "8f0b1a50-6c1e-4c57-9d3a-51a9c0de0001"), write: CBUUID(string: "8f0b1a50-6c1e-4c57-9d3a-51a9c0de0002"),
               notify: CBUUID(string: "8f0b1a50-6c1e-4c57-9d3a-51a9c0de0003"), restoreID: restoreID, isIt: nil, nextLogin: nextLogin)
    }

    /// The one real sensor a hand-over code names, for the supervised test. Never without an exact match.
    static func real(_ h: Handover, restoreID: String? = nil, nextLogin: @escaping () -> (count: Int, payload: [UInt8]?)?) -> Target {
        Target(service: CBUUID(string: "FDE3"), write: CBUUID(string: "F001"), notify: CBUUID(string: "F002"),
               restoreID: restoreID, isIt: h.isSensor, nextLogin: nextLogin)
    }
}

/// Connects to one sensor and stays connected with the phone locked.
final class SensorLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let target: Target
    private let log = LabLog.shared
    private let onPacket: ([UInt8]) -> Void
    private let onNoTriesLeft: () -> Void
    /// Asked before anything that holds on to the sensor: true once its time is up. Timers stand still while the phone is locked.
    private let isOver: () -> Bool
    private var lastHeard = Date()
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var assembler = PacketAssembler()
    private(set) var running = false

    init(_ target: Target, isOver: @escaping () -> Bool = { false }, onNoTriesLeft: @escaping () -> Void = {}, onPacket: @escaping ([UInt8]) -> Void) {
        self.target = target
        self.onNoTriesLeft = onNoTriesLeft
        self.onPacket = onPacket
        self.isOver = isOver
        super.init()
    }

    static func knownKey(_ restoreID: String) -> String { "known-" + restoreID }

    private func makeCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main, options: target.restoreID.map { [CBCentralManagerOptionRestoreIdentifierKey: $0] })
    }

    func start() {
        running = true
        makeCentral()
        if central.state == .poweredOn { look() }
    }

    func stop() {
        running = false
        guard central?.state == .poweredOn else { return }
        central.stopScan()
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        peripheral = nil
    }

    /// Connected, but nothing for 3 minutes, as on Android: start over. That costs a login, and three in a row end it.
    func restartIfSilent() {
        guard running, let peripheral, peripheral.state == .connected, Date().timeIntervalSince(lastHeard) > 180 else { return }
        drop(peripheral, "silent", nil)
    }

    private func look() {
        guard running, !isOver() else { return }
        // A kept sensor after a restart: iOS still knows it by the name it gave it, so no scan is needed.
        if peripheral == nil, let id = target.restoreID, let known = Keychain.read(Self.knownKey(id)).flatMap({ UUID(uuidString: String(decoding: $0, as: UTF8.self)) }) {
            peripheral = central.retrievePeripherals(withIdentifiers: [known]).first
            peripheral?.delegate = self
        }
        if let peripheral {
            guard peripheral.state != .connected else { return discover(peripheral) }
            central.connect(peripheral) // waits as long as it takes
        }
        // A real Libre keeps one address, so waiting for it is enough. Windows changes its address, so scan too.
        // A Libre 2 Plus doesn't always advertise its service, so a real one is found by its ID, with the app open.
        central.scanForPeripherals(withServices: target.isIt == nil ? [target.service] : nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: target.isIt != nil])
    }

    private func discover(_ p: CBPeripheral) {
        let listening = p.services?.first { $0.uuid == target.service }?.characteristics?.first { $0.uuid == target.notify }?.isNotifying
        if listening == true { return } // iOS kept the link while the app was gone: no new login
        p.discoverServices([target.service])
    }

    // MARK: central

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let kept = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        log.add("started again by iOS", ["connections": kept.count])
        running = true
        peripheral = kept.first
        peripheral?.delegate = self
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        log.add("bluetooth", ["on": central.state == .poweredOn, "allowed": CBCentralManager.authorization == .allowedAlways])
        if central.state == .poweredOn { look() } else { assembler.reset() }
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard running, peripheral?.state != .connected else { return }
        if let isIt = target.isIt {
            let data = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { [UInt8]($0) }
            let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? found.name
            guard isIt(name, data) else { return }
        }
        if let old = peripheral, old.identifier != found.identifier { central.cancelPeripheralConnection(old) }
        log.add("found", ["rssi": rssi.intValue])
        central.stopScan()
        peripheral = found
        found.delegate = self
        central.connect(found)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard running, p === peripheral, !isOver() else { return central.cancelPeripheralConnection(p) }
        lastHeard = Date()
        log.add("connected")
        if let id = target.restoreID { Keychain.write(Self.knownKey(id), Data(p.identifier.uuidString.utf8)) }
        central.stopScan()
        assembler.reset()
        p.discoverServices([target.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        log.add("connect failed", ["why": error?.localizedDescription ?? "?"])
        if p === peripheral { look() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        log.add("disconnected", ["why": error?.localizedDescription ?? "asked to"])
        assembler.reset()
        if p === peripheral { look() }
    }

    // MARK: peripheral. Login first, notifications once it lands, as on Android.

    func peripheral(_ p: CBPeripheral, didModifyServices invalidated: [CBService]) {
        p.discoverServices([target.service])
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = p.services?.first(where: { $0.uuid == target.service }) else { return drop(p, "no service", error) }
        p.discoverCharacteristics([target.write, target.notify], for: service)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let write = service.characteristics?.first(where: { $0.uuid == target.write }) else { return drop(p, "no login", error) }
        guard !isOver() else { return }
        guard let login = target.nextLogin() else {
            log.add("no tries left")
            stop()
            return onNoTriesLeft()
        }
        guard let payload = login.payload else { return drop(p, "bad values", nil) }
        log.add("login")
        p.writeValue(Data(payload), for: write, type: .withResponse)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let notify = characteristic.service?.characteristics?.first(where: { $0.uuid == target.notify }) else { return drop(p, "login failed", error) }
        p.setNotifyValue(true, for: notify)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil { return drop(p, "can't listen", error) }
        log.add("listening", ["on": characteristic.isNotifying])
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard !isOver() else { return }
        lastHeard = Date()
        guard let value = characteristic.value, let packet = assembler.add([UInt8](value)) else { return }
        onPacket(packet)
    }

    /// Disconnecting comes back through didDisconnectPeripheral, which waits for the sensor again.
    private func drop(_ p: CBPeripheral, _ why: String, _ error: Error?) {
        log.add("dropped", ["why": why, "error": error?.localizedDescription ?? ""])
        central.cancelPeripheralConnection(p)
    }
}
