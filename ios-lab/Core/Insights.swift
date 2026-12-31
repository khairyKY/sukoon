import Foundation

/// How much attention a finding calls for.
public enum Level: String, CaseIterable, Sendable {
    case good = "GOOD", info = "INFO", attention = "ATTENTION", urgent = "URGENT"

    fileprivate var rank: Int {
        switch self {
        case .good: return 0
        case .info: return 1
        case .attention: return 2
        case .urgent: return 3
        }
    }
}

/// The time of day a meal was logged.
public enum MealSlot: String, CaseIterable, Sendable {
    case breakfast = "BREAKFAST", lunch = "LUNCH", dinner = "DINNER", late = "LATE"
}

/// One observation and the numbers the app uses to show it.
public enum Insight: Equatable, Sendable {
    case notEnoughData(daysWithData: Int, coveragePercent: Int)
    case targets(Targets)
    case variability(cvPercent: Int)
    case recurringLows(RecurringLows)
    case recurringHighs(fromHour: Int, toHour: Int, percentOfDays: Int)
    case dawnRise(nightsWithRise: Int, nights: Int, medianRise: Int)
    case mealOutcomes(MealOutcomes)
    case preBolus(earlyMeals: Int, lateMeals: Int, earlyRise: Int, lateRise: Int)
    case stacking(lowsAfterStacking: Int, totalLows: Int)
    case weekOverWeek(inRange: Int, inRangeBefore: Int, mean: Int, meanBefore: Int, lows: Int, lowsBefore: Int)
    case carbResponse(slots: [SlotRise], peakMinutes: Int)
    case richMeals(rich: Int, lean: Int, richPeak: Int, leanPeak: Int, richAt4h: Int, leanAt4h: Int)
    case rebounds(rebounds: Int, lows: Int)
    case lowTreatments(lows: Int, medianGrams: Int, secondRounds: Int, rebounds: Int)
    case basalDrift(nights: Int, drifting: Int, medianDrift: Int)
    case basalHabits(logged: Int, days: Int, spreadMinutes: Int, meanAfterMissed: Int?, meanUsual: Int)
    case activityEffects(kinds: [KindEffect])
    case activityLows(followed: Int, workouts: Int, overnight: Int)
    case nights(inRange: Int, nights: Int, withLows: Int)
    case carbDays(higherTir: Int, lowerTir: Int, splitGrams: Int, days: Int)
    case meterAgreement(checks: Int, agreeing: Int, meanDiffPercent: Int)
    case rotation(site: String, count: Int, total: Int, longActing: Bool)
    case lowsStory(LowsStory)

    /// Progress against the consensus glucose targets.
    public struct Targets: Equatable, Sendable {
        public let days, coveragePercent, inRange, below70, below54, above180, above250, meanMgDl: Int
        public let gmiPercent: Double
        public let inYourRange, yourHigh: Int?

        public init(days: Int, coveragePercent: Int, inRange: Int, below70: Int, below54: Int,
                    above180: Int, above250: Int, meanMgDl: Int, gmiPercent: Double,
                    inYourRange: Int? = nil, yourHigh: Int? = nil) {
            self.days = days; self.coveragePercent = coveragePercent; self.inRange = inRange
            self.below70 = below70; self.below54 = below54; self.above180 = above180; self.above250 = above250
            self.meanMgDl = meanMgDl; self.gmiPercent = gmiPercent; self.inYourRange = inYourRange; self.yourHigh = yourHigh
        }

        public var metInRange: Bool { inRange >= 70 }
        public var metBelow70: Bool { below70 < 4 }
        public var metBelow54: Bool { below54 < 1 }
        public var metAbove180: Bool { above180 < 25 }
        public var metAbove250: Bool { above250 < 5 }
        public var level: Level {
            if !metBelow54 || !metBelow70 { return .urgent }
            return !metInRange || !metAbove180 || !metAbove250 ? .attention : .good
        }
    }

    /// Low episodes clustered in the same hours on several days.
    public struct RecurringLows: Equatable, Sendable {
        public let fromHour, toHour, days, episodes, totalEpisodes: Int

        public init(fromHour: Int, toHour: Int, days: Int, episodes: Int, totalEpisodes: Int) {
            self.fromHour = fromHour; self.toHour = toHour; self.days = days
            self.episodes = episodes; self.totalEpisodes = totalEpisodes
        }

        public var overnight: Bool { (0...3).contains(fromHour) }
    }

    /// How logged meals in one part of the day turned out.
    public struct MealOutcomes: Equatable, Sendable {
        public let slot: MealSlot
        public let meals, highAt2h, lowWithin4h, averageRise, averagePeak: Int

        public init(slot: MealSlot, meals: Int, highAt2h: Int, lowWithin4h: Int, averageRise: Int, averagePeak: Int = 0) {
            self.slot = slot; self.meals = meals; self.highAt2h = highAt2h
            self.lowWithin4h = lowWithin4h; self.averageRise = averageRise; self.averagePeak = averagePeak
        }

        public var level: Level {
            if lowWithin4h >= 2 { return .urgent }
            return highAt2h * 2 >= meals ? .attention : .good
        }
    }

    /// The observed rise per 10 g of carbs for one meal slot.
    public struct SlotRise: Equatable, Sendable {
        public let slot: MealSlot
        public let per10g, meals: Int

        public init(slot: MealSlot, per10g: Int, meals: Int) {
            self.slot = slot; self.per10g = per10g; self.meals = meals
        }
    }

