import Foundation

// Kotlin rounds ties toward positive infinity and clamps to a 32-bit Int.
func roundToInt(_ value: Double) -> Int {
    precondition(!value.isNaN)
    return kotlinInt(floor(value + 0.5))
}

private func kotlinInt(_ value: Double) -> Int {
    if value.isNaN { return 0 }
    return Int(min(max(value, Double(Int32.min)), Double(Int32.max)))
}

func epochMillis(_ at: Date) -> Int64 {
    Int64(floor(at.timeIntervalSince1970 * 1_000))
}

func localCalendar(_ timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
}

/// The five glucose trend arrows.
public enum TrendDirection: String, Codable, CaseIterable, Sendable {
    case fallingFast = "FALLING_FAST", falling = "FALLING", steady = "STEADY"
    case rising = "RISING", risingFast = "RISING_FAST"

    /// The arrow number carried by a reading.
    public var code: Int {
        switch self {
        case .fallingFast: return -2
        case .falling: return -1
        case .steady: return 0
        case .rising: return 1
        case .risingFast: return 2
        }
    }

    public init?(code: Int) {
        guard let direction = Self.allCases.first(where: { $0.code == code }) else { return nil }
        self = direction
    }
}

/// A glucose value and its time for metrics calculations.
public struct GlucoseSample: Equatable, Sendable {
    public let timestamp: Date
    public let glucoseMgDl: Int

    public init(timestamp: Date, glucoseMgDl: Int) {
        self.timestamp = timestamp; self.glucoseMgDl = glucoseMgDl
    }
}

/// The everyday target range. Only its upper edge is adjustable.
public enum TargetRange {
    public static let low = 70
    public static let defaultHigh = 180
    public static let highRange = 120...180
    private static let lock = NSLock()
    private static var storedHigh = defaultHigh

    public static var high: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedHigh
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            storedHigh = newValue
        }
    }
}

/// Glucose units, range, variability and trend calculations.
public enum GlucoseMetrics {
    public static func mgDlToMmolL(_ mgDl: Int) -> Double { Double(mgDl) / 18 }
    public static func mmolLToMgDl(_ mmolL: Double) -> Int { kotlinInt(mmolL * 18) }

    public enum RangeBracket: String, CaseIterable, Sendable {
        case veryLow = "VERY_LOW", low = "LOW", inRange = "IN_RANGE", high = "HIGH", veryHigh = "VERY_HIGH"
    }

    public static func bracketFor(_ mgDl: Int, high: Int = TargetRange.defaultHigh) -> RangeBracket {
        if mgDl < 54 { return .veryLow }
        if mgDl < TargetRange.low { return .low }
        if mgDl <= high { return .inRange }
        return mgDl <= 250 ? .high : .veryHigh
    }

    /// Percent of readings in each bracket. Empty input gives five zeros.
    public static func timeInRange(_ readings: [GlucoseSample], high: Int = TargetRange.defaultHigh) -> [RangeBracket: Double] {
        var counts: [RangeBracket: Int] = [:]
        for reading in readings { counts[bracketFor(reading.glucoseMgDl, high: high), default: 0] += 1 }
        return Dictionary(uniqueKeysWithValues: RangeBracket.allCases.map { bracket in
            let percent = readings.isEmpty ? 0 : Double(counts[bracket, default: 0]) * 100 / Double(readings.count)
            return (bracket, percent)
        })
    }

    public static func gmiPercent(_ meanGlucoseMgDl: Double) -> Double { 3.31 + 0.02392 * meanGlucoseMgDl }

    public static func mean(_ readings: [GlucoseSample]) -> Double {
        guard !readings.isEmpty else { return 0 }
        return readings.reduce(0.0) { $0 + Double($1.glucoseMgDl) } / Double(readings.count)
    }

    public static func standardDeviation(_ readings: [GlucoseSample]) -> Double {
        guard readings.count >= 2 else { return 0 }
        let average = mean(readings)
        let sum = readings.reduce(0.0) { sum, reading in
            let difference = Double(reading.glucoseMgDl) - average
            return sum + difference * difference
        }
        return sqrt(sum / Double(readings.count - 1))
    }

    public static func coefficientOfVariationPercent(_ readings: [GlucoseSample]) -> Double {
        let average = mean(readings)
        return average == 0 ? 0 : standardDeviation(readings) / average * 100
    }

