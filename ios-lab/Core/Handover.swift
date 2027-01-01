import Foundation

/// A sensor handed over from the Android phone, or the laptop's fake one for a practice.
/// Kept in memory only, never logged. `check` refuses anything the supervised test's rules don't allow.
public struct Handover: Decodable, Sendable {
    public enum Kind: String, Decodable, Sendable { case real, fake }

    public enum Refusal: String, Error, CaseIterable {
        case unreadable = "This isn't a hand-over code."
        case tooOld = "This code is more than 10 minutes old. Give the sensor back to the Android phone."
        case values = "The sensor's values don't check out. Don't connect."
        case age = "The sensor's age makes no sense. Don't connect."
        case notLastDay = "This sensor isn't in its last day. The test is only for a sensor's last day."
        case nearlyOver = "This sensor ends in an hour or less. Too late for the test."
        case locked = "A real sensor can't stay on this iPhone yet. First the supervised test has to pass."
    }

    public static let freshFor: TimeInterval = 10 * 60
    /// The Android phone must be reading again 30 minutes after its Bluetooth went off. This is counted from
    /// the backup, a little later, so the app lets go with time to spare.
    public static let handBackAfter: TimeInterval = 24 * 60

    public let kind: Kind
    /// When the Android phone made the backup: its Bluetooth was already off.
    public let madeAt: Date
    public let sensorStart: Date
    /// The last login number used. The next login uses the next one.
    public let count: Int
    let uid, patchInfo, fram: [UInt8]
    let address: String

    public var calibration: FactoryCalibration { FactoryCalibration(fram: fram) }
    public var lifetimeMinutes: Int { Libre2.lifetimeMinutes(fram) }
    public var endsAt: Date { sensorStart.addingTimeInterval(Double(lifetimeMinutes * 60)) }
    public var handBackAt: Date { madeAt.addingTimeInterval(Self.handBackAfter) }
    public func age(_ now: Date) -> Int { Int((now.timeIntervalSince(sensorStart) / 60).rounded(.down)) }

    private enum Key: String, CodingKey { case v, kind, uid, patch, fram, start, count, mac, at }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard try c.decode(Int.self, forKey: .v) == 1 else { throw Refusal.unreadable }
        kind = try c.decode(Kind.self, forKey: .kind)
        uid = bytes(hex: try c.decode(String.self, forKey: .uid))
        patchInfo = bytes(hex: try c.decode(String.self, forKey: .patch))
        fram = [UInt8](try c.decode(Data.self, forKey: .fram))
        sensorStart = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .start) / 1000)
        count = try c.decode(Int.self, forKey: .count)
        address = Self.plain(try c.decode(String.self, forKey: .mac))
        madeAt = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .at))
        // Made-up times far out of range would crash the sums on them.
        guard [sensorStart, madeAt].allSatisfy({ (0...100_000_000_000).contains($0.timeIntervalSince1970) }) else { throw Refusal.unreadable }
    }

    public static func read(_ text: String, now: Date) throws -> Handover {
        guard let h = try? JSONDecoder().decode(Handover.self, from: Data(text.utf8)) else { throw Refusal.unreadable }
        try h.check(now: now)
        return h
    }

    /// Also asked again right before connecting: time passes between the scan and the tap.
    public func check(now: Date) throws {
        guard (-120...Self.freshFor).contains(now.timeIntervalSince(madeAt)) else { throw Refusal.tooOld }
        try checkValues()
        guard age(now) >= 60, age(now) < lifetimeMinutes else { throw Refusal.age }
        guard kind == .real else { return }
        let left = lifetimeMinutes - age(now)
        guard left <= 24 * 60 else { throw Refusal.notLastDay }
        guard left > 60 else { throw Refusal.nearlyOver }
    }

    /// The sensor's own values: whole, with its factory calibration in them. Nothing missing is ever filled in.
    func checkValues() throws {
        guard uid.count == 8, uid[7] == 0xE0, [0x07, 0x7A].contains(uid[6]),
              patchInfo.count >= 6, [0x9D, 0xC5, 0xC6, 0x7F].contains(patchInfo[0]),
              fram.count == 344, Libre2.framCrcValid(fram), calibration.valid, calibration.i4 > max(0, calibration.i3), // or more sugar would read as less
              (0..<1_000_000).contains(count), kind == .fake || address.count == 12
        else { throw Refusal.values }
        // The made-up sensor's identity can't be passed off as a real one, or the other way round.
        guard (uid == bytes(hex: FakeSensor.uid)) == (kind == .fake) else { throw Refusal.values }
    }

    public func login(count: Int) -> [UInt8]? { Libre2.loginPayload(uid: uid, patchInfo: patchInfo, count: UInt32(count)) }

    /// Only an exact match is this sensor: the first six bytes of its ID in the advert (after the two iOS
    /// keeps in front), or the address a Libre 2 Plus uses as its name.
    public func isSensor(name: String?, manufacturerData: [UInt8]?) -> Bool {
        if let data = manufacturerData, data.count == 8, Array(data[2...]) == Array(uid[..<6]) { return true }
        return name.map { Self.plain($0) == address && address.count == 12 } ?? false
    }

    /// One packet, or nil if it fails its checksum or its age isn't this sensor's.
    public func open(_ packet: [UInt8], now: Date) -> (age: Int, points: [Libre2.Point])? {
        guard let data = try? Libre2.decryptBle(uid: uid, data: packet) else { return nil }
        let read = Libre2.parseBle(calibration, data)
        return abs(read.age - age(now)) <= 5 ? read : nil
    }

    private static func plain(_ s: String) -> String { s.uppercased().filter(\.isHexDigit) }
}

/// At most three logins, whatever happens in between: iOS closing the app, or a dropped connection.
public struct LoginBudget: Codable, Equatable, Sendable {
    public static let most = 3
    public private(set) var used = 0
    private var last = 0
    public init() {}

    /// The number to log in with, always above every number used before. nil: no tries left.
    /// Save this before sending: a number used twice is refused.
    public mutating func next(after handed: Int) -> Int? {
        guard used < Self.most else { return nil }
        used += 1
        last = max(last, handed) + 1
        return last
    }
}

/// What the test found: which minutes arrived, and whether the phone was locked at the time.
public struct TestRecord: Sendable {
    public enum Locked: Equatable, Sendable { case notYet, running(Int), done(Int) }

    public static let lockedMinutes = 10, needed = 8
    private struct Packet { let at: Date; let age: Int; let locked: Bool }
    private var packets: [Packet] = []
    public init() {}

    public var received: Int { Set(packets.map(\.age)).count }
    /// The phone was unlocked: the locked minutes start over.
    public mutating func unlocked() { packets = packets.map { Packet(at: $0.at, age: $0.age, locked: false) } }
    public mutating func add(at: Date, age: Int, locked: Bool) { packets.append(Packet(at: at, age: age, locked: locked)) }

    /// How many of the ten minutes after the first locked packet arrived with the phone still locked.
    public func locked(now: Date) -> Locked {
        guard let first = packets.first(where: \.locked)?.at else { return .notYet }
        let window = packets.filter { $0.locked && $0.at.timeIntervalSince(first) < Double(Self.lockedMinutes * 60) }
        let count = Set(window.map(\.age)).count
        return now.timeIntervalSince(first) >= Double(Self.lockedMinutes * 60) ? .done(count) : .running(count)
    }

    public func passed(now: Date) -> Bool {
        if case .done(let n) = locked(now: now) { return n >= Self.needed }
        return false
    }
}
