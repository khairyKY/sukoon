import Foundation
import CryptoKit

public struct BasalReminderSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var minuteOfDay: Int

    public init(enabled: Bool = false, minuteOfDay: Int = 22 * 60) {
        self.enabled = enabled
        self.minuteOfDay = minuteOfDay
    }
}

/// Timing and logbook checks for the long-acting reminder.
public enum BasalReminder {
    public static let late: TimeInterval = 3 * 3600
    private static let takenWithin: TimeInterval = 12 * 3600
    private static let doubleWithin: TimeInterval = 8 * 3600

    /// The next local reminder time strictly after now.
    public static func nextAt(now: Date, minuteOfDay: Int, timeZone: TimeZone = .current) -> Date {
        precondition((0..<1440).contains(minuteOfDay))
        let offset = timeZone.secondsFromGMT(for: now)
        let wall = now.addingTimeInterval(Double(offset))
        let day = localCalendar(TimeZone(secondsFromGMT: 0)!).startOfDay(for: wall)
        let clock = day.addingTimeInterval(Double(minuteOfDay) * 60)
        let today = resolve(clock, preferredOffset: offset, timeZone: timeZone)
        return today > now ? today : shiftDay(today, by: 1, timeZone: timeZone)
    }

    /// A basal dose in the last 12 hours counts as taken.
    public static func taken(_ events: [LogEntry], now: Date) -> Bool {
        let since = now.addingTimeInterval(-takenWithin)
        return events.contains { $0.kind == .basal && $0.at > since && $0.at <= now }
    }

    /// The most recent due time and how long ago it was, within the 12-hour window.
    public static func overdue(_ last: [LogEntry], settings: BasalReminderSettings, now: Date,
                               timeZone: TimeZone = .current) -> (due: Date, late: TimeInterval)? {
        guard settings.enabled else { return nil }
        let next = nextAt(now: now, minuteOfDay: settings.minuteOfDay, timeZone: timeZone)
        let due = shiftDay(next, by: -1, timeZone: timeZone)
        let late = now.timeIntervalSince(due)
        guard late < takenWithin, !taken(last, now: now) else { return nil }
        return (due, late)
    }

    /// The most recent basal dose in the last eight hours.
    public static func recent(_ events: [LogEntry], now: Date) -> LogEntry? {
        let since = now.addingTimeInterval(-doubleWithin)
        return events.filter { $0.kind == .basal && $0.at > since && $0.at <= now }
            .max { $0.at < $1.at }
    }

    public static func lastDose(_ events: [LogEntry]) -> Double? {
        events.filter { $0.kind == .basal && ($0.value ?? 0) > 0 }
            .max { $0.at < $1.at }?.value
    }

    /// The upper median local clock minute of the last seven basal doses.
    public static func usualMinute(_ events: [LogEntry], timeZone: TimeZone = .current) -> Int? {
        let calendar = localCalendar(timeZone)
        let minutes = events.filter { $0.kind == .basal }.sorted { $0.at < $1.at }.suffix(7)
            .map { entry in
                let clock = calendar.dateComponents([.hour, .minute], from: entry.at)
                return (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
            }.sorted()
        return minutes.isEmpty ? nil : minutes[minutes.count / 2]
    }

    private static func shiftDay(_ at: Date, by days: Int, timeZone: TimeZone) -> Date {
        let offset = timeZone.secondsFromGMT(for: at)
        let wall = at.addingTimeInterval(Double(offset) + Double(days) * 86_400)
        return resolve(wall, preferredOffset: offset, timeZone: timeZone)
    }

    /// Keeps the preferred offset in an overlap and moves forward by the size of a gap.
    private static func resolve(_ wall: Date, preferredOffset: Int, timeZone: TimeZone) -> Date {
        func candidate(_ offset: Int) -> Date { wall.addingTimeInterval(-Double(offset)) }
        let preferred = candidate(preferredOffset)
        if timeZone.secondsFromGMT(for: preferred) == preferredOffset { return preferred }

        let before = timeZone.secondsFromGMT(for: wall.addingTimeInterval(-86_400))
        let after = timeZone.secondsFromGMT(for: wall.addingTimeInterval(86_400))
        return [before, after].compactMap { offset -> Date? in
            let at = candidate(offset)
            return timeZone.secondsFromGMT(for: at) == offset ? at : nil
        }.min() ?? candidate(before)
    }
}

/// Egypt's week runs from Sunday through Thursday.
public enum DayKind: String, CaseIterable, Sendable {
    case week = "WEEK", weekend = "WEEKEND"

    public static func of(_ date: Date, timeZone: TimeZone = .current) -> DayKind {
        let weekday = localCalendar(timeZone).component(.weekday, from: date)
        return weekday == 6 || weekday == 7 ? .weekend : .week
    }
}

public struct CheckSettings: Codable, Equatable, Sendable {
    public static let capRange = 2...20

    public var beforeMeals: Bool
    public var afterMeals: Bool
    public var bedtime: Bool
    public var bedtimeMinute: Int
    public var afterLow: Bool
    public var cap: Int
    public var mealMissing: Bool
    public var fixed: [String: Int]

    public init(beforeMeals: Bool = true, afterMeals: Bool = true, bedtime: Bool = true,
                bedtimeMinute: Int = 23 * 60 + 30, afterLow: Bool = true, cap: Int = 12,
                mealMissing: Bool = true, fixed: [String: Int] = [:]) {
        self.beforeMeals = beforeMeals
        self.afterMeals = afterMeals
        self.bedtime = bedtime
        self.bedtimeMinute = bedtimeMinute
        self.afterLow = afterLow
        self.cap = cap
        self.mealMissing = mealMissing
        self.fixed = fixed
    }