    public var level: Level {
        switch self {
        case .targets(let targets): return targets.level
        case .mealOutcomes(let meal): return meal.level
        case .recurringLows, .lowsStory: return .urgent
        case .recurringHighs, .dawnRise, .stacking, .rebounds, .activityLows, .rotation: return .attention
        case .notEnoughData, .carbResponse, .activityEffects: return .info
        case .variability(let cv): return cv <= 36 ? .good : .attention
        case .preBolus(_, _, let early, let late): return early <= late - 15 ? .good : .info
        case .weekOverWeek(let range, let before, _, _, let lows, let lowsBefore):
            if range - before <= -5 || lows > lowsBefore + 1 { return .attention }
            return range - before >= 3 && lows <= lowsBefore ? .good : .info
        case .richMeals(_, _, _, _, let rich, let lean): return rich - lean >= 30 ? .attention : .info
        case .lowTreatments(let lows, let grams, _, let rebounds):
            return rebounds * 10 >= lows * 3 || grams > 25 ? .attention : .info
        case .basalDrift(let nights, let drifting, _): return drifting * 2 > nights ? .attention : .good
        case .basalHabits(let logged, let days, let spread, _, _):
            return days - logged >= 2 || spread > 180 ? .attention : .good
        case .nights(let inRange, let nights, let withLows):
            if withLows >= 2 { return .attention }
            return withLows == 0 && inRange * 10 >= nights * 7 ? .good : .info
        case .carbDays(let higher, let lower, _, _): return lower - higher >= 10 ? .attention : .info
        case .meterAgreement(let checks, let agreeing, _): return agreeing * 100 >= checks * 80 ? .good : .attention
        }
    }
}

/// How one logged kind of activity moves glucose.
public struct KindEffect: Equatable, Sendable {
    public let kind: String
    public let count, change: Int
    public let nightLowest, otherNightsLowest: Int?

    public init(kind: String, count: Int, change: Int, nightLowest: Int?, otherNightsLowest: Int?) {
        self.kind = kind; self.count = count; self.change = change
        self.nightLowest = nightLowest; self.otherNightsLowest = otherNightsLowest
    }
}

/// Time-weighted glucose bands as percentages, with mean and GMI.
public struct RangeSummary: Equatable, Sendable {
    public let veryLow, low, inRange, high, veryHigh: Double
    public let meanMgDl: Int
    public let gmiPercent, inYourRange: Double

    public init(veryLow: Double, low: Double, inRange: Double, high: Double, veryHigh: Double,
                meanMgDl: Int, gmiPercent: Double, inYourRange: Double? = nil) {
        self.veryLow = veryLow; self.low = low; self.inRange = inRange; self.high = high; self.veryHigh = veryHigh
        self.meanMgDl = meanMgDl; self.gmiPercent = gmiPercent; self.inYourRange = inYourRange ?? inRange
    }
}

/// A finger-prick beside the nearest sensor reading.
public struct MeterCheck: Equatable, Sendable {
    public static let windowMs: Int64 = 5 * 60_000
    public let meterMgDl, sensorMgDl: Int

    public init(meterMgDl: Int, sensorMgDl: Int) {
        self.meterMgDl = meterMgDl; self.sensorMgDl = sensorMgDl
    }

    public var percentDiff: Int { roundToInt(Double(sensorMgDl - meterMgDl) * 100 / Double(meterMgDl)) }
    public var agrees: Bool {
        Double(abs(sensorMgDl - meterMgDl)) <= (meterMgDl < 100 ? 20 : Double(meterMgDl) * 0.2)
    }

    public static func of(meterMgDl: Int, atMillis: Int64, readings: [Reading]) -> MeterCheck? {
        guard meterMgDl > 0 else { return nil }
        func distance(_ reading: Reading) -> Int64 { abs(epochMillis(reading.at) - atMillis) }
        guard let nearest = readings.min(by: { distance($0) < distance($1) }), distance(nearest) <= windowMs else { return nil }
        return MeterCheck(meterMgDl: meterMgDl, sensorMgDl: nearest.mgDl)
    }
}

/// Finds patterns in the last 14 days of readings and log entries.
public enum InsightEngine {
    public static let windowDays = 14
    private static let maxWeight: TimeInterval = 15 * 60
    private static let episodeMin: TimeInterval = 15 * 60
    private static let gapBreaksRun: TimeInterval = 20 * 60

    public static func analyze(_ allReadings: [Reading], allEvents: [LogEntry], now: Date,
                               timeZone: TimeZone = .current, high: Int = TargetRange.defaultHigh) -> [Insight] {
        let start = now.addingTimeInterval(-Double(windowDays) * 86_400)
        let readings = allReadings.filter { $0.at > start && $0.at <= now }.sorted { $0.at < $1.at }
        let events = allEvents.filter { $0.at > start && $0.at <= now }.sorted { $0.at < $1.at }
        let calendar = localCalendar(timeZone)
        let days = Set(readings.map { calendar.startOfDay(for: $0.at) }).count
        let coverage = coveragePercent(readings, now: now)
        guard days >= 3, coverage >= 50, let s = summary(readings, now: now, high: high) else {
            return [.notEnoughData(daysWithData: days, coveragePercent: coverage)]
        }
        let targets = Insight.Targets(days: days, coveragePercent: coverage, inRange: roundToInt(s.inRange),
                                      below70: roundToInt(s.veryLow + s.low), below54: roundToInt(s.veryLow),
                                      above180: roundToInt(s.high + s.veryHigh), above250: roundToInt(s.veryHigh),
                                      meanMgDl: s.meanMgDl, gmiPercent: s.gmiPercent,
                                      inYourRange: high < 180 ? roundToInt(s.inYourRange) : nil, yourHigh: high < 180 ? high : nil)
        var out: [Insight] = [.targets(targets), .variability(cvPercent: cvPercent(readings, now: now))]
        func add(_ insight: Insight?) { if let insight { out.append(insight) } }
        let lows = lowEpisodes(readings)
        add(recurringLows(lows, calendar))
        add(recurringHighs(readings, calendar))
        add(dawnRise(readings, events, calendar))
        let meals = mealResults(readings, events: events, timeZone: timeZone)
        for slot in MealSlot.allCases { add(mealOutcomes(slot, meals.filter { $0.slot == slot })) }
        add(preBolus(meals))
        add(stacking(lows, events))
        // Dose formulas and insulin ratios are omitted.
        add(meterAgreement(readings, events))
        add(weekOverWeek(readings, now))
        add(carbResponse(meals))
        add(richMeals(meals))
        add(rebounds(lows, readings))
        add(treatments(events, readings))
        add(activityLows(events, lows, calendar))
        add(activityEffects(readings, events: events, timeZone: timeZone))
        add(basalDrift(readings, events: events, timeZone: timeZone))
        add(basalHabits(readings, events: events, now: now, timeZone: timeZone))
        add(nights(readings, calendar))
        add(carbDays(readings, events, now, calendar))
        add(rotation(events))
        return out.sorted { $0.level.rank > $1.level.rank }
    }

