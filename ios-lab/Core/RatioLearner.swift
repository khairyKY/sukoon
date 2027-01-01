import Foundation

/// Learns the carb ratio each meal really needed from clean logged meals: the same rules as Android's RatioLearner.kt, with the same tests.
/// `from`: only on the iPhone. Nothing eaten or taken before it is learned from, because the logbook may not be whole before then.
public enum RatioLearner {
    public static let minMeals = 5, minPoints = 8, minPerSlot = 3
    public static let minCarbs = 10.0, richGrams = 35.0

    /// Why a meal was left out, or clean. In the order they're checked.
    public enum Verdict: String, CaseIterable, Sendable {
        case clean, tooSmall = "too_small", noInsulin = "no_insulin", noReadings = "no_readings", outOfRange = "out_of_range", ateAgain = "ate_again"
        case moreInsulin = "more_insulin", stillWorking = "still_working", active, rich, odd
    }

    public struct Meal: Equatable, Sendable {
        public let at: Date
        public let slot: MealSlot
        public let carbs, insulin: Double
        public let start, change4h: Int?
        public let verdict: Verdict
        public let ratio: Double?
    }

    /// What one meal time's clean meals point to: the median ratio and the middle half of them.
    public struct Learned: Equatable, Sendable {
        public let slot: MealSlot
        public let ratio, low, high: Double
        public let meals: [Meal]
        public let factor: Double
        public init(slot: MealSlot, ratio: Double, low: Double, high: Double, meals: [Meal], factor: Double) {
            self.slot = slot; self.ratio = ratio; self.low = low; self.high = high; self.meals = meals; self.factor = factor
        }
    }

    public struct Fit: Equatable, Sendable {
        public let factor: Double
        public let ratios: [MealSlot: Double]
        public let meals, corrections: Int
        public init(factor: Double, ratios: [MealSlot: Double], meals: Int, corrections: Int) {
            self.factor = factor; self.ratios = ratios; self.meals = meals; self.corrections = corrections
        }
    }

    public struct Report: Equatable, Sendable {
        /// Newest first.
        public let meals: [Meal]
        public let factor: Double?
        public let factorEstimated: Bool
        public let learned: [Learned]
        public let fit: Fit?
        public init(meals: [Meal] = [], factor: Double? = nil, factorEstimated: Bool = false, learned: [Learned] = [], fit: Fit? = nil) {
            self.meals = meals; self.factor = factor; self.factorEstimated = factorEstimated; self.learned = learned; self.fit = fit
        }
    }

    private static let hour: TimeInterval = 3600

    private static func insulin(for meal: LogEntry, _ events: [LogEntry]) -> Double {
        let window = meal.at.addingTimeInterval(-hour)...meal.at.addingTimeInterval(1800)
        return events.filter { $0.kind == .insulin && ($0.mealId == meal.id || $0.mealId == nil && window.contains($0.at)) }.reduce(0) { $0 + ($1.value ?? 0) }
    }
    private static func ate(_ events: [LogEntry], around t: Date) -> Int {
        events.filter { $0.kind == .carb && ($0.value ?? 0) > 0 && $0.at >= t.addingTimeInterval(-hour) && $0.at <= t.addingTimeInterval(4 * hour) }.count
    }
    private static func activeAround(_ events: [LogEntry], _ t: Date) -> Bool {
        events.contains { $0.kind == .activity && $0.at >= t.addingTimeInterval(-2 * hour) && $0.at <= t.addingTimeInterval(4 * hour) }
    }
    private static func working(_ events: [LogEntry], at t: Date, _ action: InsulinAction) -> Bool {
        InsulinOnBoard.total(events.filter { $0.at < t.addingTimeInterval(-hour) }, now: t, action: action) >= 0.5
    }
    private static func later(_ e: LogEntry, _ t: Date) -> Bool { e.kind == .insulin && e.at > t.addingTimeInterval(1800) && e.at <= t.addingTimeInterval(4 * hour) }