    private static func traceLengthRatio(_ readings: [GlucoseSample]) -> Double {
        let sorted = readings.sorted { $0.timestamp < $1.timestamp }
        var path = 0.0, flat = 0.0
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            let minutes = floor(b.timestamp.timeIntervalSince(a.timestamp) * 1_000) / 60_000
            let glucose = Double(b.glucoseMgDl - a.glucoseMgDl)
            path += sqrt(minutes * minutes + glucose * glucose)
            flat += minutes
        }
        return flat == 0 ? 1 : path / flat
    }

    public static func glycemicVariabilityIndex(_ readings: [GlucoseSample]) -> Double { traceLengthRatio(readings) }

    public static func glucoseVariabilityPercent(_ readings: [GlucoseSample]) -> Double {
        (traceLengthRatio(readings) - 1) * 100
    }

    /// Scores variability, mean, time in range and the counts of low episodes.
    public static func patientGlycemicStatus(_ readings: [GlucoseSample], n54: Int, n70: Int) -> Double {
        let gvp = glucoseVariabilityPercent(readings)
        let average = mean(readings)
        let ptir = timeInRange(readings)[.inRange] ?? 0
        let f = 1 + 9 / (1 + exp(-0.049 * (gvp - 65.47)))
        let lowMean = 1 / (1 + exp(0.1139 * (average - 72.08)))
        let highMean = 1 / (1 + exp(-0.09195 * (average - 157.57)))
        let g = 1 + 9 * (lowMean + highMean)
        let h = 1 + 9 / (1 + exp(0.0833 * (ptir - 55.04)))
        let a = 0.5 + 4.5 * (1 - exp(-0.91093 * Double(n54)))
        let b = Double(n70) <= 7.65 ? 0.5714 * Double(n70) + 0.625 : 5
        return f + g + h + a + b
    }

    /// Uses the reading nearest to 15 minutes before the newest.
    public static func trendFor(_ readings: [GlucoseSample]) -> TrendDirection {
        let sorted = readings.sorted { $0.timestamp < $1.timestamp }
        guard let last = sorted.last else { return .steady }
        let target = last.timestamp.addingTimeInterval(-15 * 60)
        func distance(_ reading: GlucoseSample) -> Double {
            abs((target.timeIntervalSince(reading.timestamp) * 1_000).rounded(.towardZero))
        }
        let reference = sorted.dropLast().min { distance($0) < distance($1) }
        guard let reference else { return .steady }
        let minutes = floor(last.timestamp.timeIntervalSince(reference.timestamp) * 1_000) / 60_000
        guard minutes > 0 else { return .steady }
        let rate = Double(last.glucoseMgDl - reference.glucoseMgDl) / minutes
        if rate < -2 { return .fallingFast }
        if rate < -1 { return .falling }
        if rate <= 1 { return .steady }
        return rate <= 2 ? .rising : .risingFast
    }
}

/// Finger-prick readings for when the sensor has gone quiet.
public enum FingerPricks {
    public static let fresh: TimeInterval = 15 * 60
    public static let modeAfter: TimeInterval = 30 * 60

    public struct Prick: Equatable, Sendable {
        public let at: Date
        public let mgDl: Int
        public let finger: String?

        public init(at: Date, mgDl: Int, finger: String? = nil) {
            self.at = at; self.mgDl = mgDl; self.finger = finger
        }
    }

    public struct Current: Equatable, Sendable {
        public let mgDl: Int
        public let trend: TrendDirection?
        public let at: Date
        public let prick: Bool

        public init(mgDl: Int, trend: TrendDirection?, at: Date, prick: Bool) {
            self.mgDl = mgDl; self.trend = trend; self.at = at; self.prick = prick
        }
    }

    public static func asReading(_ p: Prick) -> Reading { Reading(at: p.at, mgDl: p.mgDl, trend: Reading.fingerPrick) }

    public static func of(_ events: [LogEntry]) -> [Prick] {
        events.compactMap { entry -> Prick? in
            guard entry.kind == .fingerstick, let value = entry.value else { return nil }
            return Prick(at: entry.at, mgDl: roundToInt(value), finger: entry.site)
        }.sorted { $0.at < $1.at }
    }