    private static func meterAgreement(_ r: [Reading], _ events: [LogEntry]) -> Insight? {
        let checks = events.compactMap { entry -> MeterCheck? in
            guard entry.kind == .fingerstick, let value = entry.value else { return nil }
            return MeterCheck.of(meterMgDl: roundToInt(value), atMillis: epochMillis(entry.at), readings: r)
        }
        guard checks.count >= 3 else { return nil }
        return .meterAgreement(checks: checks.count, agreeing: checks.filter(\.agrees).count,
                               meanDiffPercent: roundToInt(average(checks.map(\.percentDiff))))
    }

    private static func weights(_ r: [Reading], _ now: Date) -> [Double] {
        r.indices.map { i in
            let next = i + 1 < r.count ? r[i + 1].at : now
            return max(60, floor(min(next.timeIntervalSince(r[i].at), maxWeight)))
        }
    }

    /// Shares the 15-minute slots since the first reading that contain data.
    public static func coveragePercent(_ r: [Reading], now: Date) -> Int {
        guard let first = r.first else { return 0 }
        func slot(_ at: Date) -> Int { Int(at.timeIntervalSince(first.at) / (15 * 60)) }
        let slots = max(slot(now) + 1, 1)
        let filled = Set(r.map { slot($0.at) }).count
        return min(filled * 100 / slots, 100)
    }

    /// Takes readings oldest first. Each reading weighs up to 15 minutes.
    public static func summary(_ r: [Reading], now: Date, high: Int = TargetRange.defaultHigh) -> RangeSummary? {
        guard !r.isEmpty else { return nil }
        let w = weights(r, now)
        let total = w.reduce(0, +)
        func pct(_ includes: (Int) -> Bool) -> Double {
            let sum = r.indices.reduce(0.0) { $0 + (includes(r[$1].mgDl) ? w[$1] : 0) }
            return sum * 100 / total
        }
        let mean = weightedMean(r, w, total)
        let gmi = Double(roundToInt(GlucoseMetrics.gmiPercent(mean) * 10)) / 10
        return RangeSummary(veryLow: pct { $0 < 54 }, low: pct { (54...69).contains($0) },
                            inRange: pct { (70...180).contains($0) }, high: pct { (181...250).contains($0) },
                            veryHigh: pct { $0 > 250 }, meanMgDl: roundToInt(mean), gmiPercent: gmi,
                            inYourRange: pct { $0 >= 70 && $0 <= high })
    }

    private static func weightedMean(_ r: [Reading], _ weights: [Double], _ total: Double) -> Double {
        r.indices.reduce(0.0) { $0 + Double(r[$1].mgDl) * weights[$1] } / total
    }

    public static func cvPercent(_ r: [Reading], now: Date) -> Int {
        let w = weights(r, now)
        let total = w.reduce(0, +)
        let mean = weightedMean(r, w, total)
        let variance = r.indices.reduce(0.0) { sum, i in
            let difference = Double(r[i].mgDl) - mean
            return sum + difference * difference * w[i]
        } / total
        return roundToInt(sqrt(variance) / mean * 100)
    }

    /// A continuous low and its lowest reading.
    public struct Episode: Equatable, Sendable {
        public let start, end: Date
        public let nadir: Int

        public init(start: Date, end: Date, nadir: Int) {
            self.start = start; self.end = end; self.nadir = nadir
        }
    }

    /// Counts runs below the threshold lasting at least 15 minutes.
    public static func lowEpisodes(_ r: [Reading], threshold: Int = 70) -> [Episode] {
        var out: [Episode] = []
        var start: Date?, last: Date?
        var nadir = Int.max
        func close(_ end: Date) {
            guard let began = start else { return }
            if end.timeIntervalSince(began) >= episodeMin { out.append(Episode(start: began, end: end, nadir: nadir)) }
            start = nil
            nadir = Int.max
        }
        for reading in r {
            if let last, reading.at.timeIntervalSince(last) > gapBreaksRun { close(last) }
            if reading.mgDl < threshold {
                if start == nil { start = reading.at }
                nadir = min(nadir, reading.mgDl)
            } else {
                close(reading.at)
            }
            last = reading.at
        }
        if let last { close(last) }
        return out
    }

    private static func recurringLows(_ lows: [Episode], _ calendar: Calendar) -> Insight? {
        guard lows.count >= 3 else { return nil }
        let starts = lows.map { (hour: calendar.component(.hour, from: $0.start), day: calendar.startOfDay(for: $0.start)) }
        var best = (from: 0, days: 0, episodes: 0)
        for from in 0..<24 {
            let window = starts.filter { ($0.hour - from + 24) % 24 < 3 }
            let days = Set(window.map { $0.day }).count
            if days > best.days || (days == best.days && window.count > best.episodes) {
                best = (from, days, window.count)
            }
        }
        guard best.days >= 3 else { return nil }
        let offsets = starts.map { ($0.hour - best.from + 24) % 24 }.filter { $0 < 3 }
        guard let first = offsets.min(), let last = offsets.max() else { return nil }
        return .recurringLows(.init(fromHour: (best.from + first) % 24, toHour: (best.from + last + 1) % 24,
                                    days: best.days, episodes: best.episodes, totalEpisodes: lows.count))
    }

