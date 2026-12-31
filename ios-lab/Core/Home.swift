import Foundation

/// The next step accompanying a Home brief.
public enum Step: Equatable, Sendable {
    case fastCarbs, recheck, carbsReady, ketones, water, waterWalk, dontStack, letItSettle, logMeal
    case snackIfMealFar, carbsByBed, carbsWithYou, bedtimeSnack, fingerprickFirst
    case breakFast, recheckHour, urgentCare, extraInsulin
}

/// The observation that matters most right now.
public enum Brief: Equatable, Sendable {
    case low(insulin: Double, again: Bool = false, breakFast: Bool = false)
    case treated(at: Date)
    case breakFastHigh
    case fastCheck(mgDl: Int)
    case ketones(mmol: Double, band: Modes.KetoneBand)
    case ketonesDue
    case headingLow(minutes: Int, insulin: Double)
    case veryHighFor(minutes: Int, insulin: Double = 0)
    case rebound(lowAt: Date)
    case insulinWorking(units: Double)
    case highFor(minutes: Int, over250: Bool)
    case backFromLow(lowAt: Date)
    case risingNoMeal
    case bedtime(mgDl: Int, insulin: Bool)
    case activeToday(night: Bool)
    case newSensor
    case afterMeal(grams: Int?, at: Date)
    case lateRise(at: Date, protein: Int?, fat: Int?)
    case dawnRise, quietNight, goodNight
    case inRangeFor(minutes: Int)
    case goodDay(percent: Int)
    case steady(variant: Int)

    public var step: Step? {
        switch self {
        case .low: return .fastCarbs
        case .treated: return .recheck
        case .breakFastHigh: return .breakFast
        case .fastCheck: return .recheckHour
        case .ketones(_, let band):
            switch band {
            case .danger: return .urgentCare
            case .high: return .extraInsulin
            default: return .ketones
            }
        case .ketonesDue, .veryHighFor: return .ketones
        case .headingLow: return .carbsReady
        case .rebound: return .letItSettle
        case .insulinWorking: return .dontStack
        case .highFor(let minutes, let over250): return over250 ? .water : minutes >= 60 ? .waterWalk : nil
        case .backFromLow: return .snackIfMealFar
        case .risingNoMeal: return .logMeal
        case .bedtime: return .bedtimeSnack
        case .activeToday(let night): return night ? .carbsByBed : .carbsWithYou
        case .newSensor: return .fingerprickFirst
        case .afterMeal, .lateRise, .dawnRise, .quietNight, .goodNight, .inRangeFor, .goodDay, .steady: return nil
        }
    }
}

/// The sensor's current phase and the times Home needs.
public enum SensorLife: Equatable, Sendable {
    case warmingUp(minutesLeft: Int)
    case running(startedAt: Date, endsAt: Date)
    case ended(endedAt: Date)
}

/// The connection status reported by the reading source.
public enum SourceStatus: Equatable, Sendable {
    case disconnected, connecting, warmingUp, connected, stale, error
}

/// The glucose state Home can show.
public enum HomeUiState: Equatable, Sendable {
    public enum Why: Equatable, Sendable { case sensorEnded, noReadings, noSensor }

    case inRange(glucoseMgDl: Int, trend: TrendDirection?, recentReadings: [Reading])
    case low(glucoseMgDl: Int, trend: TrendDirection?)
    case high(glucoseMgDl: Int, trend: TrendDirection?, recentReadings: [Reading])
    case urgent(glucoseMgDl: Int, trend: TrendDirection?)
    case warmingUp(minutesRemaining: Int, provisionalMgDl: Int? = nil)
    case stale(lastGlucoseMgDl: Int, minutesAgo: Int, recentReadings: [Reading])
    case noSensor, sensorEnded
    case fingerPrick(why: Why, last: FingerPricks.Prick?, today: [FingerPricks.Prick], minutesSinceReading: Int? = nil)
}