    /// Uses a fresh sensor reading first, then a fresh prick from the oldest-first list.
    public static func current(_ latest: Reading?, pricks: [Prick], now: Date, warmup: Bool = false) -> Current? {
        if let latest, !warmup, !latest.isPrick, (0...Feed.freshFor).contains(now.timeIntervalSince(latest.at)) {
            let trend = latest.trend.flatMap { TrendDirection(code: $0) }
            return Current(mgDl: latest.mgDl, trend: trend, at: latest.at, prick: false)
        }
        return pricks.last { (0...fresh).contains(now.timeIntervalSince($0.at)) }
            .map { Current(mgDl: $0.mgDl, trend: nil, at: $0.at, prick: true) }
    }
}

extension Reading {
    public var isPrick: Bool { trend == Self.fingerPrick }
}

/// The newest gap between readings that the sensor's memory can fill.
public enum MemoryGap {
    public static let min: TimeInterval = 30 * 60
    public static let memory: TimeInterval = 8 * 60 * 60

    public static func fillable(_ readings: [Reading], now: Date) -> (start: Date, end: Date)? {
        let since = now.addingTimeInterval(-memory)
        let times = readings.map(\.at).filter { (since...now).contains($0) }.sorted()
        for (a, b) in zip(times.reversed().dropFirst(), times.reversed()) {
            if b.timeIntervalSince(a) >= min { return (a, b) }
        }
        return nil
    }
}

/// Readings that jump too far from both their neighbors.
public enum Spikes {
    public static let maxMgDlPerMin = 10.0
    private static let neighbour: TimeInterval = 15 * 60

    /// Takes readings in chronological order.
    public static func of(_ readings: [Reading]) -> [Reading] {
        guard readings.count >= 3 else { return [] }
        return (1..<(readings.count - 1)).compactMap { i in
            let reading = readings[i]
            return impossible(readings[i - 1], reading) && impossible(reading, readings[i + 1]) ? reading : nil
        }
    }

    public static func without(_ readings: [Reading]) -> [Reading] {
        let spikes = Set(of(readings).map(\.at))
        return spikes.isEmpty ? readings : readings.filter { !spikes.contains($0.at) }
    }

    private static func impossible(_ a: Reading, _ b: Reading) -> Bool {
        let gap = b.at.timeIntervalSince(a.at)
        guard (0...neighbour).contains(gap) else { return false }
        let minutes = max(1, floor(gap) / 60)
        return Double(abs(b.mgDl - a.mgDl)) / minutes > maxMgDlPerMin
    }
}

/// Finds a stable reading in the sensor's first hour.
public enum WarmupReadings {
    /// Takes only first-hour readings, in any order.
    public static func settled(_ readings: [Reading], now: Date) -> Reading? {
        var seen: Set<Date> = []
        let fresh = readings.filter { now.timeIntervalSince($0.at) <= 10 * 60 && seen.insert($0.at).inserted }
        let last = fresh.sorted { $0.at < $1.at }.suffix(3)
        guard last.count == 3, last.allSatisfy({ (40...400).contains($0.mgDl) }) else { return nil }
        let steady = zip(last, last.dropFirst()).allSatisfy { a, b in
            let minutes = max(1, floor(b.at.timeIntervalSince(a.at)) / 60)
            return Double(abs(b.mgDl - a.mgDl)) / minutes <= Spikes.maxMgDlPerMin
        }
        return steady ? last.last : nil
    }
}

/// One graph reading and its change from the previous reading, if close enough.
public struct ReadingRowText: Equatable, Sendable {
    public let key: Int64
    public let time: Date
    public let mgDl: Int
    public let trend: Int?
    public let delta: Int?

    public init(key: Int64, time: Date, mgDl: Int, trend: Int?, delta: Int?) {
        self.key = key; self.time = time; self.mgDl = mgDl; self.trend = trend; self.delta = delta
    }
}

/// One local day of graph readings, newest first.
public struct ReadingDay: Equatable, Sendable {
    public let date: Date
    public let rows: [ReadingRowText]

    public init(date: Date, rows: [ReadingRowText]) { self.date = date; self.rows = rows }
}