    public static func key(_ kind: DayKind, _ slot: MealSlot) -> String {
        "\(kind.rawValue):\(slot.rawValue)"
    }
}

/// The three meals with scheduled checks.
public let reminderSlots: [MealSlot] = [.breakfast, .lunch, .dinner]

public struct UsualMeal: Equatable, Sendable {
    public let note: String
    public let carbs: Double

    public init(note: String, carbs: Double) {
        self.note = note
        self.carbs = carbs
    }
}

/// Learns reminder times and usual meals from the logbook.
public enum MealTimes {
    public static func isMeal(_ entry: LogEntry) -> Bool {
        entry.kind == .carb && !entry.treatment && !entry.summary && (entry.value ?? 0) >= 10
    }

    /// Upper median clock minute from at least three timed meals in 21 days.
    public static func learned(_ events: [LogEntry], now: Date, timeZone: TimeZone = .current) -> [String: Int] {
        let since = now.addingTimeInterval(-21 * 86_400)
        let calendar = localCalendar(timeZone)
        var byKey: [String: [Int]] = [:]
        for entry in events where isMeal(entry) && (entry.source == nil || entry.timeSet) {
            guard entry.at >= since, entry.at <= now else { continue }
            let clock = calendar.dateComponents([.hour, .minute], from: entry.at)
            guard let hour = clock.hour, let slot = reminderSlot(hour: hour) else { continue }
            let kind = DayKind.of(entry.at, timeZone: timeZone)
            byKey[CheckSettings.key(kind, slot), default: []].append(hour * 60 + (clock.minute ?? 0))
        }
        return byKey.compactMapValues { minutes in
            minutes.count >= 3 ? minutes.sorted()[minutes.count / 2] : nil
        }
    }

    /// Fixed times take precedence over learned times.
    public static func times(_ kind: DayKind, learned: [String: Int], fixed: [String: Int]) -> [MealSlot: Int] {
        var result: [MealSlot: Int] = [:]
        for slot in reminderSlots {
            let key = CheckSettings.key(kind, slot)
            result[slot] = fixed[key] ?? learned[key]
        }
        return result
    }

    /// The most frequent named meal in the last 60 days, with its upper median carbs.
    public static func usual(_ events: [LogEntry], slot: MealSlot, now: Date,
                             timeZone: TimeZone = .current) -> UsualMeal? {
        let since = now.addingTimeInterval(-60 * 86_400)
        let calendar = localCalendar(timeZone)
        typealias Meal = (at: Date, note: String, carbs: Double)
        var groups: [String: [Meal]] = [:]
        var order: [String] = []
        for entry in events where entry.at >= since && isMeal(entry) {
            guard reminderSlot(hour: calendar.component(.hour, from: entry.at)) == slot,
                  let note = entry.note?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !note.isEmpty, let carbs = entry.value else { continue }
            let key = note.lowercased()
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append((entry.at, note, carbs))
        }

        var best: UsualMeal?
        var bestScore = Int64.min
        for key in order {
            guard let meals = groups[key], meals.count >= 2,
                  let latest = meals.max(by: { $0.at < $1.at }) else { continue }
            let score = Int64(meals.count) * 1_000_000_000_000 + epochMillis(latest.at) / 1000
            if score > bestScore {
                bestScore = score
                best = UsualMeal(note: latest.note, carbs: meals.map(\.carbs).sorted()[meals.count / 2])
            }
        }
        return best
    }

    // The shared slot classifier was unavailable. These bands cover the three scheduled meals.
    private static func reminderSlot(hour: Int) -> MealSlot? {
        switch hour {
        case 5..<11: return .breakfast
        case 11..<17: return .lunch
        case 17..<22: return .dinner
        default: return nil
        }
    }
}

public enum CheckKind: String, CaseIterable, Sendable {
    case beforeMeal = "BEFORE_MEAL", afterMeal = "AFTER_MEAL", bedtime = "BEDTIME"
    case afterLow = "AFTER_LOW", mealMissing = "MEAL_MISSING", dayGaps = "DAY_GAPS"

    public var capped: Bool { self == .beforeMeal || self == .afterMeal || self == .bedtime }
}

/// One planned reminder, with a key that identifies it across plans.
public struct Due: Equatable, Sendable {
    public let kind: CheckKind
    public var at: Date
    public let key: String
    public let slot: MealSlot?
    public let mgDl: Int?
    public let since: Date?
    public let gaps: [MealSlot]

    public init(kind: CheckKind, at: Date, key: String, slot: MealSlot? = nil, mgDl: Int? = nil,
                since: Date? = nil, gaps: [MealSlot] = []) {
        self.kind = kind
        self.at = at
        self.key = key
        self.slot = slot
        self.mgDl = mgDl
        self.since = since
        self.gaps = gaps
    }
}

/// Plans meal questions and finger-prick checks in time order.
public enum CheckPlan {
    public static let before: TimeInterval = 15 * 60
    public static let after: TimeInterval = 2 * 3600
    public static let lowRecheck: TimeInterval = 15 * 60
    public static let mealWait: TimeInterval = 20 * 60
    public static let gapsMinute = 22 * 60
    public static let grace: TimeInterval = 45 * 60
    public static let low = 70
    private static let mealEarly: TimeInterval = 90 * 60
    private static let prickCovers: TimeInterval = 60 * 60
    private static let lowAsks = 4