/// Maps sensor status, readings and finger-pricks to a Home state.
public enum HomeUiStateMapper {
    public static let STALE_AFTER = Feed.freshFor

    /// Pass the first-hour readings separately, including the latest if it was during warm-up.
    public static func map(_ status: SourceStatus, latest: Reading?, recent: [Reading], now: Date,
                           life: SensorLife? = nil, pricks: [FingerPricks.Prick] = [],
                           zone: TimeZone = .current, warmupReadings: [Reading] = []) -> HomeUiState {
        func provisional() -> Int? { WarmupReadings.settled(warmupReadings, now: now)?.mgDl }
        let base: HomeUiState
        switch life {
        case .ended?: base = .sensorEnded
        case .warmingUp(let minutes)?: base = .warmingUp(minutesRemaining: minutes, provisionalMgDl: provisional())
        default:
            if let latest, warmupReadings.contains(where: { $0.at == latest.at }) {
                base = .warmingUp(minutesRemaining: 0, provisionalMgDl: provisional())
            } else {
                base = byStatus(status, latest: latest, recent: recent, now: now, provisional: provisional)
            }
        }
        return fingerPrick(base, pricks: pricks, now: now, zone: zone) ?? base
    }

    private static func fingerPrick(_ base: HomeUiState, pricks: [FingerPricks.Prick], now: Date,
                                    zone: TimeZone) -> HomeUiState? {
        let past = pricks.filter { $0.at <= now }
        let why: HomeUiState.Why
        let minutes: Int?
        switch base {
        case .sensorEnded:
            why = .sensorEnded; minutes = nil
        case .stale(_, let age, _) where age >= Int(FingerPricks.modeAfter / 60):
            why = .noReadings; minutes = age
        case .noSensor where past.contains(where: { now.timeIntervalSince($0.at) <= 86400 }):
            why = .noSensor; minutes = nil
        default:
            return nil
        }
        let calendar = localCalendar(zone)
        return .fingerPrick(why: why, last: past.last, today: past.filter { calendar.isDate($0.at, inSameDayAs: now) },
                            minutesSinceReading: minutes)
    }

    private static func byStatus(_ status: SourceStatus, latest: Reading?, recent: [Reading],
                                 now: Date, provisional: () -> Int?) -> HomeUiState {
        if status == .disconnected { return .noSensor }
        if status == .warmingUp { return .warmingUp(minutesRemaining: 0, provisionalMgDl: provisional()) }
        guard let latest else { return .noSensor }
        let age = now.timeIntervalSince(latest.at)
        if status == .stale || age > STALE_AFTER {
            return .stale(lastGlucoseMgDl: latest.mgDl, minutesAgo: Int(age / 60), recentReadings: recent)
        }
        let v = latest.mgDl
        let trend = latest.trend.flatMap(TrendDirection.init(code:))
        if v < AlarmSettings.urgentLow { return .urgent(glucoseMgDl: v, trend: trend) }
        switch GlucoseMetrics.bracketFor(v, high: TargetRange.high) {
        case .veryLow, .low: return .low(glucoseMgDl: v, trend: trend)
        case .inRange: return .inRange(glucoseMgDl: v, trend: trend, recentReadings: recent)
        case .high, .veryHigh: return .high(glucoseMgDl: v, trend: trend, recentReadings: recent)
        }
    }
}

/// The parts of Now that can be hidden or reordered.
public enum NowPart: String, Codable, CaseIterable, Sendable {
    case chips = "CHIPS", goal = "GOAL", sensorEnding = "SENSOR_ENDING"
    case next = "NEXT", graph = "GRAPH", stats = "STATS", dose = "DOSE"

    public var label: String { "now_part_" + (self == .sensorEnding ? "sensor" : rawValue.lowercased()) }
    public var what: String { label + "_what" }
}