/// Points, rows and axes for the glucose graph.
public enum GraphMath {
    /// Means per bucket, with the bucket's middle time and last reading's trend.
    public static func downsample(_ readings: [Reading], bucketMillis: Int64) -> [Reading] {
        guard bucketMillis != 0 else { return [] }
        var order: [Int64] = []
        var buckets: [Int64: [Reading]] = [:]
        for reading in readings {
            let bucket = epochMillis(reading.at) / bucketMillis
            if buckets[bucket] == nil { order.append(bucket) }
            buckets[bucket, default: []].append(reading)
        }
        return order.compactMap { bucket in
            guard let values = buckets[bucket], let last = values.last else { return nil }
            let average = values.reduce(0.0) { $0 + Double($1.mgDl) } / Double(values.count)
            let center = bucket * bucketMillis + bucketMillis / 2
            return Reading(at: Date(timeIntervalSince1970: Double(center) / 1_000), mgDl: roundToInt(average), trend: last.trend)
        }
    }

    /// Groups chronological readings by local day, with the newest row first.
    public static func readingDays(_ readings: [Reading], timeZone: TimeZone = .current) -> [ReadingDay] {
        let calendar = localCalendar(timeZone)
        var days: [Date] = []
        var rows: [Date: [ReadingRowText]] = [:]
        for i in readings.indices.reversed() {
            let reading = readings[i]
            let key = epochMillis(reading.at)
            let day = calendar.startOfDay(for: reading.at)
            var delta: Int?
            if i > 0, key - epochMillis(readings[i - 1].at) <= 15 * 60_000 {
                delta = reading.mgDl - readings[i - 1].mgDl
            }
            if rows[day] == nil { days.append(day) }
            let row = ReadingRowText(key: key, time: reading.at, mgDl: reading.mgDl, trend: reading.trend, delta: delta)
            rows[day, default: []].append(row)
        }
        return days.map { ReadingDay(date: $0, rows: rows[$0] ?? []) }
    }

    public static func yMaxFor(_ readings: [Reading]) -> Int {
        let highest = readings.map(\.mgDl).max() ?? 0
        return min(max((highest + 59) / 50 * 50, 250), 400)
    }

    /// Whole local-hour ticks after the start and through the end.
    public static func timeTicks(startMillis: Int64, endMillis: Int64, stepHours: Int, timeZone: TimeZone = .current) -> [Int64] {
        guard stepHours != 0 else { return [] }
        let start = Date(timeIntervalSince1970: Double(startMillis) / 1_000)
        let offset = Int64(timeZone.secondsFromGMT(for: start)) * 1_000
        let hour: Int64 = 3_600_000
        let remainder = ((startMillis + offset) % hour + hour) % hour
        var base = startMillis - remainder
        let candidate = Date(timeIntervalSince1970: Double(base) / 1_000)
        if timeZone.secondsFromGMT(for: candidate) != timeZone.secondsFromGMT(for: start) {
            let utc = localCalendar(TimeZone(secondsFromGMT: 0)!)
            let local = Date(timeIntervalSince1970: Double(base + offset) / 1_000)
            let parts = utc.dateComponents([.year, .month, .day, .hour], from: local)
            if let truncated = localCalendar(timeZone).date(from: parts) { base = epochMillis(truncated) }
        }
        var tick = base + hour
        var ticks: [Int64] = []
        while tick <= endMillis {
            let date = Date(timeIntervalSince1970: Double(tick) / 1_000)
            let localMillis = tick + Int64(timeZone.secondsFromGMT(for: date)) * 1_000
            let localHour = Int64(floor(Double(localMillis) / Double(hour)))
            if localHour % Int64(stepHours) == 0 { ticks.append(tick) }
            tick += hour
        }
        return ticks
    }
}

/// Recovers meal changes from running daily totals.
public enum DayTotals {
    public static let carbs = 0
    public static let kcal = 5

    public struct Step: Equatable, Sendable {
        public let meal: [Double]?
        public let removed: [Double]?
        public let seen: [Double]

        public init(meal: [Double]?, removed: [Double]?, seen: [Double]) {
            self.meal = meal; self.removed = removed; self.seen = seen
        }
    }