    public static func plan(now: Date, timeZone: TimeZone = .current, events: [LogEntry],
                            fingerPrickMode: Bool, settings: CheckSettings, learned: [String: Int],
                            sent: [String: Date], snoozed: [String: Date] = [:]) -> [Due] {
        let meals = events.filter(MealTimes.isMeal)
        let pricks = events.compactMap { entry -> (at: Date, mgDl: Int)? in
            guard entry.kind == .fingerstick, let value = entry.value else { return nil }
            return (entry.at, roundToInt(value))
        }.sorted { $0.at < $1.at }

        func mealBetween(_ from: Date, _ to: Date) -> Bool {
            meals.contains { $0.at >= from && $0.at <= to }
        }
        func prickNear(_ at: Date) -> Bool {
            pricks.contains { $0.at <= now && abs(at.timeIntervalSince($0.at)) <= prickCovers }
        }

        let calendar = localCalendar(timeZone)
        let today = calendar.startOfDay(for: now)
        let todayKey = dayKey(today, calendar: calendar)
        var due: [Due] = []
        if settings.mealMissing {
            let evening = today.addingTimeInterval(Double(gapsMinute) * 60)
            let times = MealTimes.times(DayKind.of(today, timeZone: timeZone), learned: learned, fixed: settings.fixed)
            let gaps = reminderSlots.filter { slot in
                guard let minute = times[slot] else { return false }
                let mealAt = today.addingTimeInterval(Double(minute) * 60)
                return mealAt < evening && !mealBetween(mealAt.addingTimeInterval(-mealEarly), evening)
                    && sent["no:meal:\(todayKey):\(slot.rawValue)"] == nil
            }
            if !gaps.isEmpty { due.append(Due(kind: .dayGaps, at: evening, key: "gaps:\(todayKey)", gaps: gaps)) }
        }

        for offset in -1...1 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let start = calendar.startOfDay(for: date)
            let day = dayKey(start, calendar: calendar)
            let times = MealTimes.times(DayKind.of(start, timeZone: timeZone), learned: learned, fixed: settings.fixed)
            for slot in reminderSlots {
                guard let minute = times[slot] else { continue }
                let mealAt = start.addingTimeInterval(Double(minute) * 60)
                let eaten = mealBetween(mealAt.addingTimeInterval(-mealEarly), max(now, mealAt))
                if eaten { continue }
                let key = "\(day):\(slot.rawValue)"
                if settings.mealMissing {
                    due.append(Due(kind: .mealMissing, at: mealAt.addingTimeInterval(mealWait),
                                   key: "meal:\(key)", slot: slot))
                }
                let pre = mealAt.addingTimeInterval(-before)
                if fingerPrickMode, settings.beforeMeals, !prickNear(pre) {
                    due.append(Due(kind: .beforeMeal, at: pre, key: "pre:\(key)", slot: slot))
                }
            }
            let bed = start.addingTimeInterval(Double(settings.bedtimeMinute) * 60)
            if fingerPrickMode, settings.bedtime, !prickNear(bed) {
                due.append(Due(kind: .bedtime, at: bed, key: "bed:\(day)"))
            }
        }

        if fingerPrickMode, settings.afterMeals {
            for meal in meals {
                let coversAfter = meal.at.addingTimeInterval(90 * 60)
                if pricks.contains(where: { $0.at > coversAfter }) { continue }
                due.append(Due(kind: .afterMeal, at: meal.at.addingTimeInterval(after),
                               key: "post:\(meal.id.uuidString.lowercased())", since: meal.at))
            }
        }

        if fingerPrickMode, settings.afterLow, let prick = pricks.last, prick.mgDl < low {
            let prefix = "low:\(epochMillis(prick.at)):"
            let asked = sent.keys.filter { $0.hasPrefix(prefix) }.count
            if asked < lowAsks {
                let at = prick.at.addingTimeInterval(lowRecheck * Double(asked + 1))
                due.append(Due(kind: .afterLow, at: at, key: "\(prefix)\(asked)", mgDl: prick.mgDl, since: prick.at))
            }
        }

        let cappedSent = sent.filter { key, at in
            capped(key) && calendar.isDate(at, inSameDayAs: today)
        }.count
        let cap = min(max(settings.cap, CheckSettings.capRange.lowerBound), CheckSettings.capRange.upperBound)
        return due.compactMap { item -> Due? in
            guard sent[item.key] == nil, cappedSent < cap || !item.kind.capped else { return nil }
            var item = item
            if let until = snoozed[item.key] { item.at = max(item.at, until) }
            return now.timeIntervalSince(item.at) <= grace ? item : nil
        }.sorted { $0.at < $1.at }
    }

    private static func capped(_ key: String) -> Bool {
        key.hasPrefix("pre:") || key.hasPrefix("post:") || key.hasPrefix("bed:")
    }

    private static func dayKey(_ at: Date, calendar: Calendar) -> String {
        let date = calendar.dateComponents([.year, .month, .day], from: at)
        return String(format: "%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)
    }
}

/// Checks whether a recent rise has a logbook explanation.
public enum RiseCheck {
    public static let rise = 30
    public static let from = 120
    public static let window: TimeInterval = 20 * 60
    public static let perDay = 2
    public static let apart: TimeInterval = 3 * 3600
    private static let explained: TimeInterval = 90 * 60
    private static let afterWorkout: TimeInterval = 2 * 3600