    private static func recurringHighs(_ r: [Reading], _ calendar: Calendar) -> Insight? {
        let hours = Dictionary(grouping: r) { calendar.component(.hour, from: $0.at) }
        let share = (0..<24).map { hour -> Double in
            let perDay = Dictionary(grouping: hours[hour] ?? []) { calendar.startOfDay(for: $0.at) }
            guard perDay.count >= 3 else { return 0 }
            let highDays = perDay.values.filter { median($0.map(\.mgDl)) > 180 }.count
            return Double(highDays) / Double(perDay.count)
        }
        var bestStart = 0, bestLength = 0
        for from in 0..<24 {
            var length = 0
            while length < 24 && share[(from + length) % 24] >= 0.5 { length += 1 }
            if length > bestLength { bestStart = from; bestLength = length }
        }
        guard bestLength >= 2 else { return nil }
        let hoursHigh = (0..<bestLength).map { share[(bestStart + $0) % 24] }
        return .recurringHighs(fromHour: bestStart, toHour: (bestStart + bestLength) % 24,
                               percentOfDays: roundToInt(average(hoursHigh) * 100))
    }

    private static func dawnRise(_ r: [Reading], _ events: [LogEntry], _ calendar: Calendar) -> Insight? {
        let byDay = Dictionary(grouping: r) { calendar.startOfDay(for: $0.at) }
        func hour(_ at: Date) -> Int { calendar.component(.hour, from: at) }
        let rises = byDay.compactMap { date, day -> Double? in
            let night = day.filter { (3...5).contains(hour($0.at)) }
            let morning = day.filter { hour($0.at) == 7 }
            guard let nadir = night.min(by: { $0.mgDl < $1.mgDl }), !morning.isEmpty else { return nil }
            let ateBefore = events.contains { e in
                e.kind == .carb && e.at > nadir.at && calendar.startOfDay(for: e.at) == date && hour(e.at) < 8
            }
            return ateBefore ? nil : average(morning.map(\.mgDl)) - Double(nadir.mgDl)
        }
        guard rises.count >= 3 else { return nil }
        let withRise = rises.filter { $0 >= 20 }.count
        guard withRise * 2 >= rises.count else { return nil }
        return .dawnRise(nightsWithRise: withRise, nights: rises.count, medianRise: median(rises.map(roundToInt)))
    }

    /// The sensor readings and logged timing around a meal.
    public struct MealResult: Equatable, Sendable {
        public let slot: MealSlot
        public let rise: Int
        public let at2h: Int?
        public let lowWithin4h: Bool
        public let preBolusMinutes: Int?
        public let carbs: Double
        public let peakMinutes: Int
        public let change4h: Int?
        public let fat, protein: Double?
        public let start: Int
        public let atMillis: Int64

        public init(slot: MealSlot, rise: Int, at2h: Int?, lowWithin4h: Bool, preBolusMinutes: Int?,
                    carbs: Double, peakMinutes: Int = 0, change4h: Int? = nil, fat: Double? = nil,
                    protein: Double? = nil, start: Int = 0, atMillis: Int64 = 0) {
            self.slot = slot; self.rise = rise; self.at2h = at2h; self.lowWithin4h = lowWithin4h
            self.preBolusMinutes = preBolusMinutes; self.carbs = carbs; self.peakMinutes = peakMinutes
            self.change4h = change4h; self.fat = fat; self.protein = protein; self.start = start; self.atMillis = atMillis
        }
    }

    public static func slotFor(hour: Int) -> MealSlot {
        switch hour {
        case 4...10: return .breakfast
        case 11...15: return .lunch
        case 16...21: return .dinner
        default: return .late
        }
    }

    public static func mealResults(_ r: [Reading], events: [LogEntry], timeZone: TimeZone = .current) -> [MealResult] {
        let calendar = localCalendar(timeZone)
        let rapid = events.filter { $0.kind == .insulin }
        func nearest(_ at: Date, _ tolerance: TimeInterval) -> Reading? {
            func distance(_ reading: Reading) -> TimeInterval { abs(floor(at.timeIntervalSince(reading.at))) }
            return r.filter { distance($0) <= tolerance }.min { distance($0) < distance($1) }
        }
        return events.compactMap { meal in
            guard meal.kind == .carb, !meal.summary, !meal.treatment, let carbs = meal.value, carbs > 0 else { return nil }
            let t = meal.at
            guard let pre = nearest(t, 15 * 60) else { return nil }
            let after3h = r.filter { $0.at > t && $0.at <= t.addingTimeInterval(3 * 3600) }
            guard after3h.count >= 3, let peak3h = after3h.map(\.mgDl).max() else { return nil }
            let at4h = t.addingTimeInterval(4 * 3600)
            let after4h = r.filter { $0.at > t && $0.at <= at4h }
            guard let peak4h = after4h.max(by: { $0.mgDl < $1.mgDl }) else { return nil }
            let from = t.addingTimeInterval(-60 * 60), to = t.addingTimeInterval(30 * 60)
            let firstDose = rapid.filter { $0.mealId == meal.id || ($0.mealId == nil && (from...to).contains($0.at)) }
                .map { epochMillis($0.at) }.min()
            let atMillis = epochMillis(t)
            let at2h = nearest(t.addingTimeInterval(2 * 3600), 20 * 60)?.mgDl
            let change4h = nearest(at4h, 20 * 60).map { $0.mgDl - pre.mgDl }
            return MealResult(slot: slotFor(hour: calendar.component(.hour, from: t)), rise: peak3h - pre.mgDl,
                              at2h: at2h, lowWithin4h: after4h.contains { $0.mgDl < 70 },
                              preBolusMinutes: firstDose.map { Int((atMillis - $0) / 60_000) }, carbs: carbs,
                              peakMinutes: Int(peak4h.at.timeIntervalSince(t) / 60), change4h: change4h,
                              fat: meal.fat, protein: meal.protein, start: pre.mgDl, atMillis: atMillis)
        }
    }

    private static func mealOutcomes(_ slot: MealSlot, _ meals: [MealResult]) -> Insight? {
        guard meals.count >= 3 else { return nil }
        return .mealOutcomes(.init(slot: slot, meals: meals.count, highAt2h: meals.filter { ($0.at2h ?? 0) > 180 }.count,
                                   lowWithin4h: meals.filter(\.lowWithin4h).count,
                                   averageRise: roundToInt(average(meals.map(\.rise))),
                                   averagePeak: roundToInt(average(meals.map { $0.start + $0.rise }))))
    }