/// The saved order and visibility of Now's parts.
public struct NowLayout: Equatable, Sendable {
    public static let FIXED: [NowPart] = [.chips, .goal, .sensorEnding]
    // Keep the dose token in saved layouts without adding dose logic.
    public static let MOVABLE: [NowPart] = [.next, .graph, .stats, .dose]

    public var order: [NowPart]
    public var hidden: Set<NowPart>

    public init(order: [NowPart] = NowLayout.MOVABLE, hidden: Set<NowPart> = []) {
        self.order = order; self.hidden = hidden
    }

    public func shows(_ p: NowPart) -> Bool { !hidden.contains(p) }

    public func encode() -> String {
        func names(_ parts: [NowPart]) -> String {
            parts.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",")
        }
        return names(order) + ";" + names(Self.FIXED)
    }

    public static func decode(_ s: String?) -> NowLayout {
        guard let s else { return NowLayout() }
        let tokens = s.split { $0 == ";" || $0 == "," }
        var order: [NowPart] = []
        var hidden: Set<NowPart> = []
        for token in tokens {
            let off = token.hasPrefix("-")
            guard let part = NowPart(rawValue: String(off ? token.dropFirst() : token)) else { continue }
            if MOVABLE.contains(part), !order.contains(part) { order.append(part) }
            if off { hidden.insert(part) }
        }
        return NowLayout(order: order + MOVABLE.filter { !order.contains($0) }, hidden: hidden)
    }
}

/// A number Home can show for the local day.
public enum HomeStat: String, Codable, CaseIterable, Sendable {
    case kcal = "KCAL", carbs = "CARBS", protein = "PROTEIN", fat = "FAT", rapid = "RAPID", long = "LONG"
    case tir = "TIR", average = "AVERAGE", lows = "LOWS", steps = "STEPS", water = "WATER"

    public var fromHealthConnect: Bool { self == .steps || self == .water }
}

public let MAX_HOME_STATS = 4
public let DEFAULT_HOME_STATS: [HomeStat] = [.kcal, .carbs, .rapid, .tir]

/// Picks one brief from the readings, logbook and active modes, in priority order.
public enum HomeBriefs {
    public static let STEADY_VARIANTS = 4
    public static let RICH_PROTEIN = 75
    public static let RICH_FAT = 40
    private static let minUnits = 0.5
    private static let gap: TimeInterval = 20 * 60
    private static let treatmentWait = 15