    public static func unexplained(_ readings: [Reading], events: [LogEntry], now: Date,
                                   timeZone: TimeZone = .current, asked: [Date]) -> Bool {
        let fresh = readings.filter { $0.at <= now }.sorted { $0.at < $1.at }
        guard let latest = fresh.last, now.timeIntervalSince(latest.at) <= 10 * 60 else { return false }
        let startAt = latest.at.addingTimeInterval(-window)
        let halfAt = latest.at.addingTimeInterval(-window / 2)
        guard let start = fresh.last(where: { $0.at <= startAt }),
              latest.at.timeIntervalSince(start.at) <= window + 5 * 60,
              let half = fresh.last(where: { $0.at <= halfAt }),
              latest.mgDl >= from, latest.mgDl - start.mgDl >= rise, latest.mgDl > half.mgDl else { return false }

        let hasExplanation = events.contains { entry in
            guard entry.at <= now else { return false }
            switch entry.kind {
            case .carb, .insulin: return now.timeIntervalSince(entry.at) <= explained
            case .activity:
                let minutes = (entry.value ?? 0).rounded(.towardZero)
                let end = entry.at.addingTimeInterval(minutes.isNaN ? 0 : minutes * 60)
                return now.timeIntervalSince(end) <= afterWorkout
            default: return false
            }
        }
        if hasExplanation { return false }
        let calendar = localCalendar(timeZone)
        return asked.filter { calendar.isDate($0, inSameDayAs: now) }.count < perDay
            && !asked.contains { now.timeIntervalSince($0) < apart }
    }
}

/// Follow-up checks for rapid insulin that was already logged.
public enum DoseCheck {
    public static let NO_FOOD = "no_food"
    public static let CORRECTION = "correction"
    public static let noFoodAfter: TimeInterval = 30 * 60
    public static let correctionAfter: TimeInterval = 2 * 3600

    public enum Outcome: String, CaseIterable, Sendable {
        case noFood = "NO_FOOD", comingDown = "COMING_DOWN", stillHigh = "STILL_HIGH", dropping = "DROPPING"
    }

    /// The nearest reading within 15 minutes.
    public static func glucoseAt(_ readings: [Reading], at: Date) -> Int? {
        let target = epochMillis(at)
        func distance(_ reading: Reading) -> Int64 { abs(epochMillis(reading.at) - target) }
        guard let nearest = readings.min(by: { distance($0) < distance($1) }),
              distance(nearest) <= 15 * 60_000 else { return nil }
        return nearest.mgDl
    }

    public static func noFood(_ dose: LogEntry, events: [LogEntry], readings: [Reading], now: Date) -> Bool {
        guard isRapid(dose), let before = glucoseAt(readings, at: dose.at), before <= TargetRange.high else { return false }
        return !foodAround(dose, events: events, until: now)
    }

    /// How glucose changed after a dose taken while high, with no food logged around it.
    public static func correctionOutcome(_ dose: LogEntry, events: [LogEntry], readings: [Reading],
                                         now: Date) -> Outcome? {
        let high = TargetRange.high
        guard isRapid(dose), let before = glucoseAt(readings, at: dose.at), before > high,
              !foodAround(dose, events: events, until: now),
              let latest = readings.last, now.timeIntervalSince(latest.at) <= 15 * 60 else { return nil }
        var perMinute = 0.0
        if let tenAgo = readings.last(where: { latest.at.timeIntervalSince($0.at) >= 10 * 60 }) {
            let minutes = max(1, floor(latest.at.timeIntervalSince(tenAgo.at) / 60))
            perMinute = Double(latest.mgDl - tenAgo.mgDl) / minutes
        }
        if latest.mgDl < 120, perMinute <= -1 { return .dropping }
        if latest.mgDl > high, before - latest.mgDl < 30 { return .stillHigh }
        return .comingDown
    }

    private static func isRapid(_ dose: LogEntry) -> Bool {
        dose.kind == .insulin && (dose.value ?? 0) > 0 && dose.mealId == nil
    }

    private static func foodAround(_ dose: LogEntry, events: [LogEntry], until: Date) -> Bool {
        let since = dose.at.addingTimeInterval(-3600)
        return events.contains {
            $0.kind == .carb && ($0.value ?? 0) >= 10 && !$0.summary && $0.at >= since && $0.at <= until
        }
    }
}

public enum MealReminder {
    public static let wait: TimeInterval = 20 * 60

    /// Whether a recent meal has no linked or nearby rapid insulin in the logbook.
    public static func needsInsulin(_ meal: LogEntry, events: [LogEntry], now: Date) -> Bool {
        guard meal.kind == .carb, !meal.treatment, !meal.summary, !((meal.value ?? 0) < 10),
              meal.at <= now, now.timeIntervalSince(meal.at) <= 3 * 3600 else { return false }
        let since = meal.at.addingTimeInterval(-3600)
        return !events.contains { entry in
            entry.kind == .insulin && (entry.value ?? 0) > 0
                && (entry.mealId == meal.id || (entry.at >= since && entry.at <= now))
        }
    }
}

public struct MorningSummarySettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var minuteOfDay: Int

    public init(enabled: Bool = false, minuteOfDay: Int = 8 * 60) {
        self.enabled = enabled
        self.minuteOfDay = minuteOfDay
    }
}

public struct Yesterday: Equatable, Sendable {
    public let inRange: Int
    public let lows: Int
    public let lowest: Int?
    public let highMinutes: Int

    public init(inRange: Int, lows: Int, lowest: Int?, highMinutes: Int) {
        self.inRange = inRange
        self.lows = lows
        self.lowest = lowest
        self.highMinutes = highMinutes
    }
}

public enum MorningSummary {
    private static let maxGap: TimeInterval = 15 * 60
    private static let minCovered = 6 * 3600

    /// The resource key and its numbers for one part of the summary.
    public enum Word: Equatable, Sendable {
        case title(inRange: Int)
        case noLows
        case lows(count: Int, lowest: Int)
        case noHighs
        case highs(minutes: Int)
        case insight

        public var key: String {
            switch self {
            case .title: return "morning_title"
            case .noLows: return "morning_no_lows"
            case .lows: return "morning_lows"
            case .noHighs: return "morning_no_highs"
            case .highs: return "morning_highs"
            case .insight: return "morning_insight"
            }
        }
    }

