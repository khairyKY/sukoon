import Foundation

/// Beta dose suggestions: carb counting with a ratio per meal. The same rules as Android's Dose.kt, with the same tests.
/// Every number is optional; a part without its number is simply left out.
public struct DoseSettings: Codable, Equatable, Sendable {
    public var enabled = false
    /// Grams of carbs one unit covers, by meal (MealSlot raw value).
    public var carbRatio: [String: Double] = [:]
    /// How far one unit lowers glucose, mg/dL.
    public var correctionFactor: Double?
    public var target = 110
    public var maxDose = 10.0
    /// The pen's smallest step.
    public var step = 1.0
    /// How long after a value under 70 no dose is suggested.
    public var afterLowMinutes = 120

    public init() {}
    public subscript(slot: MealSlot) -> Double? { get { carbRatio[slot.rawValue] } set { carbRatio[slot.rawValue] = newValue } }

    /// What Android's own boxes allow. A saved number outside it is never dosed on.
    public func sanitized() -> DoseSettings {
        func good(_ x: Double?, _ range: ClosedRange<Double>) -> Double? { x.flatMap { $0.isFinite && range.contains($0) ? $0 : nil } }
        var s = self
        s.carbRatio = carbRatio.compactMapValues { good($0, 0.1...999) }
        s.correctionFactor = good(correctionFactor, 0.1...999)
        s.target = min(max(target, 80), 180)
        s.maxDose = good(maxDose, 1...50) ?? 10
        s.step = [0.5, 1].contains(step) ? step : 1
        s.afterLowMinutes = min(max(afterLowMinutes, Dose.afterLowRange.lowerBound), Dose.afterLowRange.upperBound)
        return s
    }
}

/// Why a mode changed a suggestion, and by how much.
public struct DoseChange: Equatable, Sendable {
    public enum Reason: Equatable, Sendable { case afterWorkout, inWorkout, suhoor }
    public let reason: Reason
    public var mealFactor = 1.0, correctionFactor = 1.0
    public init(_ reason: Reason, mealFactor: Double = 1, correctionFactor: Double = 1) {
        self.reason = reason; self.mealFactor = mealFactor; self.correctionFactor = correctionFactor
    }
    public var mealCutPercent: Int { roundToInt((1 - mealFactor) * 100) }
}

public enum DoseAdvice: Equatable, Sendable {
    /// Under 70, or under 100 and dropping.
    case treatLowFirst(glucose: Int)
    /// Back over 70 within the set time of a low: the carbs since are treating it.
    case afterLow(at: Date, until: Date)
    case suggestion(Suggestion)

    public struct Suggestion: Equatable, Sendable {
        public let units: Double
        public let mealUnits, carbs, ratio: Double?
        /// After insulin still working; negative below target.
        public let correctionUnits: Double?
        public let glucose: Int?
        /// Insulin still working that the correction made room for.
        public let onBoardUsed: Double
        public let capped: Bool
        public let slot: MealSlot
        public let target: Int
        public let factor: Double?
        public let change: DoseChange?
    }
    public var suggestion: Suggestion? { if case .suggestion(let s) = self { s } else { nil } }
}

public enum Dose {
    /// A sensor reading older than this is too old to dose on.
    public static let fresh: TimeInterval = 10 * 60
    public static let afterLowRange = 30...240

    /// The newest value under 70 in the longest window you can set.
    public static func lowAt(_ values: [(at: Date, mgDl: Int)], now: Date) -> Date? {
        values.filter { $0.mgDl < 70 && $0.at <= now && Int(now.timeIntervalSince($0.at) / 60) <= afterLowRange.upperBound }.map(\.at).max()
    }

