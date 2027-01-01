import Foundation

/// The lock on a real sensor staying on this iPhone. It opens in a later version, after the supervised test has passed
/// and the wearer has said yes to more than that test. Until then only the practice sensor can be kept.
public enum RealSensor {
    public static let mayStay = false
}

/// A sensor this iPhone stays connected to: its hand-over and the login numbers used. Kept in the Keychain, never logged or sent.
public struct KeptSensor: Codable, Sendable {
    private let code: String
    public private(set) var last: Int
    /// Logins since the last good packet. A sensor that keeps refusing is left alone.
    public private(set) var failed = 0

    /// `after`: the highest login number this iPhone already used on the practice sensor.
    public init(code: String, now: Date, after: Int = 0, realMayStay: Bool = RealSensor.mayStay) throws {
        let h = try Handover.read(code, now: now)
        guard h.kind == .fake || realMayStay else { throw Handover.Refusal.locked }
        self.code = code
        last = max(h.count, after)
    }

    /// Nil when it can't be read, its values don't check out, or it's a real one while the lock is on.
    public func handover(realMayStay: Bool = RealSensor.mayStay) -> Handover? {
        guard let h = try? JSONDecoder().decode(Handover.self, from: Data(code.utf8)), (try? h.checkValues()) != nil, h.kind == .fake || realMayStay else { return nil }
        return h
    }

    /// The next login number, above every one used before. Save this before sending it. Nil: three in a row got nowhere.
    public mutating func nextLogin() -> Int? {
        guard failed < LoginBudget.most else { return nil }
        failed += 1
        last += 1
        return last
    }
    public mutating func heard() { failed = 0 }
    public mutating func tryAgain() { failed = 0 }
}

/// This iPhone's own readings as the sensor gave them, a line each. Only ever added to, so a cut-off line costs one reading.
public enum ReadingLog {
    public static let keeps: TimeInterval = 31 * 86_400

    public static func line(_ r: Reading) -> String { "\(Int(r.at.timeIntervalSince1970.rounded())) \(r.mgDl)\n" }

    /// Oldest first. The same minute again: the later line wins.
    public static func read(_ text: String, since: Date) -> [Reading] {
        let all = text.split(separator: "\n").compactMap { line -> Reading? in
            let parts = line.split(separator: " ")
            guard parts.count == 2, let at = Double(parts[0]), let mgDl = Int(parts[1]), (20...600).contains(mgDl), at >= since.timeIntervalSince1970 else { return nil }
            return Reading(at: Date(timeIntervalSince1970: at), mgDl: mgDl)
        }
        return Dictionary(all.map { ($0.at, $0) }, uniquingKeysWith: { $1 }).values.sorted { $0.at < $1.at }
    }
}
