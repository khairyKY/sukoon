import Foundation

public enum AlarmType: String, Codable, CaseIterable, Sendable {
    case urgentLow, low, goingLow, high, signalLoss, fallingFast, risingFast

    public var loud: Bool { [.urgentLow, .low, .goingLow, .fallingFast].contains(self) }
    public var soundSeconds: TimeInterval { self == .urgentLow ? 60 : loud ? 30 : 20 }
    /// A less urgent alarm never cuts off a more urgent one.
    public var soundRank: Int { self == .urgentLow ? 2 : loud ? 1 : 0 }
    /// Sounds once per episode: after it is answered, only a new episode brings it back.
    public var once: Bool { AlarmEngine.repeatMinutes(self, AlarmSettings()) == nil }
    /// What answering it snoozes it for: Android's AlarmType.defaultSnooze.
    public func snoozeMinutes(_ s: AlarmSettings) -> Int {
        switch self {
        case .urgentLow: 5
        case .low: s.lowSnoozeMinutes
        case .high: s.highSnoozeMinutes
        case .goingLow, .signalLoss, .fallingFast, .risingFast: 30
        }
    }
}

public struct Reading: Codable, Equatable, Sendable {
    public let at: Date
    public let mgDl: Int
    /// -2 (falling fast) to 2 (rising fast) as the sending phone worked it out, or `fingerPrick`; nil when it sent none.
    public let trend: Int?
    public static let fingerPrick = 9
    public init(at: Date, mgDl: Int, trend: Int? = nil) { self.at = at; self.mgDl = mgDl; self.trend = trend }
}

public struct AlarmSettings: Codable, Equatable, Sendable {
    /// Deliberately not a setting.
    public static let urgentLow = 55

    public var lowEnabled = true
    public var low = 70
    public var goingLowEnabled = true
    public var highEnabled = true
    public var high = 180
    public var signalLossEnabled = true
    public var signalLossMinutes = 20
    public var fastFallEnabled = true
    public var fastRiseEnabled = false
    public var fastRate = 2
    public var lowSnoozeMinutes = 15
    public var highSnoozeMinutes = 60
    /// Local hours with no high alarm, wrapping midnight; -1 = off. Lows are never quiet.
    public var quietHighsFrom = -1
    public var quietHighsTo = -1

    public init() {}

    public func quiet(atHour hour: Int) -> Bool {
        guard (0...23).contains(quietHighsFrom), (0...23).contains(quietHighsTo), quietHighsFrom != quietHighsTo else { return false }
        return quietHighsFrom < quietHighsTo
            ? (quietHighsFrom..<quietHighsTo).contains(hour)
            : hour >= quietHighsFrom || hour < quietHighsTo
    }

    public func sanitized() -> AlarmSettings {
        func clamp(_ v: Int, _ r: ClosedRange<Int>) -> Int { min(max(v, r.lowerBound), r.upperBound) }
        var s = self
        s.low = clamp(low, Self.urgentLow + 5...110)
        s.high = clamp(high, 120...400)
        s.signalLossMinutes = clamp(signalLossMinutes, 10...120)
        s.fastRate = clamp(fastRate, 1...5)
        s.lowSnoozeMinutes = clamp(lowSnoozeMinutes, 5...60)
        s.highSnoozeMinutes = clamp(highSnoozeMinutes, 15...240)
        s.quietHighsFrom = clamp(quietHighsFrom, -1...23)
        s.quietHighsTo = clamp(quietHighsTo, -1...23)
        return s
    }
}

public struct AlarmState: Codable, Equatable, Sendable {
    public var activeSince: [AlarmType: Date] = [:]
    public var lastAlertAt: [AlarmType: Date] = [:]
    public var snoozedUntil: [AlarmType: Date] = [:]
    public init() {}
}

public struct Alert: Equatable, Sendable {
    public let type: AlarmType
    public let mgDl: Int
    public let minutesSinceReading: Int
    public init(type: AlarmType, mgDl: Int, minutesSinceReading: Int) { self.type = type; self.mgDl = mgDl; self.minutesSinceReading = minutesSinceReading }
}

public struct Evaluation: Sendable {
    public let state: AlarmState
    public let fire: [Alert]
    public let cleared: Set<AlarmType>
}

/// The same rules as the Android app's AlarmEngine.kt; Tests/AlarmEngineTests.swift holds the same cases.
public enum AlarmEngine {
    public static let staleAfter: TimeInterval = 10 * 60
    private static let urgentRepeatMinutes = 5
    private static let lowHysteresis = 5
    private static let highHysteresis = 10
    private static let projectionMinutes = 20.0