    /// Readings and events are oldest first. A brief needs a fresh reading.
    public static func of(_ readings: [Reading], events: [LogEntry], now: Date, zone: TimeZone = .current,
                          action: InsulinAction = InsulinAction(), life: SensorLife? = nil,
                          treatedAt: Date? = nil, modes: ActiveModes = ActiveModes()) -> Brief? {
        guard let latest = readings.last, now.timeIntervalSince(latest.at) <= HomeUiStateMapper.STALE_AFTER else { return nil }
        let v = latest.mgDl
        let top = TargetRange.high
        func ago(_ minutes: Int) -> Date { now.addingTimeInterval(-Double(minutes * 60)) }
        func last(_ kind: LogEntry.Kind, within minutes: Int) -> LogEntry? {
            let cutoff = ago(minutes)
            return events.last { $0.kind == kind && $0.at >= cutoff && $0.at <= now }
        }
        let total = InsulinOnBoard.total(events, now: now, action: action)
        let insulin = total >= minUnits ? total : 0
        if v < 70 {
            let cutoff = ago(treatmentWait)
            let times = [treatedAt, last(.carb, within: treatmentWait)?.at].compactMap { $0 }
            if let treated = times.filter({ $0 > cutoff }).max() { return .treated(at: treated) }
            let earlier = [treatedAt, last(.carb, within: 60)?.at].compactMap { $0 }.contains { $0 > ago(60) }
            return .low(insulin: insulin, again: earlier, breakFast: modes.fastingNow)
        }

        let hour = localCalendar(zone).component(.hour, from: now)
        let trend = latest.trend.flatMap(TrendDirection.init(code:))
        let rising = trend == .rising || trend == .risingFast
        let falling = trend == .falling || trend == .fallingFast
        let projected = Self.projected(readings.suffix(60), latest: latest)
        if projected < 70 {
            let minutes = Double(v - 70) * 20 / (Double(v) - projected)
            return .headingLow(minutes: max(1, Int(floor(minutes + 0.5))), insulin: insulin)
        }

        var lastKetoneCheck = modes.sickSince
        if modes.sick {
            let ketones = events.last { $0.kind == .ketone && $0.value != nil && $0.at >= ago(240) && $0.at <= now }
            if let mmol = ketones?.value {
                let band = Modes.ketoneBand(mmol)
                if band != .normal { return .ketones(mmol: mmol, band: band) }
            }
            lastKetoneCheck = events.last { $0.kind == .ketone }?.at ?? lastKetoneCheck
        }
        if let fast = fastingBrief(v, modes) { return fast }
        if let lastKetoneCheck, now.timeIntervalSince(lastKetoneCheck) >= Modes.KETONES_EVERY { return .ketonesDue }

        if v > 250 {
            let minutes = run(readings) { $0 > 250 }
            if minutes >= 120 { return .veryHighFor(minutes: minutes, insulin: insulin) }
        }
        let lastLow = InsightEngine.lowEpisodes(readings.filter { $0.at >= ago(180) }).last
        if v > top {
            if let lastLow { return .rebound(lowAt: lastLow.start) }
            if insulin > 0 { return .insulinWorking(units: insulin) }
        }

        if !falling, let rich = events.last(where: {
            $0.kind == .carb && !$0.treatment && $0.at >= ago(300) && $0.at <= ago(120)
                && (($0.protein ?? 0) >= Double(RICH_PROTEIN) || ($0.fat ?? 0) >= Double(RICH_FAT))
        }) {
            return .lateRise(at: rich.at, protein: rounded(rich.protein, atLeast: RICH_PROTEIN),
                             fat: rounded(rich.fat, atLeast: RICH_FAT))
        }
        if v > top || rising, let meal = events.last(where: {
            $0.kind == .carb && !$0.treatment && ($0.value ?? 1) > 0 && $0.at >= ago(180) && $0.at <= now
        }) {
            return .afterMeal(grams: rounded(meal.value, atLeast: 1), at: meal.at)
        }
        if v > top { return .highFor(minutes: run(readings) { $0 > top }, over250: v > 250) }
        if let lastLow, lastLow.end > ago(60) { return .backFromLow(lowAt: lastLow.start) }
        if rising { return (4...8).contains(hour) ? .dawnRise : .risingNoMeal }
        if (21...23).contains(hour), v < 110, insulin > 0 || falling { return .bedtime(mgDl: v, insulin: insulin > 0) }
        if (hour >= 20 || hour < 6), last(.activity, within: 12 * 60) != nil { return .activeToday(night: true) }
        if falling, v < 140, last(.activity, within: 6 * 60) != nil { return .activeToday(night: false) }
        if case .running(let startedAt, _)? = life, now < startedAt.addingTimeInterval(25 * 3600) { return .newSensor }
        if (0...4).contains(hour) { return .quietNight }

        let midnight = localCalendar(zone).startOfDay(for: now)
        if (5...10).contains(hour), goodNight(readings, midnight: midnight, top: top) { return .goodNight }
        let minutesInRange = run(readings) { $0 >= 70 && $0 <= top }
        if minutesInRange >= 180 { return .inRangeFor(minutes: minutesInRange) }
        if let percent = goodDay(readings, now: now, midnight: midnight, top: top) { return .goodDay(percent: percent) }
        let seconds = Int(floor(now.timeIntervalSince1970))
        return .steady(variant: seconds / 3600 % STEADY_VARIANTS)
    }