    /// Nothing may be suggested while this says something: a low now, or one just treated.
    public static func holdOff(_ settings: DoseSettings, glucose: Int?, trend: TrendDirection?, lowAt: Date?, now: Date) -> DoseAdvice? {
        let falling = trend == .falling || trend == .fallingFast
        if let glucose, glucose < 70 || glucose < 100 && falling { return .treatLowFirst(glucose: glucose) }
        if let lowAt {
            let calm = lowAt.addingTimeInterval(Double(settings.afterLowMinutes * 60))
            if calm > now { return .afterLow(at: lowAt, until: calm) }
        }
        return nil
    }

    /// The suggestion for `carbs` (nil: a correction only) at `glucose`. Insulin still working offsets the correction only.
    /// Rounded down to the pen's step, capped at the maximum. Nil with nothing to say.
    public static func advise(_ settings: DoseSettings, slot: MealSlot, carbs: Double?, glucose: Int?, trend: TrendDirection?, onBoard: Double,
                              lowAt: Date? = nil, now: Date = Date(), change: DoseChange? = nil) -> DoseAdvice? {
        let ratio = settings[slot].flatMap { $0 > 0 ? $0 : nil }
        var meal: Double?
        if let carbs, carbs > 0, let ratio { meal = carbs / ratio * (change?.mealFactor ?? 1) }
        if let wait = holdOff(settings, glucose: glucose, trend: trend, lowAt: lowAt, now: now) { return wait }
        let factor = settings.correctionFactor.flatMap { $0 > 0 ? $0 : nil }
        var raw: Double?
        if let glucose, let factor { raw = Double(glucose - settings.target) / factor }
        let correction = raw.map { $0 > 0 ? max(0, $0 * (change?.correctionFactor ?? 1) - onBoard) : $0 }
        if meal == nil, correction == nil { return nil }
        let total = max(0, (meal ?? 0) + (correction ?? 0))
        let rounded = floor(total / settings.step + 1e-9) * settings.step
        guard rounded.isFinite else { return nil }
        return .suggestion(.init(units: min(rounded, settings.maxDose), mealUnits: meal, carbs: carbs, ratio: ratio, correctionUnits: correction, glucose: glucose,
                                 onBoardUsed: raw.map { $0 > 0 ? min($0, onBoard) : 0 } ?? 0, capped: rounded > settings.maxDose, slot: slot,
                                 target: settings.target, factor: factor, change: change))
    }

    /// Now's correction: above your range on a fresh reading, nothing eaten and no rapid insulin in the last 2 hours, at least one pen step.
    public static func correction(_ settings: DoseSettings, glucose: Int?, trend: TrendDirection?, readingAt: Date?, now: Date, top: Int, onBoard: Double,
                                  lastCarbsAt: Date?, slot: MealSlot, lowAt: Date? = nil, change: DoseChange? = nil, lastInsulinAt: Date? = nil,
                                  fresh: TimeInterval = Dose.fresh) -> DoseAdvice.Suggestion? {
        guard settings.enabled, settings.correctionFactor != nil, let glucose, let readingAt else { return nil }
        guard now.timeIntervalSince(readingAt) <= fresh, glucose > top else { return nil }
        if let lastCarbsAt, now.timeIntervalSince(lastCarbsAt) < 2 * 3600 { return nil }
        if let lastInsulinAt, now.timeIntervalSince(lastInsulinAt) < 2 * 3600 { return nil }
        let s = advise(settings, slot: slot, carbs: nil, glucose: glucose, trend: trend, onBoard: onBoard, lowAt: lowAt, now: now, change: change)?.suggestion
        return s.flatMap { $0.units >= settings.step ? $0 : nil }
    }