    /// Least squares over every usable meal and correction: the change at 4 h ≈ a(meal time) × carbs − b × insulin.
    /// b is the correction factor, b ÷ a that meal's ratio. Nil until there's enough, with different amounts in it, and the answer is plausible.
    public static func fit(_ readings: [Reading], _ events: [LogEntry], timeZone: TimeZone = .current, action: InsulinAction, from: Date = .distantPast) -> Fit? {
        let r = readings.sorted { $0.at < $1.at }, sorted = events.sorted { $0.at < $1.at }
        func near(_ at: Date, _ minutes: Double) -> Reading? { History.nearest(r, to: at, within: minutes * 60) }
        struct Point { let slot: MealSlot?; let carbs, insulin, change: Double }

        let results = Dictionary(InsightEngine.mealResults(r, events: sorted, timeZone: timeZone).map { ($0.atMillis, $0) }, uniquingKeysWith: { $1 })
        let meals = sorted.compactMap { meal -> Point? in
            guard meal.kind == .carb, !meal.summary, !meal.treatment, (meal.value ?? 0) >= minCarbs, meal.at >= from,
                  let res = results[epochMillis(meal.at)], let change = res.change4h, (70...300).contains(res.start), ate(sorted, around: meal.at) == 1,
                  (meal.fat ?? 0) < richGrams, (meal.protein ?? 0) < richGrams, !activeAround(sorted, meal.at), !working(sorted, at: meal.at, action),
                  !sorted.contains(where: { later($0, meal.at) && $0.mealId != meal.id }) else { return nil }
            return Point(slot: res.slot, carbs: res.carbs, insulin: insulin(for: meal, sorted), change: Double(change))
        }
        let corrections = sorted.compactMap { dose -> Point? in
            let t = dose.at
            guard dose.kind == .insulin, let units = dose.value, units > 0, t >= from, ate(sorted, around: t) == 0,
                  !sorted.contains(where: { $0.kind == .insulin && $0.id != dose.id && $0.at >= t.addingTimeInterval(-hour) && $0.at <= t.addingTimeInterval(4 * hour) }),
                  !activeAround(sorted, t), !working(sorted, at: t, action),
                  let start = near(t, 15), let after = near(t.addingTimeInterval(4 * hour), 20), (70...400).contains(start.mgDl) else { return nil }
            return Point(slot: nil, carbs: 0, insulin: units, change: Double(after.mgDl - start.mgDl))
        }
        let slots = MealSlot.allCases.filter { slot in meals.filter { $0.slot == slot }.count >= minPerSlot }
        let points = meals.filter { slots.contains($0.slot!) } + corrections
        guard points.count >= minPoints, points.contains(where: { $0.insulin > 0 }), !slots.isEmpty else { return nil }
        // One column per meal time (its carbs, else 0) and one for −insulin; solve the normal equations.
        let k = slots.count + 1
        var ata = [[Double]](repeating: [Double](repeating: 0, count: k), count: k), aty = [Double](repeating: 0, count: k)
        for p in points {
            let x = slots.map { p.slot == $0 ? p.carbs : 0 } + [-p.insulin]
            for i in 0..<k {
                aty[i] += x[i] * p.change
                for j in 0..<k { ata[i][j] += x[i] * x[j] }
            }
        }
        guard let beta = solve(ata, aty), let b = beta.last, (10...300).contains(b) else { return nil }
        let ratios = zip(slots, beta).compactMap { slot, a -> (MealSlot, Double)? in
            guard a > 0 else { return nil }
            let ratio = half(b / a)
            return (3...60).contains(ratio) ? (slot, ratio) : nil
        }
        return Fit(factor: fives(b), ratios: Dictionary(uniqueKeysWithValues: ratios), meals: points.filter { $0.slot != nil }.count, corrections: points.filter { $0.slot == nil }.count)
    }

    /// Gaussian elimination with partial pivoting; nil when the data can't tell the numbers apart.
    private static func solve(_ a: [[Double]], _ y: [Double]) -> [Double]? {
        let n = y.count
        var m = (0..<n).map { a[$0] + [y[$0]] }
        for c in 0..<n {
            let p = (c..<n).max { abs(m[$0][c]) < abs(m[$1][c]) }!
            guard abs(m[p][c]) >= 1e-9 else { return nil }
            m.swapAt(c, p)
            for row in 0..<n where row != c {
                let f = m[row][c] / m[c][c]
                for j in c...n { m[row][j] -= f * m[c][j] }
            }
        }
        return (0..<n).map { m[$0][n] / m[$0][$0] }
    }