    /// Projects 20 minutes using whole seconds over the most recent readings.
    private static func projected(_ readings: ArraySlice<Reading>, latest: Reading) -> Double {
        let window = readings.filter { (0...15).contains(Int(floor(latest.at.timeIntervalSince($0.at)) / 60)) }
        guard window.count >= 3, let oldest = window.min(by: { $0.at < $1.at }) else { return .infinity }
        let minutes = floor(latest.at.timeIntervalSince(oldest.at)) / 60
        guard minutes >= 5 else { return .infinity }
        let rate = Double(latest.mgDl - oldest.mgDl) / minutes
        return Double(latest.mgDl) + rate * 20
    }

    private static func fastingBrief(_ mgDl: Int, _ modes: ActiveModes) -> Brief? {
        guard modes.fastingNow else { return nil }
        if mgDl > Modes.FAST_BREAK_HIGH { return .breakFastHigh }
        return mgDl < Modes.FAST_RECHECK ? .fastCheck(mgDl: mgDl) : nil
    }

    private static func rounded(_ value: Double?, atLeast minimum: Int) -> Int? {
        guard let value else { return nil }
        let result = Int(floor(value + 0.5))
        return result >= minimum ? result : nil
    }

    /// Minutes in the newest continuous stretch that matches the predicate.
    static func run(_ readings: [Reading], inside: (Int) -> Bool) -> Int {
        guard let latest = readings.last else { return 0 }
        var start = latest.at
        for reading in readings.reversed() {
            if !inside(reading.mgDl) || start.timeIntervalSince(reading.at) > gap { break }
            start = reading.at
        }
        return Int(latest.at.timeIntervalSince(start) / 60)
    }

    private static func goodNight(_ readings: [Reading], midnight: Date, top: Int) -> Bool {
        let end = midnight.addingTimeInterval(6 * 3600)
        let night = readings.filter { $0.at >= midnight && $0.at < end }
        guard let first = night.first, let last = night.last, last.at.timeIntervalSince(first.at) >= 4 * 3600 else { return false }
        return night.allSatisfy { $0.mgDl >= 70 && $0.mgDl <= top }
    }

    private static func goodDay(_ readings: [Reading], now: Date, midnight: Date, top: Int) -> Int? {
        let today = readings.filter { $0.at >= midnight }
        guard let first = today.first, let last = today.last, last.at.timeIntervalSince(first.at) >= 6 * 3600,
              let summary = InsightEngine.summary(today, now: now, high: top) else { return nil }
        let percent = Int(floor(summary.inYourRange + 0.5))
        return percent >= 80 ? percent : nil
    }
}

/// Today's numbers from local midnight through now. A stat with no data is absent.
public func todayStats(_ events: [LogEntry], readings: [Reading], now: Date,
                       zone: TimeZone = .current) -> [HomeStat: Double] {
    let midnight = localCalendar(zone).startOfDay(for: now)
    let today = events.filter { $0.at >= midnight && $0.at <= now }
    let meals = today.filter { $0.kind == .carb }
    func sum(_ values: [Double?]) -> Double? {
        let present = values.compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(0, +)
    }
    let totals: [HomeStat: Double?] = [
        .kcal: sum(meals.map(\.kcal)), .carbs: sum(meals.map(\.value)),
        .protein: sum(meals.map(\.protein)), .fat: sum(meals.map(\.fat)),
        .rapid: sum(today.filter { $0.kind == .insulin }.map(\.value)),
        .long: sum(today.filter { $0.kind == .basal }.map(\.value)),
    ]
    var stats = totals.compactMapValues { $0 }
    let todayReadings = readings.filter { $0.at >= midnight && $0.at <= now }
    if todayReadings.count >= 2, let summary = InsightEngine.summary(todayReadings, now: now, high: TargetRange.high) {
        stats[.tir] = floor(summary.inYourRange + 0.5)
        stats[.average] = Double(summary.meanMgDl)
        stats[.lows] = Double(InsightEngine.lowEpisodes(todayReadings).count)
    }
    return stats
}