    /// Now's "meal without insulin": 10 g or more in the last hour, no insulin since an hour before it, under 0.5 u still working.
    public static func mealDose(_ settings: DoseSettings, carbs: Double, mealAt: Date, insulinSince: Bool, glucose: Int?, trend: TrendDirection?, readingAt: Date?,
                                now: Date, onBoard: Double, slot: MealSlot, lowAt: Date? = nil, change: DoseChange? = nil,
                                fresh: TimeInterval = Dose.fresh) -> DoseAdvice.Suggestion? {
        guard settings.enabled, carbs >= 10, !insulinSince, onBoard < 0.5, let glucose, let readingAt else { return nil }
        guard (0...3600).contains(now.timeIntervalSince(mealAt)), now.timeIntervalSince(readingAt) <= fresh else { return nil }
        let s = advise(settings, slot: slot, carbs: carbs, glucose: glucose, trend: trend, onBoard: onBoard, lowAt: lowAt, now: now, change: change)?.suggestion
        return s.flatMap { $0.mealUnits != nil && $0.units >= settings.step ? $0 : nil }
    }
}

// MARK: only on the iPhone

/// The iPhone's logbook is its own, so a dose logged only on the Android phone is missing from it. No number may be shown
/// until you have just said that every rapid dose still working is here. Kept in memory only: a restart asks again.
public struct InsulinConfirmed: Equatable, Sendable {
    public static let lasts: TimeInterval = 10 * 60
    public let at: Date
    /// The rapid doses you were shown when you said so.
    let seen: [LogEntry]

    public init(at: Date, entries: [LogEntry], action: InsulinAction) {
        self.at = at
        seen = Self.working(entries, now: at, action: action)
    }

    /// Every rapid dose logged within the full action time.
    public static func working(_ entries: [LogEntry], now: Date, action: InsulinAction) -> [LogEntry] {
        let from = now.addingTimeInterval(-Double(action.sanitized().durationMinutes * 60))
        return entries.filter { $0.kind == .insulin && ($0.value ?? 0) > 0 && $0.at > from }.sorted { $0.at < $1.at }
    }

    /// Adding a dose keeps it. Time passing, or a dose you were shown being changed or removed, ends it.
    public func holds(_ entries: [LogEntry], now: Date) -> Bool {
        (0...Self.lasts).contains(now.timeIntervalSince(at)) && seen.allSatisfy { dose in entries.contains { $0.id == dose.id && $0.at == dose.at && $0.value == dose.value } }
    }
}

/// Why there is no number, checked before Android's own rules ever run.
public enum DoseBlock: Equatable, Sendable {
    /// Made-up readings, or someone else's.
    case notYours
    case noReading
    /// This meal already has rapid insulin, or some was taken in the hour before it.
    case alreadyDosed(units: Double, at: Date)
    /// Over an hour since eating: a full meal dose now risks a low.
    case mealTooOld
    /// Say first that all the rapid insulin is in this logbook, and no low is missing from `gaps`.
    case confirm(doses: [LogEntry], gaps: [DateInterval])
    /// A dose dated ahead of this phone's clock: what's still working can't be worked out.
    case clock
}

public enum DoseGate {
    /// A hole this long in the readings could hide a low.
    public static let gap: TimeInterval = 30 * 60

    /// `meal`: what the dose is for, in the logbook or about to be; nil for a correction.
    public static func check(own: Bool, madeUp: Bool, current: FingerPricks.Current?, readings: [Reading], entries: [LogEntry], action: InsulinAction,
                             settings: DoseSettings, confirmed: InsulinConfirmed?, meal: LogEntry? = nil, now: Date) -> DoseBlock? {
        guard own, !madeUp else { return .notYours }
        guard current != nil else { return .noReading }
        guard !entries.contains(where: { $0.kind == .insulin && $0.at > now.addingTimeInterval(60) }) else { return .clock }
        if let meal {
            guard now.timeIntervalSince(meal.at) <= 3600 else { return .mealTooOld }
            // A meal from another app is timed when it was logged, which can be hours after you ate and dosed.
            let since = meal.at.addingTimeInterval(meal.source != nil && !meal.timeSet ? -3 * 3600 : -3600)
            // Insulin for another meal that's still in the logbook is that meal's. A dose whose meal was deleted may be this one's.
            let others = Set(entries.filter { $0.kind == .carb && $0.id != meal.id }.map(\.id))
            let taken = entries.filter { $0.kind == .insulin && ($0.value ?? 0) > 0 && ($0.mealId == meal.id || $0.at >= since && !($0.mealId.map(others.contains) ?? false)) }
            if let last = taken.last { return .alreadyDosed(units: taken.reduce(0) { $0 + ($1.value ?? 0) }, at: last.at) }
        }
        guard let confirmed, confirmed.holds(entries, now: now) else {
            return .confirm(doses: InsulinConfirmed.working(entries, now: now, action: action), gaps: gaps(readings, entries: entries, minutes: settings.afterLowMinutes, now: now))
        }
        return nil
    }