    /// Summarizes the half-open interval when it has at least six hours of readings.
    public static func yesterday(_ all: [Reading], from: Date, to: Date) -> Yesterday? {
        let readings = all.filter { $0.at >= from && $0.at < to }.sorted { $0.at < $1.at }
        let gaps = readings.indices.map { index -> TimeInterval in
            let next = index + 1 < readings.count ? readings[index + 1].at : to
            return next.timeIntervalSince(readings[index].at)
        }
        let seconds = gaps.map { Int(floor(min($0, maxGap))) }
        guard seconds.reduce(0, +) >= minCovered,
              let summary = InsightEngine.summary(readings, now: to) else { return nil }

        let lows = lowNadirs(readings, gaps: gaps, seconds: seconds)
        let highSeconds = readings.indices.reduce(0) { total, index in
            total + (readings[index].mgDl > 180 ? seconds[index] : 0)
        }
        return Yesterday(inRange: roundToInt(summary.inRange), lows: lows.count, lowest: lows.min(),
                         highMinutes: highSeconds / 60)
    }

    /// The title, low and high parts, and optional insight, in display order.
    public static func words(_ y: Yesterday, hasInsight: Bool = false) -> [Word] {
        let lows: Word = y.lows == 0 ? .noLows : .lows(count: y.lows, lowest: y.lowest ?? 0)
        let highs: Word = y.highMinutes < 5 ? .noHighs : .highs(minutes: y.highMinutes)
        var result: [Word] = [.title(inRange: y.inRange), lows, highs]
        if hasInsight { result.append(.insight) }
        return result
    }

    // The shared episode classifier was unavailable. Use 15 minutes of contiguous low coverage.
    private static func lowNadirs(_ readings: [Reading], gaps: [TimeInterval], seconds: [Int]) -> [Int] {
        var nadirs: [Int] = []
        var lowest = Int.max
        var covered = 0

        func finish() {
            if covered >= 15 * 60 { nadirs.append(lowest) }
            lowest = Int.max
            covered = 0
        }

        for index in readings.indices {
            let mgDl = readings[index].mgDl
            if mgDl >= 70 {
                finish()
                continue
            }
            lowest = min(lowest, mgDl)
            if gaps[index] > maxGap {
                finish()
            } else {
                covered += seconds[index]
            }
        }
        finish()
        return nadirs
    }
}

public enum PenKind: String, CaseIterable, Codable, Sendable {
    case rapid = "RAPID", long = "LONG"

    public var type: LogEntry.Kind { self == .rapid ? .insulin : .basal }
}

public struct Stock: Codable, Equatable, Sendable {
    public var penUnits: Int
    public var pens: Int
    public var openLeft: Double
    public var at: Date

    public init(penUnits: Int, pens: Int, openLeft: Double, at: Date) {
        self.penUnits = penUnits
        self.pens = pens
        self.openLeft = openLeft
        self.at = at
    }
}

public struct Pickup: Codable, Equatable, Sendable {
    /// The pickup's local calendar date.
    public var next: Date?
    public var everyDays: Int
    public var remindDays: Int

    public init(next: Date? = nil, everyDays: Int = 30, remindDays: Int = 3) {
        self.next = next
        self.everyDays = everyDays
        self.remindDays = remindDays
    }
}

/// Counts insulin stock and estimates how long it will last.
public enum Supply {
    public static let priming = 2.0
    public static let lowDays = 5

    public static func remaining(_ stock: Stock, events: [LogEntry], kind: PenKind) -> Double {
        let used = events.reduce(0.0) { total, entry in
            guard entry.kind == kind.type, entry.at > stock.at, let units = entry.value, units > 0 else { return total }
            return total + units + priming
        }
        return Double(stock.pens) * Double(stock.penUnits) + stock.openLeft - used
    }

    /// Average units per calendar day, with at least three days of doses in the last 14 days.
    public static func perDay(_ events: [LogEntry], kind: PenKind, now: Date, timeZone: TimeZone = .current) -> Double? {
        let since = now.addingTimeInterval(-14 * 86_400)
        let calendar = localCalendar(timeZone)
        var days: Set<Date> = []
        var used = 0.0
        for entry in events where entry.kind == kind.type && entry.at > since && entry.at <= now {
            guard let units = entry.value, units > 0 else { continue }
            used += units + priming
            days.insert(calendar.startOfDay(for: entry.at))
        }
        guard days.count >= 3, let first = days.min() else { return nil }
        let elapsed = daysBetween(first, now, calendar: calendar)
        return used / Double(max(1, elapsed) + 1)
    }

    public static func daysLeft(_ remaining: Double, perDay: Double?) -> Int? {
        guard let perDay, perDay > 0 else { return nil }
        let days = floor(max(remaining, 0) / perDay)
        return days.isNaN ? 0 : Int(min(days, Double(Int32.max)))
    }

    public static func addPens(_ stock: Stock, remainingNow: Double, added: Int, now: Date) -> Stock {
        let unopened = Double(stock.pens) * Double(stock.penUnits)
        let open = min(max(remainingNow - unopened, 0), Double(stock.penUnits))
        return Stock(penUnits: stock.penUnits, pens: stock.pens + added, openLeft: open, at: now)
    }

    public static func openPen(_ stock: Stock, now: Date) -> Stock {
        Stock(penUnits: stock.penUnits, pens: max(stock.pens - 1, 0), openLeft: Double(stock.penUnits), at: now)
    }

    public static func daysToPickup(_ p: Pickup, today: Date, timeZone: TimeZone = .current) -> Int? {
        p.next.map { daysBetween(today, $0, calendar: localCalendar(timeZone)) }
    }
}

public enum SuppliesReminder {
    /// The resource key for the pickup's timing.
    public static func pickupLine(daysTo: Int) -> String {
        if daysTo < 0 { return "pickup_overdue" }
        return daysTo == 0 ? "pickup_today" : "pickup_on"
    }
}