    public static func evaluate(
        _ recent: [Reading], now: Date, settings: AlarmSettings, state: AlarmState,
        timeZone: TimeZone = .current, pausedUntil: Date? = nil
    ) -> Evaluation {
        let latest = recent.max { $0.at < $1.at }
        let age = latest.map { now.timeIntervalSince($0.at) }
        let fresh = age.map { $0 <= staleAfter } ?? false
        func was(_ type: AlarmType) -> Bool { state.activeSince[type] != nil }

        var active: Set<AlarmType> = []
        // No reading ever: a fresh install isn't "lost".
        if settings.signalLossEnabled, let age, age >= Double(settings.signalLossMinutes * 60) { active.insert(.signalLoss) }

        if fresh, let latest {
            let v = latest.mgDl
            let rate = ratePerMinute(recent, latest: latest)
            let projected = rate.map { Double(v) + $0 * projectionMinutes } ?? .infinity
            if v < AlarmSettings.urgentLow + (was(.urgentLow) ? lowHysteresis : 0) {
                active.insert(.urgentLow)
            } else if settings.lowEnabled, v < settings.low + (was(.low) ? lowHysteresis : 0) {
                active.insert(.low)
            } else if settings.goingLowEnabled, projected < Double(settings.low) {
                active.insert(.goingLow)
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            if settings.highEnabled, v > settings.high - (was(.high) ? highHysteresis : 0),
               !settings.quiet(atHour: calendar.component(.hour, from: now)) {
                active.insert(.high)
            }
            func fast(_ type: AlarmType) -> Double { Double(settings.fastRate) - (was(type) ? 1 : 0) }
            let lowish = !active.isDisjoint(with: [.urgentLow, .low, .goingLow])
            if settings.fastFallEnabled, let rate, -rate >= fast(.fallingFast), v < settings.high, !lowish { active.insert(.fallingFast) }
            if settings.fastRiseEnabled, let rate, rate >= fast(.risingFast), !active.contains(.high) { active.insert(.risingFast) }
        } else {
            // Stale: keep glucose episodes open, but don't alert on an old number.
            active.formUnion(state.activeSince.keys.filter { $0 != .signalLoss })
        }

        var next = AlarmState()
        next.activeSince = state.activeSince.filter { active.contains($0.key) }
        next.lastAlertAt = state.lastAlertAt.filter { active.contains($0.key) }
        next.snoozedUntil = state.snoozedUntil.filter { active.contains($0.key) }
        var fire: [Alert] = []
        for type in AlarmType.allCases where active.contains(type) {
            if type != .signalLoss, !fresh { continue }
            if next.activeSince[type] == nil {
                next.activeSince[type] = now
                // Easing out of an urgent low into a plain low is the same episode.
                if type == .low, was(.urgentLow) { next.lastAlertAt[type] = now }
            }
            if let until = next.snoozedUntil[type], until > now { continue }
            if type != .urgentLow, let pausedUntil, pausedUntil > now { continue }
            if let last = next.lastAlertAt[type] {
                guard let minutes = repeatMinutes(type, settings), now.timeIntervalSince(last) >= Double(minutes * 60) else { continue }
            }
            next.lastAlertAt[type] = now
            if let latest, let age { fire.append(Alert(type: type, mgDl: latest.mgDl, minutesSinceReading: Int(age / 60))) }
        }
        return Evaluation(state: next, fire: fire, cleared: Set(state.activeSince.keys).subtracting(active))
    }

    /// Urgent low can't be silenced longer than its 5-minute repeat.
    public static func snooze(_ state: AlarmState, _ type: AlarmType, minutes: Int, now: Date) -> AlarmState {
        var s = state
        if type.once { s.lastAlertAt[type] = now } // answered: this episode is over with, also when the app was just opened and didn't know of it
        s.snoozedUntil[type] = now.addingTimeInterval(Double((type == .urgentLow ? min(minutes, urgentRepeatMinutes) : minutes) * 60))
        return s
    }

    /// nil = once per episode.
    static func repeatMinutes(_ type: AlarmType, _ s: AlarmSettings) -> Int? {
        switch type {
        case .urgentLow: return urgentRepeatMinutes
        case .low: return s.lowSnoozeMinutes
        case .high: return s.highSnoozeMinutes
        case .signalLoss: return 30
        case .goingLow, .fallingFast, .risingFast: return nil
        }
    }

    /// mg/dL a minute over the last 15 min or so; nil without 3 readings spanning 5 minutes.
    static func ratePerMinute(_ recent: [Reading], latest: Reading) -> Double? {
        let window = recent.filter { (0...15).contains(Int(latest.at.timeIntervalSince($0.at) / 60)) }
        guard window.count >= 3, let oldest = window.min(by: { $0.at < $1.at }) else { return nil }
        let minutes = latest.at.timeIntervalSince(oldest.at) / 60
        return minutes < 5 ? nil : Double(latest.mgDl - oldest.mgDl) / minutes
    }
}