    /// The holes in the readings, pricks included, over the time a low still counts.
    public static func gaps(_ readings: [Reading], entries: [LogEntry], minutes: Int, now: Date) -> [DateInterval] {
        let from = now.addingTimeInterval(-Double(minutes * 60))
        let times = (readings.map(\.at) + entries.filter { $0.kind == .fingerstick }.map(\.at)).filter { $0 <= now }.sorted()
        // The last one before the window starts it, so a hole that began earlier is seen whole.
        let marks = [max(from, times.last { $0 <= from } ?? from)] + times.filter { $0 > from } + [now]
        return zip(marks, marks.dropFirst()).compactMap { $1.timeIntervalSince($0) > gap ? DateInterval(start: $0, end: $1) : nil }
    }
}

/// What the dose line says: Android's own advice, or why there is none.
public enum DoseAnswer: Equatable, Sendable {
    case advice(DoseAdvice), blocked(DoseBlock)
    public var suggestion: DoseAdvice.Suggestion? { if case .advice(let a) = self { a.suggestion } else { nil } }
}

extension DoseGate {
    /// The one way to a number on the iPhone. A low is said first, before anything asks or blocks. Nil: nothing to say (off, or no ratio or factor of yours).
    public static func answer(_ settings: DoseSettings, carbs: Double?, meal: LogEntry?, own: Bool, madeUp: Bool, readings: [Reading], entries: [LogEntry],
                              action: InsulinAction, confirmed: InsulinConfirmed?, change: DoseChange? = nil, timeZone: TimeZone = .current, now: Date) -> DoseAnswer? {
        let settings = settings.sanitized(), slot = InsightEngine.slotFor(hour: localCalendar(timeZone).component(.hour, from: meal?.at ?? now))
        guard settings.enabled, settings.correctionFactor != nil || (carbs ?? 0) > 0 && settings[slot] != nil else { return nil }
        if let hold = hold(settings, own: own, madeUp: madeUp, readings: readings, entries: entries, action: action, confirmed: confirmed, meal: meal, now: now) { return hold }
        let current = current(readings, entries, now: now)
        return Dose.advise(settings, slot: slot, carbs: carbs, glucose: current?.mgDl, trend: current?.trend, onBoard: InsulinOnBoard.total(entries, now: now, action: action), lowAt: lowAt(readings, entries, now: now), now: now, change: change).map(DoseAnswer.advice)
    }

    /// Why no number of any kind may show now, a top-up for a bigger meal included. Nil: one may.
    public static func hold(_ settings: DoseSettings, own: Bool, madeUp: Bool, readings: [Reading], entries: [LogEntry], action: InsulinAction, confirmed: InsulinConfirmed?,
                            meal: LogEntry? = nil, now: Date) -> DoseAnswer? {
        guard own, !madeUp else { return .blocked(.notYours) }
        let current = current(readings, entries, now: now)
        let low = lowAt(readings, entries, now: now)
        // Any fresh number under 70 counts, also a finger-prick while the sensor says more.
        let lowest = ([current?.mgDl] + [FingerPricks.of(entries).last { (0...FingerPricks.fresh).contains(now.timeIntervalSince($0.at)) }?.mgDl]).compactMap { $0 }.min()
        if let lowest, lowest < 70 { return .advice(.treatLowFirst(glucose: lowest)) }
        if let wait = Dose.holdOff(settings, glucose: current?.mgDl, trend: current?.trend, lowAt: low, now: now) { return .advice(wait) }
        if let block = check(own: own, madeUp: madeUp, current: current, readings: readings, entries: entries, action: action, settings: settings, confirmed: confirmed, meal: meal, now: now) { return .blocked(block) }
        return nil
    }