public enum LabKind: String, CaseIterable, Codable, Sendable {
    case hba1c = "HBA1C", creatinine = "CREATININE", cystatinC = "CYSTATIN_C"
    case egfr = "EGFR", uacr = "UACR", ldl = "LDL"

    public var unit: String {
        switch self {
        case .hba1c: return "%"
        case .creatinine, .ldl: return "mg/dL"
        case .cystatinC: return "mg/L"
        case .egfr: return "mL/min/1.73m²"
        case .uacr: return "mg/g"
        }
    }

    public var dueDays: Int { self == .hba1c ? 90 : 365 }
}

public struct LabResult: Codable, Equatable, Sendable {
    public let kind: LabKind
    public let value: Double
    /// The result's local calendar date.
    public let date: Date

    public init(kind: LabKind, value: Double, date: Date) {
        self.kind = kind
        self.value = value
        self.date = date
    }
}

public struct AutoQuestion: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case basalUp = "BASAL_UP", basalDown = "BASAL_DOWN", dawn = "DAWN"
        case lowsAt = "LOWS_AT", highsAt = "HIGHS_AT", mealHigh = "MEAL_HIGH", mealLow = "MEAL_LOW"
        case rebounds = "REBOUNDS", basalHabits = "BASAL_HABITS", activityLows = "ACTIVITY_LOWS"
        case stacking = "STACKING", hba1cDue = "HBA1C_DUE", kidneyDue = "KIDNEY_DUE", lipidsDue = "LIPIDS_DUE"
    }

    public let kind: Kind
    public let a: Int
    public let b: Int
    public let slot: MealSlot?

    public init(kind: Kind, a: Int = 0, b: Int = 0, slot: MealSlot? = nil) {
        self.kind = kind
        self.a = a
        self.b = b
        self.slot = slot
    }
}

public enum Clinic {
    /// The fields needed from Insights. The shared enum's payloads were unavailable.
    public enum Finding: Equatable, Sendable {
        case basalDrift(medianDrift: Int, attention: Bool)
        case dawnRise(medianRise: Int)
        case recurringLows(fromHour: Int, toHour: Int)
        case recurringHighs(fromHour: Int, toHour: Int)
        case mealOutcomes(slot: MealSlot, lowWithin4h: Int, attention: Bool)
        case rebounds
        case basalHabits(attention: Bool)
        case activityLows
        case stacking
    }

    public static func latest(_ labs: [LabResult], timeZone: TimeZone = .current) -> [LabKind: LabResult] {
        let calendar = localCalendar(timeZone)
        var result: [LabKind: LabResult] = [:]
        for lab in labs {
            if let current = result[lab.kind],
               calendar.compare(lab.date, to: current.date, toGranularity: .day) != .orderedDescending { continue }
            result[lab.kind] = lab
        }
        return result
    }

    /// A lab is due when its interval has passed or there is no result.
    public static func due(_ kind: LabKind, labs: [LabResult], today: Date, timeZone: TimeZone = .current) -> Bool {
        let results = latest(labs, timeZone: timeZone)
        return due(kind, latest: results, today: today, calendar: localCalendar(timeZone))
    }

    /// Questions from findings, followed by questions for due labs.
    public static func questions(_ insights: [Finding], labs: [LabResult], today: Date,
                                 timeZone: TimeZone = .current) -> [AutoQuestion] {
        var result = insights.compactMap(question)
        let results = latest(labs, timeZone: timeZone)
        let calendar = localCalendar(timeZone)
        func isDue(_ kind: LabKind) -> Bool { due(kind, latest: results, today: today, calendar: calendar) }
        if isDue(.hba1c) { result.append(AutoQuestion(kind: .hba1cDue)) }
        if isDue(.egfr) || isDue(.uacr) { result.append(AutoQuestion(kind: .kidneyDue)) }
        if isDue(.ldl) { result.append(AutoQuestion(kind: .lipidsDue)) }
        var unique: [AutoQuestion] = []
        for question in result where !unique.contains(question) { unique.append(question) }
        return unique
    }

    private static func due(_ kind: LabKind, latest: [LabKind: LabResult], today: Date, calendar: Calendar) -> Bool {
        guard let lab = latest[kind] else { return true }
        return daysBetween(lab.date, today, calendar: calendar) >= kind.dueDays
    }

    private static func question(_ finding: Finding) -> AutoQuestion? {
        switch finding {
        case .basalDrift(let drift, let attention):
            return attention ? AutoQuestion(kind: drift > 0 ? .basalUp : .basalDown, a: abs(drift)) : nil
        case .dawnRise(let rise): return AutoQuestion(kind: .dawn, a: rise)
        case .recurringLows(let from, let to): return AutoQuestion(kind: .lowsAt, a: from, b: to)
        case .recurringHighs(let from, let to): return AutoQuestion(kind: .highsAt, a: from, b: to)
        case .mealOutcomes(let slot, let lows, let attention):
            if lows >= 2 { return AutoQuestion(kind: .mealLow, slot: slot) }
            return attention ? AutoQuestion(kind: .mealHigh, slot: slot) : nil
        case .rebounds: return AutoQuestion(kind: .rebounds)
        case .basalHabits(let attention): return attention ? AutoQuestion(kind: .basalHabits) : nil
        case .activityLows: return AutoQuestion(kind: .activityLows)
        case .stacking: return AutoQuestion(kind: .stacking)
        }
    }
}

private func daysBetween(_ from: Date, _ to: Date, calendar: Calendar) -> Int {
    let utc = localCalendar(TimeZone(secondsFromGMT: 0)!)
    func civilDay(_ at: Date) -> Date {
        utc.date(from: calendar.dateComponents([.year, .month, .day], from: at))!
    }
    return utc.dateComponents([.day], from: civilDay(from), to: civilDay(to)).day ?? 0
}