    /// Every meal with its verdict, newest first.
    public static func review(_ readings: [Reading], _ events: [LogEntry], factor: Double?, timeZone: TimeZone = .current, action: InsulinAction, from: Date = .distantPast) -> [Meal] {
        let sorted = events.sorted { $0.at < $1.at }, calendar = localCalendar(timeZone)
        let results = Dictionary(InsightEngine.mealResults(readings.sorted { $0.at < $1.at }, events: sorted, timeZone: timeZone).map { ($0.atMillis, $0) }, uniquingKeysWith: { $1 })
        return sorted.filter { $0.kind == .carb && !$0.summary && !$0.treatment && ($0.value ?? 0) > 0 && $0.at >= from }.map { meal in
            let t = meal.at, r = results[epochMillis(t)], carbs = meal.value ?? 0, units = insulin(for: meal, sorted)
            var verdict: Verdict
            if carbs < minCarbs { verdict = .tooSmall }
            else if units <= 0 { verdict = .noInsulin }
            else if r?.change4h == nil { verdict = .noReadings }
            else if !(70...250).contains(r!.start) { verdict = .outOfRange }
            else if ate(sorted, around: t) > 1 { verdict = .ateAgain }
            else if sorted.contains(where: { later($0, t) && $0.mealId != meal.id }) { verdict = .moreInsulin }
            else if working(sorted, at: t, action) { verdict = .stillWorking }
            else if activeAround(sorted, t) { verdict = .active }
            else if (meal.fat ?? 0) >= richGrams || (meal.protein ?? 0) >= richGrams { verdict = .rich }
            else { verdict = .clean }
            var ratio: Double?
            if verdict == .clean, let change = r?.change4h, let factor, factor > 0 {
                let needed = units + Double(change) / factor
                if needed >= 0.3, (3...60).contains(carbs / needed) { ratio = carbs / needed } else { verdict = .odd }
            }
            return Meal(at: t, slot: InsightEngine.slotFor(hour: calendar.component(.hour, from: t)), carbs: carbs, insulin: units, start: r?.start, change4h: r?.change4h, verdict: verdict, ratio: ratio)
        }.reversed()
    }

    /// `factor` is yours, else the 1800 rule's estimate from the logbook (nil: neither yet).
    public static func report(_ readings: [Reading], _ events: [LogEntry], factor: Double?, timeZone: TimeZone = .current, action: InsulinAction, from: Date = .distantPast) -> Report {
        let used = factor ?? DoseFormulas(events.filter { $0.at >= from }, timeZone: timeZone)?.mgDlPerUnit1800
        let meals = review(readings, events, factor: used, timeZone: timeZone, action: action, from: from)
        return Report(meals: meals, factor: used, factorEstimated: factor == nil && used != nil, learned: used.map { lessons(meals, $0) } ?? [],
                      fit: fit(readings, events, timeZone: timeZone, action: action, from: from))
    }

    private static func lessons(_ meals: [Meal], _ factor: Double) -> [Learned] {
        MealSlot.allCases.compactMap { slot in
            let clean = meals.filter { $0.slot == slot && $0.ratio != nil }
            guard clean.count >= minMeals else { return nil }
            let v = clean.compactMap(\.ratio).sorted()
            func at(_ q: Double) -> Double { half(v[roundToInt(Double(v.count - 1) * q)]) }
            return Learned(slot: slot, ratio: at(0.5), low: at(0.25), high: at(0.75), meals: clean, factor: factor)
        }
    }

    /// A learned number that differs from yours by 10% or more. `slot` nil = how far one unit lowers you.
    public struct Nudge: Equatable, Sendable {
        public let slot: MealSlot?
        public let value: Double
        public init(slot: MealSlot?, value: Double) { self.slot = slot; self.value = value }
        /// What "Not now" remembers.
        public var key: String { "\(slot?.rawValue ?? "FACTOR"):\(value)" }
    }

    public static func nudge(_ report: Report, _ settings: DoseSettings) -> Nudge? {
        func differs(_ current: Double?, _ learned: Double) -> Bool { current.map { abs(learned - $0) >= $0 * 0.1 } ?? true }
        if let l = report.learned.first(where: { differs(settings[$0.slot], $0.ratio) }) { return Nudge(slot: l.slot, value: l.ratio) }
        guard let fit = report.fit else { return nil }
        if let slot = MealSlot.allCases.first(where: { s in fit.ratios[s].map { differs(settings[s], $0) } ?? false }) { return Nudge(slot: slot, value: fit.ratios[slot]!) }
        return differs(settings.correctionFactor, fit.factor) ? Nudge(slot: nil, value: fit.factor) : nil
    }

    /// Toward `learned` by at most 20% at a time.
    public static func step(_ current: Double?, _ learned: Double) -> Double { current.map { half(min(max(learned, $0 * 0.8), $0 * 1.2)) } ?? learned }

    /// One row per meal, oldest first.
    public static func csv(_ report: Report, timeZone: TimeZone = .current) -> String {
        let time = ISO8601DateFormatter()
        time.timeZone = timeZone
        func n(_ x: Double?) -> String { x.map { $0 == $0.rounded() ? "\(Int($0))" : String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }
        let header = "timestamp,meal,carbs_g,insulin_units,start_mgdl,change_4h_mgdl,counts,reason,ratio_g_per_unit,correction_factor_used"
        let rows = report.meals.reversed().map { m in
            [time.string(from: m.at), m.slot.rawValue.lowercased(), n(m.carbs), n(m.insulin), m.start.map(String.init) ?? "", m.change4h.map(String.init) ?? "",
             m.verdict == .clean ? "yes" : "no", m.verdict.rawValue, n(m.ratio), n(report.factor)].joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }
}