    /// A fresh reading, else a fresh finger-prick. This iPhone's own sensor sends no arrow, so it's worked out: without it, "dropping under 100" would be missed.
    public static func current(_ readings: [Reading], _ entries: [LogEntry], now: Date) -> FingerPricks.Current? {
        guard let c = FingerPricks.current(readings.last { !$0.isPrick }, pricks: FingerPricks.of(entries), now: now), !c.prick, c.trend == nil else {
            return FingerPricks.current(readings.last { !$0.isPrick }, pricks: FingerPricks.of(entries), now: now)
        }
        let trend = Feed(source: .sensor, readings: readings.filter { !$0.isPrick }).trend(now: now).flatMap(TrendDirection.init(code:))
        return .init(mgDl: c.mgDl, trend: trend, at: c.at, prick: false)
    }

    public static func lowAt(_ readings: [Reading], _ entries: [LogEntry], now: Date) -> Date? {
        // Carbs you logged for a low say there was one, also when nothing measured it.
        Dose.lowAt(readings.map { ($0.at, $0.mgDl) } + FingerPricks.of(entries).map { ($0.at, $0.mgDl) } + entries.filter { $0.kind == .carb && $0.treatment }.map { ($0.at, 69) }, now: now)
    }
}

// MARK: starting points

public enum StartSource: Equatable, Sendable { case logbook, weight, common }

public struct StartingRatios: Equatable, Sendable {
    public let ratio, factor: Double
    public let source: StartSource
    public let dailyUnits: Double?
}

/// Averages over the days with both rapid and long-acting logged: the 500 and 1800 rules.
public struct DoseFormulas: Equatable, Sendable {
    public let completeDays: Int
    public let totalDailyDose, gramsPerUnit500, mgDlPerUnit1800: Double
    public init(completeDays: Int, totalDailyDose: Double, gramsPerUnit500: Double, mgDlPerUnit1800: Double) {
        self.completeDays = completeDays; self.totalDailyDose = totalDailyDose; self.gramsPerUnit500 = gramsPerUnit500; self.mgDlPerUnit1800 = mgDlPerUnit1800
    }

    public init?(_ events: [LogEntry], timeZone: TimeZone = .current) {
        let calendar = localCalendar(timeZone)
        let totals = Dictionary(grouping: events) { calendar.startOfDay(for: $0.at) }.values.compactMap { day -> Double? in
            func sum(_ kind: LogEntry.Kind) -> Double { day.filter { $0.kind == kind }.reduce(0) { $0 + ($1.value ?? 0) } }
            let basal = sum(.basal), rapid = sum(.insulin)
            return basal > 0 && rapid > 0 ? basal + rapid : nil
        }
        guard totals.count >= 3 else { return nil }
        let daily = totals.reduce(0, +) / Double(totals.count)
        func round1(_ x: Double) -> Double { Double(roundToInt(x * 10)) / 10 }
        self.init(completeDays: totals.count, totalDailyDose: round1(daily), gramsPerUnit500: round1(500 / daily), mgDlPerUnit1800: round1(1800 / daily))
    }
}

/// "Suggest starting ratios": from your logged daily total, else your weight and age, else (adults only) the common start.
public enum StartingPoints {
    public static func unitsPerKg(_ age: Int?) -> Double { age.map { $0 >= 18 ? 0.5 : $0 >= 12 ? 1 : 0.7 } ?? 0.5 }