/// A bounded alarm history and its Android line format.
public enum AlarmLog {
    public static let keep = 60

    public enum Kind: String, CaseIterable, Sendable {
        case fired = "FIRED", treated = "TREATED", snoozed = "SNOOZED", dismissed = "DISMISSED", resolved = "RESOLVED"
    }

    public struct Entry: Equatable, Sendable {
        public let at: Date
        public let type: AlarmType
        public let kind: Kind
        public let mgDl: Int?
        public let minutes: Int
        public let sounded: Bool
        public let screen: Bool
        public let posted: Bool
        public let test: Bool
        public let who: String?

        public init(at: Date, type: AlarmType, kind: Kind, mgDl: Int? = nil, minutes: Int = 0,
                    sounded: Bool = true, screen: Bool = true, posted: Bool = true, test: Bool = false,
                    who: String? = nil) {
            self.at = at
            self.type = type
            self.kind = kind
            self.mgDl = mgDl
            self.minutes = minutes
            self.sounded = sounded
            self.screen = screen
            self.posted = posted
            self.test = test
            self.who = who
        }
    }

    private static let typeNames: [AlarmType: String] = [
        .urgentLow: "URGENT_LOW", .low: "LOW", .goingLow: "GOING_LOW", .high: "HIGH",
        .signalLoss: "SIGNAL_LOSS", .fallingFast: "FALLING_FAST", .risingFast: "RISING_FAST",
    ]

    public static func add(_ entry: Entry, to entries: [Entry]) -> [Entry] {
        Array(entries.suffix(keep - 1)) + [entry]
    }

    public static func encode(_ e: Entry) -> String {
        let who = (e.who ?? "").replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
        let flags = (e.sounded ? "s" : "") + (e.screen ? "v" : "") + (e.posted ? "n" : "") + (e.test ? "t" : "")
        let fields = [String(epochMillis(e.at)), typeNames[e.type]!, e.kind.rawValue,
                      e.mgDl.map { String($0) } ?? "", String(e.minutes), flags, who]
        return fields.joined(separator: "|")
    }

    /// Returns nil for an unreadable line.
    public static func decode(_ line: String) -> Entry? {
        let fields = line.components(separatedBy: "|")
        guard fields.count >= 7, let millis = Int64(fields[0]),
              let type = typeNames.first(where: { $0.value == fields[1] })?.key,
              let kind = Kind(rawValue: fields[2]), let minutes = Int32(fields[4]) else { return nil }
        let flags = fields[5].unicodeScalars
        let who = fields[6].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : fields[6]
        return Entry(at: Date(timeIntervalSince1970: Double(millis) / 1000),
                     type: type, kind: kind, mgDl: Int32(fields[3]).map { Int($0) }, minutes: Int(minutes),
                     sounded: flags.contains("s"), screen: flags.contains("v"), posted: flags.contains("n"),
                     test: flags.contains("t"), who: who)
    }
}

public enum InjectionRegion: String, CaseIterable, Sendable {
    case abdomen = "ABDOMEN", thigh = "THIGH", arm = "ARM", buttock = "BUTTOCK"
}

public enum InjectionSite: String, CaseIterable, Sendable {
    case abdomenLeft = "ABDOMEN_LEFT", abdomenRight = "ABDOMEN_RIGHT"
    case thighLeft = "THIGH_LEFT", thighRight = "THIGH_RIGHT"
    case armLeft = "ARM_LEFT", armRight = "ARM_RIGHT"
    case buttockLeft = "BUTTOCK_LEFT", buttockRight = "BUTTOCK_RIGHT"

    public var region: InjectionRegion {
        switch self {
        case .abdomenLeft, .abdomenRight: return .abdomen
        case .thighLeft, .thighRight: return .thigh
        case .armLeft, .armRight: return .arm
        case .buttockLeft, .buttockRight: return .buttock
        }
    }

    public var left: Bool { rawValue.hasSuffix("_LEFT") }
    public var other: InjectionSite { Self.allCases.first { $0.region == region && $0.left != left }! }
}

public enum FingerDigit: String, CaseIterable, Sendable {
    case middle = "MIDDLE", ring = "RING", pinky = "PINKY", index = "INDEX", thumb = "THUMB"
}

public enum Finger: String, CaseIterable, Sendable {
    case leftMiddle = "LEFT_MIDDLE", rightMiddle = "RIGHT_MIDDLE"
    case leftRing = "LEFT_RING", rightRing = "RIGHT_RING"
    case leftPinky = "LEFT_PINKY", rightPinky = "RIGHT_PINKY"
    case leftIndex = "LEFT_INDEX", rightIndex = "RIGHT_INDEX"
    case leftThumb = "LEFT_THUMB", rightThumb = "RIGHT_THUMB"

    public var digit: FingerDigit {
        switch self {
        case .leftMiddle, .rightMiddle: return .middle
        case .leftRing, .rightRing: return .ring
        case .leftPinky, .rightPinky: return .pinky
        case .leftIndex, .rightIndex: return .index
        case .leftThumb, .rightThumb: return .thumb
        }
    }

    public var left: Bool { rawValue.hasPrefix("LEFT_") }
}

extension LogEntry {
    public var injectionSite: InjectionSite? { site.flatMap { InjectionSite(rawValue: $0) } }

    public var finger: Finger? {
        kind == .fingerstick ? site.flatMap { Finger(rawValue: $0) } : nil
    }
}

/// Rotates injection sites separately for each kind of insulin.
public enum InjectionSites {
    public struct Crowded: Equatable, Sendable {
        public let site: InjectionSite
        public let count: Int
        public let total: Int
        public let type: LogEntry.Kind

        public init(site: InjectionSite, count: Int, total: Int, type: LogEntry.Kind) {
            self.site = site
            self.count = count
            self.total = total
            self.type = type
        }
    }