    /// Totals are carbs, fiber, sugar, protein, fat and energy, in that order.
    public static func step(seen: [Double], now: [Double]) -> Step {
        let added = zip(now, seen).map { max(0, $0 - $1) }
        let removed = zip(now, seen).map { max(0, $1 - $0) }
        let meal: [Double]? = added[carbs] >= 1 || added[kcal] >= 20 ? added : nil
        return Step(meal: meal, removed: removed.contains { $0 > 0.05 } ? removed : nil,
                    seen: meal != nil ? now : zip(now, seen).map { min($0, $1) })
    }

    /// Takes decreases off the newest meals first, leaving nil for emptied meals.
    public static func takeOff(_ meals: [[Double]], removed: [Double]) -> [[Double]?] {
        var left = removed
        var result: [[Double]?] = []
        for meal in meals.reversed() {
            let after = meal.enumerated().map { i, amount in
                let remaining = amount - min(amount, left[i])
                left[i] -= amount - remaining
                return remaining
            }
            result.append(after[carbs] > 0.05 || after[kcal] > 1 ? after : nil)
        }
        return Array(result.reversed())
    }
}

/// One point of the ambulatory glucose profile.
public struct AgpPoint: Equatable, Sendable {
    public let minuteOfDay, p5, p25, p50, p75, p95: Int

    public init(minuteOfDay: Int, p5: Int, p25: Int, p50: Int, p75: Int, p95: Int) {
        self.minuteOfDay = minuteOfDay; self.p5 = p5; self.p25 = p25
        self.p50 = p50; self.p75 = p75; self.p95 = p95
    }
}

/// Glucose percentiles by time of day and the metrics for the same period.
public struct AgpReport: Equatable, Sendable {
    public let from, to: Date
    public let days, daysWithData, activePercent: Int
    public let summary: RangeSummary
    public let cvPercent: Int
    public let profile: [AgpPoint?]

    public init(from: Date, to: Date, days: Int, daysWithData: Int, activePercent: Int,
                summary: RangeSummary, cvPercent: Int, profile: [AgpPoint?]) {
        self.from = from; self.to = to; self.days = days; self.daysWithData = daysWithData
        self.activePercent = activePercent; self.summary = summary; self.cvPercent = cvPercent; self.profile = profile
    }
}

/// Pools readings by local clock time across the report period.
public enum Agp {
    public static let slotMinutes = 15

    public static func build(_ all: [Reading], now: Date, timeZone: TimeZone = .current, days: Int) -> AgpReport? {
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        let readings = all.filter { $0.at > start && $0.at <= now }.sorted { $0.at < $1.at }
        guard let summary = InsightEngine.summary(readings, now: now) else { return nil }
        let calendar = localCalendar(timeZone)
        var byMinute = Array(repeating: [Int](), count: 1440)
        var daysWithData: Set<Date> = []
        var filled: Set<Int64> = []
        for reading in readings {
            let time = calendar.dateComponents([.hour, .minute], from: reading.at)
            byMinute[(time.hour ?? 0) * 60 + (time.minute ?? 0)].append(reading.mgDl)
            daysWithData.insert(calendar.startOfDay(for: reading.at))
            let epochSecond = Int64(floor(reading.at.timeIntervalSince1970))
            filled.insert(epochSecond / Int64(slotMinutes * 60))
        }
        let profile: [AgpPoint?] = stride(from: 0, to: 1440, by: slotMinutes).map { center in
            let values = (-30...30).flatMap { byMinute[(center + $0 + 1440) % 1440] }.sorted()
            guard values.count >= 5 else { return nil }
            return AgpPoint(minuteOfDay: center, p5: percentile(values, q: 0.05), p25: percentile(values, q: 0.25),
                            p50: percentile(values, q: 0.5), p75: percentile(values, q: 0.75), p95: percentile(values, q: 0.95))
        }
        let slots = Double(days) * 1440 / Double(slotMinutes)
        let active = min(roundToInt(Double(filled.count) * 100 / slots), 100)
        return AgpReport(from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now),
                         days: days, daysWithData: daysWithData.count, activePercent: active, summary: summary,
                         cvPercent: InsightEngine.cvPercent(readings, now: now), profile: profile)
    }

    /// Finds a percentile by interpolating between sorted values.
    public static func percentile(_ sorted: [Int], q: Double) -> Int {
        let position = Double(sorted.count - 1) * q
        let low = sorted[Int(floor(position))]
        let high = sorted[Int(ceil(position))]
        return roundToInt(Double(low) + Double(high - low) * (position - floor(position)))
    }
}