    public static func suggest(_ logbook: DoseFormulas?, _ profile: Profile) -> StartingRatios? {
        if let f = logbook { return StartingRatios(ratio: half(f.gramsPerUnit500), factor: fives(f.mgDlPerUnit1800), source: .logbook, dailyUnits: f.totalDailyDose) }
        if let kg = profile.weightKg, (10...250).contains(kg) {
            let daily = kg * unitsPerKg(profile.ageYears)
            return StartingRatios(ratio: half(500 / daily), factor: fives(1800 / daily), source: .weight, dailyUnits: daily)
        }
        if let age = profile.ageYears, age < 18 { return nil }
        return StartingRatios(ratio: 15, factor: 50, source: .common, dailyUnits: nil)
    }
}

func half(_ x: Double) -> Double { floor(x * 2 + 0.5) / 2 }
func fives(_ x: Double) -> Double { floor(x / 5 + 0.5) * 5 }

// MARK: a meal changed after its insulin

/// How far a dose now is from what was eaten, and what's still coming. Estimates to check, never an instruction.
public struct MealGap: Equatable, Sendable {
    public let planned, eaten, dose: Double
    public let doseAt: Date
    /// Units more (+) or fewer (−) than the eaten carbs need, and the part still to act.
    public let gapUnits, stillActing: Double
    /// Where glucose may end up, mg/dL; nil without a factor or a reading.
    public let ahead: Int?
    public let by: Date
    public let coverCarbs: Int?
    public let topUpUnits: Double?
    public var ateLess: Bool { gapUnits > 0 }
}

public enum MealChange {
    private static let tooLate: TimeInterval = 5 * 3600, topUpWithin: TimeInterval = 2 * 3600

    /// Nil when it makes no difference (under a pen step, or too long ago) or this meal has no ratio. The same as Android's MealChange.kt.
    public static func assess(planned: Double, eaten: Double, dose: Double, doseAt: Date, mealAt: Date, now: Date, ratio: Double?, factor: Double?, glucose: Int?,
                              action: InsulinAction, step: Double = 1, lowSince2h: Bool = false) -> MealGap? {
        guard dose > 0, now.timeIntervalSince(doseAt) <= tooLate, let ratio, ratio > 0 else { return nil }
        // The dose's meal part: what covered the planned carbs; anything above that was a correction.
        let gap = min(dose, planned / ratio) - eaten / ratio
        guard abs(gap) >= step else { return nil }
        let action = action.sanitized()
        let left = InsulinOnBoard.remaining(minutes: now.timeIntervalSince(doseAt) / 60, action)
        let by = doseAt.addingTimeInterval(Double(action.durationMinutes * 60))
        func ahead(_ units: Double) -> Int? { factor.flatMap { f in glucose.map { roundToInt(Double($0) - units * f) } } }
        if gap > 0 {
            let acting = gap * left
            guard acting >= step / 2 else { return nil }
            return MealGap(planned: planned, eaten: eaten, dose: dose, doseAt: doseAt, gapUnits: gap, stillActing: acting, ahead: ahead(acting), by: by,
                           coverCarbs: min(max(roundToInt(ceil(acting * ratio / 5) * 5), 10), 60), topUpUnits: nil)
        }
        let soon = now.timeIntervalSince(mealAt) <= topUpWithin && !lowSince2h
        let units = floor(-gap / step) * step
        return MealGap(planned: planned, eaten: eaten, dose: dose, doseAt: doseAt, gapUnits: gap, stillActing: gap * left, ahead: ahead(gap * left), by: by,
                       coverCarbs: nil, topUpUnits: soon && units >= step ? units : nil)
    }

    /// The rapid insulin for a meal: linked to it, or not linked to any and within 30 minutes of it.
    public static func doses(for meal: LogEntry, _ entries: [LogEntry]) -> [LogEntry] {
        entries.filter { $0.kind == .insulin && ($0.value ?? 0) > 0 && ($0.mealId == meal.id || $0.mealId == nil && abs($0.at.timeIntervalSince(meal.at)) <= 30 * 60) }
    }
}