    private static func preBolus(_ meals: [MealResult]) -> Insight? {
        let early = meals.filter { ($0.preBolusMinutes ?? -1) >= 10 }
        let late = meals.filter { $0.preBolusMinutes.map { $0 <= 2 } ?? false }
        guard early.count >= 3, late.count >= 3 else { return nil }
        return .preBolus(earlyMeals: early.count, lateMeals: late.count,
                         earlyRise: roundToInt(average(early.map(\.rise))), lateRise: roundToInt(average(late.map(\.rise))))
    }

    private static func stacking(_ lows: [Episode], _ events: [LogEntry]) -> Insight? {
        let rapid = events.filter { $0.kind == .insulin }.map(\.at)
        let stacked = lows.filter { low in
            let from = low.start.addingTimeInterval(-4 * 3600)
            let before = rapid.filter { $0 < low.start && $0 >= from }.sorted()
            return zip(before, before.dropFirst()).contains { $1.timeIntervalSince($0) < 3 * 3600 }
        }.count
        return stacked >= 2 ? .stacking(lowsAfterStacking: stacked, totalLows: lows.count) : nil
    }

    private static func median(_ values: [Int]) -> Int { values.isEmpty ? 0 : values.sorted()[values.count / 2] }
    private static func average(_ values: [Int]) -> Double { values.reduce(0.0) { $0 + Double($1) } / Double(values.count) }
    private static func average(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

    public static func richMeal(fat: Double?, protein: Double?) -> Bool { (fat ?? 0) >= 20 || (protein ?? 0) >= 25 }

    private static func weekOverWeek(_ r: [Reading], _ now: Date) -> Insight? {
        let split = now.addingTimeInterval(-7 * 86_400)
        let recent = r.filter { $0.at > split }, before = r.filter { $0.at <= split }
        guard coveragePercent(recent, now: now) >= 50, let first = before.first,
              split.timeIntervalSince(first.at) >= 5 * 86_400,
              let a = summary(recent, now: now), let b = summary(before, now: split) else { return nil }
        return .weekOverWeek(inRange: roundToInt(a.inRange), inRangeBefore: roundToInt(b.inRange), mean: a.meanMgDl,
                             meanBefore: b.meanMgDl, lows: lowEpisodes(recent).count, lowsBefore: lowEpisodes(before).count)
    }

    private static func carbResponse(_ meals: [MealResult]) -> Insight? {
        let counted = meals.filter { $0.carbs >= 10 }
        let slots = MealSlot.allCases.compactMap { slot -> Insight.SlotRise? in
            let ms = counted.filter { $0.slot == slot }
            guard ms.count >= 3 else { return nil }
            let rises = ms.map { roundToInt(Double($0.rise * 10) / $0.carbs) }
            return .init(slot: slot, per10g: median(rises), meals: ms.count)
        }
        return slots.count < 2 ? nil : .carbResponse(slots: slots, peakMinutes: median(counted.map(\.peakMinutes)))
    }

    private static func richMeals(_ meals: [MealResult]) -> Insight? {
        let known = meals.filter { $0.fat != nil || $0.protein != nil }
        let rich = known.filter { richMeal(fat: $0.fat, protein: $0.protein) }
        let lean = known.filter { !richMeal(fat: $0.fat, protein: $0.protein) }
        let richLater = rich.compactMap(\.change4h), leanLater = lean.compactMap(\.change4h)
        guard rich.count >= 3, lean.count >= 3, richLater.count >= 2, leanLater.count >= 2 else { return nil }
        return .richMeals(rich: rich.count, lean: lean.count, richPeak: median(rich.map(\.peakMinutes)),
                          leanPeak: median(lean.map(\.peakMinutes)), richAt4h: median(richLater), leanAt4h: median(leanLater))
    }

    public static func treatments(_ events: [LogEntry], _ r: [Reading]) -> Insight? {
        let treatments = events.filter { $0.kind == .carb && $0.treatment && ($0.value ?? 0) > 0 }.sorted { $0.at < $1.at }
        guard treatments.count >= 3 else { return nil }
        let grams = treatments.compactMap(\.value).sorted()
        let firsts = treatments.indices.filter { i in
            i == 0 || epochMillis(treatments[i].at) - epochMillis(treatments[i - 1].at) > 30 * 60_000
        }
        let seconds = firsts.filter { i in
            let at = epochMillis(treatments[i].at)
            return treatments.contains { (1...(30 * 60_000)).contains(epochMillis($0.at) - at) }
        }.count
        let rebounds = firsts.filter { i in
            let at = treatments[i].at
            return r.contains { $0.at > at && $0.at <= at.addingTimeInterval(2 * 3600) && $0.mgDl > 180 }
        }.count
        return .lowTreatments(lows: firsts.count, medianGrams: roundToInt(grams[grams.count / 2]),
                              secondRounds: seconds, rebounds: rebounds)
    }

    private static func rebounds(_ lows: [Episode], _ r: [Reading]) -> Insight? {
        guard lows.count >= 3 else { return nil }
        let n = lows.filter { low in
            r.contains { $0.at > low.end && $0.at <= low.end.addingTimeInterval(2 * 3600) && $0.mgDl > 180 }
        }.count
        return n >= 2 && n * 10 >= lows.count * 3 ? .rebounds(rebounds: n, lows: lows.count) : nil
    }

    public static func activityEffects(_ r: [Reading], events: [LogEntry], timeZone: TimeZone = .current) -> Insight? {
        let acts = events.filter { $0.kind == .activity && !($0.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !acts.isEmpty else { return nil }
        let calendar = localCalendar(timeZone)
        let overnight = r.filter { calendar.component(.hour, from: $0.at) < 6 }
        let nightLow = Dictionary(grouping: overnight) { calendar.startOfDay(for: $0.at) }.compactMapValues { $0.map(\.mgDl).min() }
        func nightAfter(_ e: LogEntry) -> Date? {
            let day = calendar.startOfDay(for: e.at)
            if calendar.component(.hour, from: e.at) < 6 { return day }
            return calendar.date(byAdding: .day, value: 1, to: day).map { calendar.startOfDay(for: $0) }
        }
        func near(_ at: Date) -> Int? {
            func distance(_ reading: Reading) -> TimeInterval { abs(reading.at.timeIntervalSince(at)) }
            return r.filter { distance($0) <= 15 * 60 }.min { distance($0) < distance($1) }?.mgDl
        }
        func kind(_ e: LogEntry) -> String {
            let note = e.note ?? ""
            let name = note.range(of: " · ").map { String(note[..<$0.lowerBound]) } ?? note
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let activeNights = Set(acts.compactMap(nightAfter))
        let other = nightLow.filter { !activeNights.contains($0.key) }.map { $0.value }
        let grouped = Dictionary(grouping: acts, by: kind)
        let names = unique(acts.map(kind))
        let kinds = names.compactMap { name -> KindEffect? in
            let list = grouped[name] ?? []
            let changes = list.compactMap { e -> Int? in
                let end = e.at.addingTimeInterval(((e.value ?? 0).rounded(.towardZero) + 60) * 60)
                guard let start = near(e.at), let after = near(end) else { return nil }
                return after - start
            }
            guard changes.count >= 3 else { return nil }
            let nights = list.compactMap(nightAfter).compactMap { nightLow[$0] }
            return KindEffect(kind: name, count: changes.count, change: median(changes),
                              nightLowest: nights.count >= 2 ? median(nights) : nil,
                              otherNightsLowest: other.count >= 2 ? median(other) : nil)
        }.sorted { $0.count > $1.count }
        return kinds.isEmpty ? nil : .activityEffects(kinds: kinds)
    }

    public static func basalDrift(_ r: [Reading], events: [LogEntry], timeZone: TimeZone = .current) -> Insight? {
        let calendar = localCalendar(timeZone)
        let basal = events.filter { $0.kind == .basal }
        func around(_ at: Date) -> Double? {
            let nearby = r.filter { abs($0.at.timeIntervalSince(at)) <= 30 * 60 }
            return nearby.count >= 2 ? average(nearby.map(\.mgDl)) : nil
        }
        let dates = unique(r.map { calendar.startOfDay(for: $0.at) })
        let drifts = dates.compactMap { midnight -> Int? in
            let six = midnight.addingTimeInterval(6 * 3600)
            let from = midnight.addingTimeInterval(-4 * 3600)
            let busy = events.contains { ($0.kind == .carb || $0.kind == .insulin) && (from...six).contains($0.at) }
            guard !busy, !r.contains(where: { (midnight...six).contains($0.at) && $0.mgDl < 70 }) else { return nil }
            let basalCutoff = six.addingTimeInterval(-26 * 3600)
            guard basal.isEmpty || basal.contains(where: { $0.at <= six && $0.at > basalCutoff }),
                  let a = around(midnight), let b = around(six) else { return nil }
            return roundToInt(b - a)
        }
        guard drifts.count >= 3 else { return nil }
        let med = median(drifts)
        let drifting = drifts.filter { abs($0) > 30 && ($0 > 0) == (med > 0) }.count
        return .basalDrift(nights: drifts.count, drifting: drifting, medianDrift: med)
    }

    public static func basalHabits(_ r: [Reading], events: [LogEntry], now: Date, timeZone: TimeZone = .current) -> Insight? {
        let basal = events.filter { $0.kind == .basal }
        guard basal.count >= 5, let first = basal.first else { return nil }
        let calendar = localCalendar(timeZone)
        let today = calendar.startOfDay(for: now)
        var day = calendar.startOfDay(for: first.at)
        var days: [Date] = []
        while day < today {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        guard days.count >= 5 else { return nil }
        let logged = Set(basal.map { calendar.startOfDay(for: $0.at) })
        let raw = basal.map { e -> Int in
            let parts = calendar.dateComponents([.hour, .minute], from: e.at)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        let usual = median(raw)
        let nearMidnight = usual < 180 || usual > 1260
        let minutes = raw.map { nearMidnight ? ($0 + 720) % 1440 : $0 }.sorted()
        let trimmed = minutes.count >= 7 ? minutes.dropFirst().dropLast() : minutes[...]
        guard let a = trimmed.first, let b = trimmed.last else { return nil }
        func mean(_ day: Date) -> Double? {
            let start = day.addingTimeInterval(Double(usual) * 60)
            let end = start.addingTimeInterval(24 * 3600)
            let values = r.filter { $0.at >= start && $0.at < end }
            return values.count >= 48 ? average(values.map(\.mgDl)) : nil
        }
        let loggedDays = days.filter { logged.contains($0) }
        let missed = days.filter { !logged.contains($0) }.compactMap(mean)
        let usualMeans = loggedDays.compactMap(mean)
        return .basalHabits(logged: loggedDays.count, days: days.count, spreadMinutes: b - a,
                            meanAfterMissed: missed.isEmpty ? nil : roundToInt(average(missed)),
                            meanUsual: usualMeans.isEmpty ? 0 : roundToInt(average(usualMeans)))
    }

    private static func activityLows(_ events: [LogEntry], _ lows: [Episode], _ calendar: Calendar) -> Insight? {
        let workouts = events.filter { $0.kind == .activity && ($0.value ?? 0) >= 15 }
        guard workouts.count >= 2 else { return nil }
        let followed = workouts.compactMap { w in
            lows.first { $0.start > w.at && $0.start <= w.at.addingTimeInterval(24 * 3600) }
        }
        guard followed.count >= 2 else { return nil }
        return .activityLows(followed: followed.count, workouts: workouts.count,
                             overnight: followed.filter { calendar.component(.hour, from: $0.start) < 6 }.count)
    }

    private static func nights(_ r: [Reading], _ calendar: Calendar) -> Insight? {
        let overnight = r.filter { calendar.component(.hour, from: $0.at) < 6 }
        let grouped = Dictionary(grouping: overnight) { calendar.startOfDay(for: $0.at) }
        let nights = grouped.values.filter { night in
            guard let first = night.first, let last = night.last else { return false }
            return last.at.timeIntervalSince(first.at) >= 4 * 3600
        }
        guard nights.count >= 5 else { return nil }
        return .nights(inRange: nights.filter { $0.allSatisfy { (70...180).contains($0.mgDl) } }.count,
                       nights: nights.count, withLows: nights.filter { !lowEpisodes($0).isEmpty }.count)
    }

    private static func carbDays(_ r: [Reading], _ events: [LogEntry], _ now: Date, _ calendar: Calendar) -> Insight? {
        let today = calendar.startOfDay(for: now)
        let meals = events.filter { $0.kind == .carb }
        let mealDays = meals.map { calendar.startOfDay(for: $0.at) }
        var carbs: [Date: Double] = [:]
        for (day, meal) in zip(mealDays, meals) { carbs[day, default: 0] += meal.value ?? 0 }
        let byDay = Dictionary(grouping: r) { calendar.startOfDay(for: $0.at) }
        let days = unique(mealDays).filter { day in
            guard day != today, let readings = byDay[day], let first = readings.first, let last = readings.last else { return false }
            return last.at.timeIntervalSince(first.at) >= 12 * 3600
        }.sorted { carbs[$0, default: 0] < carbs[$1, default: 0] }
        guard days.count >= 6 else { return nil }
        let half = days.count / 2
        func tir(_ dates: ArraySlice<Date>) -> Int {
            let values = dates.compactMap { day -> Double? in
                guard let readings = byDay[day], let last = readings.last else { return nil }
                return summary(readings, now: last.at)?.inRange
            }
            return roundToInt(average(values))
        }
        return .carbDays(higherTir: tir(days.suffix(half)), lowerTir: tir(days.prefix(half)),
                         splitGrams: roundToInt(carbs[days[half], default: 0]), days: days.count)
    }

    private static func unique<T: Hashable>(_ values: [T]) -> [T] {
        var seen: Set<T> = []
        return values.filter { seen.insert($0).inserted }
    }

    private static func rotation(_ events: [LogEntry]) -> Insight? {
        let known: Set = ["ABDOMEN_LEFT", "ABDOMEN_RIGHT", "THIGH_LEFT", "THIGH_RIGHT",
                          "ARM_LEFT", "ARM_RIGHT", "BUTTOCK_LEFT", "BUTTOCK_RIGHT"]
        for kind: LogEntry.Kind in [.insulin, .basal] {
            let sites = events.filter { $0.kind == kind }.compactMap(\.site).filter { known.contains($0) }
            guard sites.count >= 10 else { continue }
            let counts = Dictionary(grouping: sites, by: { $0 }).mapValues { $0.count }
            guard let top = unique(sites).max(by: { counts[$0, default: 0] < counts[$1, default: 0] }) else { continue }
            let count = counts[top, default: 0]
            if count * 2 >= sites.count { return .rotation(site: top, count: count, total: sites.count, longActing: kind == .basal) }
        }
        return nil
    }
}

/// An action the app can offer for a finding.
public enum InsightAction: String, Sendable {
    case turnOnGoingLow = "TURN_ON_GOING_LOW", turnOnWorkoutCheck = "TURN_ON_WORKOUT_CHECK"
    case logInsulin = "LOG_INSULIN", openCalibration = "OPEN_CALIBRATION", openSites = "OPEN_SITES"
    case logMeal = "LOG_MEAL", report = "REPORT", lookAt = "LOOK_AT"

    public func applies(on: InEffect) -> Bool {
        switch self {
        case .turnOnGoingLow: return !on.goingLow
        case .turnOnWorkoutCheck: return !on.workoutCheck
        case .openCalibration: return !on.calibration
        default: return true
        }
    }
}

/// Settings already in effect when picking an action.
public struct InEffect: Equatable, Sendable {
    public let goingLow, workoutCheck, calibration: Bool

    public init(goingLow: Bool = false, workoutCheck: Bool = false, calibration: Bool = false) {
        self.goingLow = goingLow; self.workoutCheck = workoutCheck; self.calibration = calibration
    }
}

public enum LowCause: String, Sendable {
    case workouts = "WORKOUTS", stacking = "STACKING"
}

/// An insight ranked for the digest, with its actions in order.
public struct Finding: Equatable, Sendable {
    public let insight: Insight
    public let priority: Int
    public let actions: [InsightAction]

    public init(insight: Insight, priority: Int, actions: [InsightAction]) {
        self.insight = insight; self.priority = priority; self.actions = actions
    }

    public func action(on: InEffect) -> InsightAction { actions.first { $0.applies(on: on) } ?? .lookAt }
}

/// Low patterns, nights with lows and the likeliest cause.
public struct LowsStory: Equatable, Sendable {
    public let recurring: Insight.RecurringLows?
    public let nightsWithLows, nights: Int
    public let cause: LowCause?
    public let totalLows: Int
    public var level: Level { .urgent }

    public init(recurring: Insight.RecurringLows?, nightsWithLows: Int, nights: Int, cause: LowCause?, totalLows: Int) {
        self.recurring = recurring; self.nightsWithLows = nightsWithLows; self.nights = nights
        self.cause = cause; self.totalLows = totalLows
    }
}

public let mealDays = 5

/// What still needs more data.
public enum NotEnough: Equatable, Sendable {
    case readings(days: Int, needed: Int = 3)
    case meals(days: Int, needed: Int = mealDays)
}

/// The 14-day line and the ranked findings for the insights screen.
public struct InsightDigest: Equatable, Sendable {
    public let days: Int
    public let inRange, inRangeChange: Int?
    public let targets: Insight.Targets?
    public let oneThing: Finding?
    public let alsoWorth, more: [Finding]
    public let notEnough: NotEnough?

    public init(days: Int, inRange: Int?, inRangeChange: Int?, targets: Insight.Targets?, oneThing: Finding?,
                alsoWorth: [Finding], more: [Finding], notEnough: NotEnough?) {
        self.days = days; self.inRange = inRange; self.inRangeChange = inRangeChange; self.targets = targets
        self.oneThing = oneThing; self.alsoWorth = alsoWorth; self.more = more; self.notEnough = notEnough
    }
}

/// Groups and ranks the observations for the digest.
public enum InsightDigestBuilder {
    public static func build(_ insights: [Insight], events: [LogEntry], now: Date, timeZone: TimeZone = .current) -> InsightDigest {
        for insight in insights {
            if case .notEnoughData(let days, _) = insight {
                return InsightDigest(days: days, inRange: nil, inRangeChange: nil, targets: nil, oneThing: nil,
                                     alsoWorth: [], more: [], notEnough: .readings(days: days))
            }
        }
        let targets = firstTargets(insights)
        let change = insights.compactMap { insight -> Int? in
            if case .weekOverWeek(let a, let b, _, _, _, _) = insight { return a - b }
            return nil
        }.first
        let ranked = findings(insights).sorted { $0.priority > $1.priority }
        let worth = ranked.indices.filter { ranked[$0].insight.level != .good }
        let one = worth.first { ranked[$0].insight.level.rank >= Level.attention.rank }
        let also = worth.filter { $0 != one }.prefix(3)
        let more = ranked.indices.filter { $0 != one && !also.contains($0) }
        let calendar = localCalendar(timeZone)
        let since = now.addingTimeInterval(-Double(InsightEngine.windowDays) * 86_400)
        let dates = events.filter { $0.kind == .carb && $0.at > since }.map { calendar.startOfDay(for: $0.at) }
        let days = Set(dates).count
        let notEnough: NotEnough? = one == nil && meals(insights).isEmpty && days < mealDays ? .meals(days: days) : nil
        return InsightDigest(days: targets?.days ?? 0, inRange: targets?.inRange, inRangeChange: change, targets: targets,
                             oneThing: one.map { ranked[$0] }, alsoWorth: also.map { ranked[$0] },
                             more: more.map { ranked[$0] }, notEnough: notEnough)
    }

    private static func firstTargets(_ insights: [Insight]) -> Insight.Targets? {
        insights.compactMap { insight -> Insight.Targets? in
            if case .targets(let targets) = insight { return targets }
            return nil
        }.first
    }

    private static func meals(_ insights: [Insight]) -> [Insight.MealOutcomes] {
        insights.compactMap { insight in
            if case .mealOutcomes(let meal) = insight { return meal }
            return nil
        }
    }

    public static func findings(_ insights: [Insight]) -> [Finding] {
        let recurring = insights.compactMap { insight -> Insight.RecurringLows? in
            if case .recurringLows(let lows) = insight { return lows }
            return nil
        }.first
        let nights = insights.compactMap { insight -> (nights: Int, lows: Int)? in
            if case .nights(_, let nights, let lows) = insight { return (nights, lows) }
            return nil
        }.first
        let stacking = insights.compactMap { insight -> (stacked: Int, total: Int)? in
            if case .stacking(let stacked, let total) = insight { return (stacked, total) }
            return nil
        }.first
        let workouts = insights.compactMap { insight -> Int? in
            if case .activityLows(let followed, _, _) = insight { return followed }
            return nil
        }.first
        var cause: LowCause?
        if let workouts, workouts >= 2 { cause = .workouts }
        else if let stacking, stacking.stacked * 3 >= stacking.total { cause = .stacking }

        var out: [Finding] = []
        func add(_ insight: Insight, _ priority: Int, _ actions: [InsightAction] = [.lookAt]) {
            out.append(Finding(insight: insight, priority: priority, actions: actions))
        }
        let lowsWorthSaying = recurring != nil || (nights?.lows ?? 0) >= 2 || cause != nil || firstTargets(insights)?.metBelow70 == false
        if lowsWorthSaying {
            let story = LowsStory(recurring: recurring, nightsWithLows: nights?.lows ?? 0, nights: nights?.nights ?? 0,
                                  cause: cause, totalLows: recurring?.totalEpisodes ?? stacking?.total ?? 0)
            // Dose setup and ratio learning actions are omitted.
            let first: [InsightAction] = cause == .workouts ? [.turnOnWorkoutCheck] : []
            add(.lowsStory(story), 100, first + [.turnOnGoingLow, .lookAt, .report])
        }
        let meals = meals(insights)
        let hardest = meals.indices.filter { meals[$0].level != .good }.max { meals[$0].averagePeak < meals[$1].averagePeak }
        for (i, meal) in meals.enumerated() {
            let priority = meal.lowWithin4h >= 2 ? 90 : i == hardest ? 60 : 15
            add(.mealOutcomes(meal), priority, [.logInsulin, .lookAt])
        }
        for insight in insights {
            switch insight {
            case .recurringHighs: add(insight, 55)
            case .rebounds: add(insight, 58)
            case .lowTreatments where insight.level == .attention: add(insight, 57)
            case .meterAgreement: add(insight, insight.level == .good ? 5 : 52, [.openCalibration, .lookAt])
            case .dawnRise: add(insight, 50, [.lookAt, .report])
            case .basalDrift: add(insight, insight.level == .attention ? 53 : 6, [.lookAt, .report])
            case .basalHabits: add(insight, insight.level == .attention ? 48 : 4)
            case .activityEffects: add(insight, 20)
            case .variability: add(insight, insight.level == .good ? 8 : 45)
            case .rotation: add(insight, 40, [.openSites])
            case .richMeals: add(insight, insight.level == .attention ? 35 : 12)
            case .preBolus: add(insight, 30, [.logInsulin])
            case .carbDays: add(insight, 25)
            case .carbResponse: add(insight, 20)
            case .nights where !lowsWorthSaying: add(insight, insight.level == .good ? 10 : 40, [.turnOnGoingLow, .lookAt])
            default: break
            }
        }
        return out
    }
}