    private typealias Use = (site: InjectionSite, at: Date)

    /// The longest-rested logged site, or the other side after only one site was used.
    public static func next(_ history: [LogEntry], type: LogEntry.Kind) -> InjectionSite? {
        let doses = dosesOf(history, type: type)
        guard let last = doses.last?.site else { return nil }
        var lastUse: [InjectionSite: Date] = [:]
        var order: [InjectionSite] = []
        for dose in doses where dose.site != last {
            if lastUse[dose.site] == nil { order.append(dose.site) }
            lastUse[dose.site] = dose.at
        }
        return order.min { lastUse[$0]! < lastUse[$1]! } ?? last.other
    }

    public static func lastUsed(_ history: [LogEntry], type: LogEntry.Kind, site: InjectionSite) -> Date? {
        dosesOf(history, type: type).last { $0.site == site }?.at
    }

    public static func counts(_ history: [LogEntry], type: LogEntry.Kind, since: Date) -> [InjectionSite: Int] {
        tally(dosesOf(history, type: type).filter { $0.at >= since })
    }

    /// The first insulin kind with ten doses or more and at least half at one spot.
    public static func crowded(_ history: [LogEntry], now: Date, days: Int = 14) -> Crowded? {
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        for type in [LogEntry.Kind.insulin, .basal] {
            let doses = dosesOf(history, type: type).filter { $0.at >= since }
            guard doses.count >= 10 else { continue }
            let counts = tally(doses)
            guard let top = doses.max(by: { counts[$0.site, default: 0] < counts[$1.site, default: 0] }) else { continue }
            let count = counts[top.site, default: 0]
            if count * 2 >= doses.count { return Crowded(site: top.site, count: count, total: doses.count, type: type) }
        }
        return nil
    }

    private static func dosesOf(_ history: [LogEntry], type: LogEntry.Kind) -> [Use] {
        history.compactMap { entry -> Use? in
            guard entry.kind == type, let site = entry.injectionSite else { return nil }
            return (site, entry.at)
        }.sorted { $0.at < $1.at }
    }

    private static func tally(_ doses: [Use]) -> [InjectionSite: Int] {
        doses.reduce(into: [:]) { $0[$1.site, default: 0] += 1 }
    }
}

/// Rotates fingertips in the order of longest rest.
public enum FingerSites {
    public static func next(_ history: [LogEntry]) -> Finger? {
        let pricks = pricks(history)
        guard let last = pricks.last?.finger else { return nil }
        var lastUse: [Finger: Date] = [:]
        for prick in pricks { lastUse[prick.finger] = prick.at }
        return Finger.allCases.filter { $0.digit != .thumb && $0 != last }.min {
            (lastUse[$0] ?? .distantPast) < (lastUse[$1] ?? .distantPast)
        }
    }

    public static func lastUsed(_ history: [LogEntry], finger: Finger) -> Date? {
        pricks(history).last { $0.finger == finger }?.at
    }

    private static func pricks(_ history: [LogEntry]) -> [(finger: Finger, at: Date)] {
        history.compactMap { entry -> (finger: Finger, at: Date)? in
            entry.finger.map { ($0, entry.at) }
        }.sorted { $0.at < $1.at }
    }
}

/// The parent PIN and its Android storage format.
public enum ParentLock {
    public static let adultAge = 18

    public static func appliesTo(_ ageYears: Int?) -> Bool {
        ageYears.map { $0 < adultAge } ?? true
    }

    public static func valid(_ pin: String) -> Bool {
        (4...8).contains(pin.utf16.count) && pin.unicodeScalars.allSatisfy {
            $0.value <= 0xffff && $0.properties.generalCategory == .decimalNumber
        }
    }

    /// Encodes a Base64 salt and the hex SHA-256 of the salt followed by the PIN.
    public static func encode(_ pin: String, salt: Data? = nil) -> String {
        let salt = salt ?? Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        return "\(salt.base64EncodedString()):\(hash(salt, pin: pin))"
    }

    public static func matches(_ pin: String, stored: String?) -> Bool {
        guard let fields = stored?.components(separatedBy: ":"), fields.count == 2 else { return false }
        var encodedSalt = fields[0]
        if !encodedSalt.contains("=") {
            let remainder = encodedSalt.utf8.count % 4
            guard remainder != 1 else { return false }
            if remainder != 0 { encodedSalt += String(repeating: "=", count: 4 - remainder) }
        }
        guard let salt = Data(base64Encoded: encodedSalt), fields[1].utf8.count == 64 else { return false }
        let actual = hash(salt, pin: pin)
        var difference: UInt8 = 0
        for (a, b) in zip(actual.utf8, fields[1].utf8) { difference |= a ^ b }
        return difference == 0
    }

    private static func hash(_ salt: Data, pin: String) -> String {
        var bytes = salt
        bytes.append(contentsOf: pin.utf8)
        return SHA256.hash(data: bytes).map { String(format: "%02x", Int($0)) }.joined()
    }
}

public enum AfterWorkoutCheck {
    /// Workouts that ended at least 30 and fewer than 90 minutes ago.
    public static func dueWorkouts(_ events: [LogEntry], now: Date, done: Set<UUID>) -> [LogEntry] {
        events.filter { entry in
            guard entry.kind == .activity, !done.contains(entry.id) else { return false }
            let seconds = ((entry.value ?? 0) * 60).rounded(.towardZero)
            let end = entry.at.addingTimeInterval(seconds.isNaN ? 0 : seconds)
            let since = now.timeIntervalSince(end)
            return since >= 30 * 60 && since < 90 * 60
        }
    }
}

// The app owns scheduling, notification rendering, storage and the supplied insulin advice exclusions.
