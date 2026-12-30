import CoreBluetooth
import SukoonCore

/// Connects to the laptop's pretend sensor and stays connected with the phone locked.
///
/// These IDs are the lab's own. Never put a real Libre's (FDE3) here: this app logs in with made-up
/// values, and must not be able to find the sensor somebody is wearing.
final class SensorLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let service = CBUUID(string: "8f0b1a50-6c1e-4c57-9d3a-51a9c0de0001")
    private static let write = CBUUID(string: "8f0b1a50-6c1e-4c57-9d3a-51a9c0de0002")
    private static let notify = CBUUID(string: "8f0b1a50-6c1e-4c57-9d3a-51a9c0de0003")

    private let uid = bytes(hex: FakeSensor.uid)
    private let patchInfo = bytes(hex: FakeSensor.patchInfo)
    private let log = LabLog.shared
    private let onPacket: ([UInt8]) -> Void
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var assembler = PacketAssembler()
    private(set) var running = false

    init(onPacket: @escaping ([UInt8]) -> Void) {
        self.onPacket = onPacket
        super.init()
    }

    /// Creating the manager with this identifier is what lets iOS start the app again for the sensor.
    private func makeCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "sukoon-lab"])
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

    private func look() {
        guard running else { return }
        if let peripheral {
            guard peripheral.state != .connected else { return discover(peripheral) }
            central.connect(peripheral) // waits as long as it takes
        }
        // A real Libre keeps one address, so waiting for it is enough. Windows changes its address, so scan too.
        central.scanForPeripherals(withServices: [Self.service])
    }

    private func discover(_ p: CBPeripheral) {
        let listening = p.services?.first { $0.uuid == Self.service }?.characteristics?.first { $0.uuid == Self.notify }?.isNotifying
        if listening == true { return } // iOS kept the link while the app was gone: no new login
        p.discoverServices([Self.service])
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
        if let old = peripheral, old.identifier != found.identifier { central.cancelPeripheralConnection(old) }
        log.add("found", ["rssi": rssi.intValue])
        central.stopScan()
        peripheral = found
        found.delegate = self
        central.connect(found)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard running, p === peripheral else { return central.cancelPeripheralConnection(p) }
        log.add("connected")
        central.stopScan()
        assembler.reset()
        p.discoverServices([Self.service])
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
        p.discoverServices([Self.service])
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = p.services?.first(where: { $0.uuid == Self.service }) else { return drop(p, "no service", error) }
        p.discoverCharacteristics([Self.write, Self.notify], for: service)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let write = service.characteristics?.first(where: { $0.uuid == Self.write }) else { return drop(p, "no login", error) }
        // Saved before it is sent: a counter used twice is refused.
        let count = UserDefaults.standard.integer(forKey: "loginCount") + 1
        UserDefaults.standard.set(count, forKey: "loginCount")
        guard let payload = Libre2.loginPayload(uid: uid, patchInfo: patchInfo, count: UInt32(count)) else { return drop(p, "bad values", nil) }
        log.add("login", ["count": count])
        p.writeValue(Data(payload), for: write, type: .withResponse)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let notify = characteristic.service?.characteristics?.first(where: { $0.uuid == Self.notify }) else { return drop(p, "login failed", error) }
        p.setNotifyValue(true, for: notify)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil { return drop(p, "can't listen", error) }
        log.add("listening", ["on": characteristic.isNotifying])
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value, let packet = assembler.add([UInt8](value)) else { return }
        onPacket(packet)
    }

    /// Disconnecting comes back through didDisconnectPeripheral, which waits for the sensor again.
    private func drop(_ p: CBPeripheral, _ why: String, _ error: Error?) {
        log.add("dropped", ["why": why, "error": error?.localizedDescription ?? ""])
        central.cancelPeripheralConnection(p)
    }
}
