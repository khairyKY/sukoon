import Foundation

/// What must survive iOS removing the app: recent readings, and which alarms already sounded or are snoozed.
public struct Monitor: Codable, Sendable {
    public private(set) var readings: [Reading] = []
    public private(set) var state = AlarmState()
    /// The sensor's minute 0 on this phone's clock, so the same sensor minute always gets the same time.
    private var sensorStart: Date?

    private static let window: TimeInterval = 30 * 60
    private static let driftTolerance: TimeInterval = 120
    private static let warmupMinutes = 60
    private static let plausible = 20...600

    public init() {}

    public var newest: Reading? { readings.last }

    /// Takes in a whole packet at once, so a low that ended during a gap is never judged on its own.
    /// Returns false if it holds nothing to alarm on (first hour, sensor over, or no usable reading).
    public mutating func add(age: Int, points: [Libre2.Point], lifetimeMinutes: Int, now: Date) -> Bool {
        guard age < lifetimeMinutes else { return false }
        let implied = now.addingTimeInterval(Double(-age * 60))
        if sensorStart.map({ abs($0.timeIntervalSince(implied)) > Self.driftTolerance }) ?? true { sensorStart = implied }
        let start = sensorStart!
        let new = points
            .filter { $0.minute >= Self.warmupMinutes && Self.plausible.contains($0.mgDl) }
            .map { Reading(at: start.addingTimeInterval(Double($0.minute * 60)), mgDl: $0.mgDl) }
        guard !new.isEmpty else { return false }
        // One reading per minute, the latest word winning: a packet can carry a minute twice, as recent and as history.
        let byTime = Dictionary((readings + new).map { ($0.at, $0) }, uniquingKeysWith: { $1 })
        readings = byTime.values.sorted { $0.at < $1.at }
        return true
    }

    /// The newest always stays, however old: without it "no readings" would end by itself.
    public mutating func trim(now: Date) {
        let last = readings.last
        readings = readings.filter { now.timeIntervalSince($0.at) <= Self.window || $0 == last }
    }

    public mutating func evaluate(now: Date, settings: AlarmSettings) -> Evaluation {
        trim(now: now)
        let result = AlarmEngine.evaluate(readings, now: now, settings: settings, state: state)
        state = result.state
        return result
    }

    public mutating func snoozeActive(now: Date, settings: AlarmSettings) {
        for type in state.activeSince.keys {
            state = AlarmEngine.snooze(state, type, minutes: type == .high ? settings.highSnoozeMinutes : settings.lowSnoozeMinutes, now: now)
        }
    }
}
