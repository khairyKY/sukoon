import Foundation

/// The local times of the fast, in seconds since midnight.
public struct FastingSettings: Codable, Equatable, Sendable {
    public var on: Bool
    public var suhoorEnds: Int
    public var iftar: Int

    public init(on: Bool = false, suhoorEnds: Int = 4 * 3600 + 20 * 60, iftar: Int = 17 * 3600 + 40 * 60) {
        self.on = on; self.suhoorEnds = suhoorEnds; self.iftar = iftar
    }
}

/// The modes that affect Home and the alarms right now.
public struct ActiveModes: Equatable, Sendable {
    public var workoutUntil: Date?
    public var lastWorkoutEnd: Date?
    public var nightWatch: Bool
    public var fasting: FastingSettings
    public var fastingNow: Bool
    public var sickSince: Date?
    public var mealWatchUntil: Date?

    public init(workoutUntil: Date? = nil, lastWorkoutEnd: Date? = nil, nightWatch: Bool = false,
                fasting: FastingSettings = FastingSettings(), fastingNow: Bool = false,
                sickSince: Date? = nil, mealWatchUntil: Date? = nil) {
        self.workoutUntil = workoutUntil; self.lastWorkoutEnd = lastWorkoutEnd; self.nightWatch = nightWatch
        self.fasting = fasting; self.fastingNow = fastingNow; self.sickSince = sickSince
        self.mealWatchUntil = mealWatchUntil
    }

    public var workingOut: Bool { workoutUntil != nil }
    public var lateLowWatch: Bool { lastWorkoutEnd != nil && workoutUntil == nil }
    public var sick: Bool { sickSince != nil }
    public var any: Bool { workingOut || lateLowWatch || fasting.on || sick || mealWatchUntil != nil }
}

/// Works out the current modes and their alarm settings.
public enum Modes {
    public static let WORKOUT_LOW = 100
    public static let NIGHT_LOW = 80
    public static let MEAL_WATCH_LOW = 90
    public static let LATE_LOW: TimeInterval = 24 * 3600
    public static let FAST_BREAK_LOW = 70
    public static let FAST_BREAK_HIGH = 300
    public static let FAST_RECHECK = 90
    public static let KETONES_EVERY: TimeInterval = 2 * 3600

    /// Each activity's start and end, using its logged duration in minutes.
    public static func workouts(_ events: [LogEntry]) -> [(start: Date, end: Date)] {
        events.filter { $0.kind == .activity }.map { entry in
            let seconds = ((entry.value ?? 0) * 60).rounded(.towardZero)
            return (start: entry.at, end: entry.at.addingTimeInterval(seconds))
        }
    }

    /// Seconds since local midnight, seconds dropped as Android does: how FastingSettings keeps its times.
    public static func secondOfDay(_ date: Date, timeZone: TimeZone = .current) -> Int {
        let c = localCalendar(timeZone).dateComponents([.hour, .minute], from: date)
        return c.hour! * 3600 + c.minute! * 60
    }

    public static func active(now: Date, zone: TimeZone = .current, manualWorkoutUntil: Date? = nil,
                              manualWorkoutStart: Date? = nil, events: [LogEntry],
                              fasting: FastingSettings = FastingSettings(), sickSince: Date? = nil) -> ActiveModes {
        var sessions = workouts(events)
        if let start = manualWorkoutStart, let end = manualWorkoutUntil { sessions.append((start, end)) }
        let workoutUntil = sessions.filter { $0.start <= now && now < $0.end }.map { $0.end }.max()
        let lastEnd = sessions.map { $0.end }.filter { $0 <= now && now.timeIntervalSince($0) < LATE_LOW }.max()
        let calendar = localCalendar(zone)
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let second = hour * 3600 + minute * 60 + calendar.component(.second, from: now)
        let fastingNow = fasting.on && second >= fasting.suhoorEnds && second < fasting.iftar
        return ActiveModes(workoutUntil: workoutUntil, lastWorkoutEnd: lastEnd,
                           nightWatch: workoutUntil == nil && lastEnd != nil && (hour >= 22 || hour < 7),
                           fasting: fasting, fastingNow: fastingNow, sickSince: sickSince)
    }

    public static func alarmSettings(_ base: AlarmSettings, _ m: ActiveModes) -> AlarmSettings {
        var settings = base
        let lowLine: Int?
        if m.workingOut { lowLine = WORKOUT_LOW }
        else if m.mealWatchUntil != nil { lowLine = MEAL_WATCH_LOW }
        else if m.nightWatch { lowLine = NIGHT_LOW }
        else { lowLine = nil }
        if let lowLine {
            settings.lowEnabled = true
            settings.low = max(settings.low, lowLine)
            settings.goingLowEnabled = true
        }
        if m.sick { settings.highSnoozeMinutes = min(settings.highSnoozeMinutes, 60) }
        return settings
    }

    /// The most the meal after a workout can be cut by, and a cut as stored: whole 5% steps.
    public static func afterWorkoutCut(_ percent: Int) -> Int { min(max(roundToInt(Double(percent) / 5) * 5, 0), 75) }

    /// How today's modes change a dose suggestion for a meal at `mealAt` (nil: a correction only), or nil when they don't.
    public static func doseChange(_ m: ActiveModes, now: Date, mealAt: Date?, zone: TimeZone = .current, afterWorkoutCutPercent: Int) -> DoseChange? {
        let cut = afterWorkoutCut(afterWorkoutCutPercent), after: TimeInterval = 2 * 3600
        let correction = m.workingOut || (m.lastWorkoutEnd.map { now.timeIntervalSince($0) <= after } ?? false) ? 0.5 : 1
        if let mealAt, let end = m.lastWorkoutEnd, mealAt >= end, mealAt.timeIntervalSince(end) <= after, cut > 0 {
            return DoseChange(.afterWorkout, mealFactor: 1 - Double(cut) / 100, correctionFactor: correction)
        }
        if let mealAt, m.fasting.on {
            let c = localCalendar(zone).dateComponents([.hour, .minute, .second], from: mealAt)
            let t = c.hour! * 3600 + c.minute! * 60 + c.second!, ends = m.fasting.suhoorEnds
            let start = (ends - 3 * 3600 + 86_400) % 86_400 // the window can start before midnight
            if start < ends ? (start..<ends).contains(t) : t >= start || t < ends { return DoseChange(.suhoor, mealFactor: 1 - 30.0 / 100) }
        }
        return correction < 1 ? DoseChange(.inWorkout, correctionFactor: correction) : nil
    }

    /// The watch after a smaller meal, on until `until` unless 10 g or more were logged after it started.
    public static func mealWatch(until: Date?, start: Date?, events: [LogEntry], now: Date) -> Date? {
        guard let until, until > now else { return nil }
        guard let start else { return until }
        return events.contains { $0.kind == .carb && ($0.value ?? 0) >= 10 && $0.at > start } ? nil : until
    }

    public enum BeforeWorkout: Equatable, Sendable { case carbsAndWait, smallCarbs, ketonesFirst }

    /// The pre-workout step for a reading and its trend.
    public static func beforeWorkout(_ mgDl: Int?, trend: TrendDirection? = nil) -> BeforeWorkout? {
        guard let mgDl else { return nil }
        let falling = trend == .falling || trend == .fallingFast
        if mgDl < 90 { return .carbsAndWait }
        if mgDl < 126 { return falling ? .carbsAndWait : .smallCarbs }
        if mgDl > 270 { return .ketonesFirst }
        return mgDl < 180 && falling ? .smallCarbs : nil
    }

    public enum KetoneBand: Equatable, Sendable { case normal, raised, moderate, high, danger }

    /// The band of a blood ketone reading in mmol/L.
    public static func ketoneBand(_ mmol: Double) -> KetoneBand {
        if mmol < 0.6 { return .normal }
        if mmol < 1.0 { return .raised }
        if mmol < 1.5 { return .moderate }
        if mmol < 3.0 { return .high }
        return .danger
    }
}

/// Fajr and Maghrib from the sun's position.
public enum PrayerTimes {
    public enum Method: String, Codable, CaseIterable, Sendable {
        case egypt = "EGYPT", mwl = "MWL", ummAlQura = "UMM_AL_QURA"

        public var fajrAngle: Double {
            switch self {
            case .egypt: return 19.5
            case .mwl: return 18.0
            case .ummAlQura: return 18.5
            }
        }
    }

    public struct Day: Equatable, Sendable {
        public let fajr: Date
        public let maghrib: Date

        public init(fajr: Date, maghrib: Date) { self.fajr = fajr; self.maghrib = maghrib }
    }

    public enum City: String, Codable, CaseIterable, Sendable {
        case cairo = "CAIRO", alexandria = "ALEXANDRIA", tanta = "TANTA"

        private var coordinates: (Double, Double) {
            switch self {
            case .cairo: return (30.0444, 31.2357)
            case .alexandria: return (31.2001, 29.9187)
            case .tanta: return (30.7865, 31.0004)
            }
        }

        public var lat: Double { coordinates.0 }
        public var lng: Double { coordinates.1 }
    }

    public static let MOVE_KM = 10.0

    /// The closest named city within 25 km.
    public static func nearest(lat: Double, lng: Double) -> City? {
        let distances = City.allCases.map { (city: $0, distance: km(lat, lng, $0.lat, $0.lng)) }
        guard let closest = distances.min(by: { $0.distance < $1.distance }), closest.distance <= 25 else { return nil }
        return closest.city
    }

    public static func moved(fromLat: Double, fromLng: Double, lat: Double, lng: Double) -> Bool {
        km(fromLat, fromLng, lat, lng) > MOVE_KM
    }

    /// The first available name from a geocoded place.
    public static func placeName(_ locality: String?, _ subAdminArea: String?, _ adminArea: String?) -> String? {
        [locality, subAdminArea, adminArea].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    /// Great-circle distance in kilometres.
    public static func km(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let lat = sin(rad(lat2 - lat1) / 2)
        let lng = sin(rad(lng2 - lng1) / 2)
        let a = lat * lat + cos(rad(lat1)) * cos(rad(lat2)) * lng * lng
        return 6371 * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    /// Uses the given civil year, month and day. Returns nil if either prayer time is unavailable.
    public static func of(_ date: DateComponents, lat: Double, lng: Double, method: Method = .egypt) -> Day? {
        guard let year = date.year, let month = date.month, let day = date.day else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let civil = DateComponents(year: year, month: month, day: day)
        guard civil.isValidDate(in: utc), let midnight = utc.date(from: civil) else { return nil }
        let jd = midnight.timeIntervalSince1970 / 86400 + 2440587.5
        let (decl, eqt) = sun(jd + 0.5 - lng / 360)
        let noon = 12 - lng / 15 - eqt
        func span(_ angle: Double) -> Double? {
            let numerator = -sin(rad(angle)) - sin(rad(lat)) * sin(rad(decl))
            let x = numerator / (cos(rad(lat)) * cos(rad(decl)))
            return (-1.0...1.0).contains(x) ? deg(acos(x)) / 15 : nil
        }
        guard let dawn = span(method.fajrAngle), let dusk = span(0.833) else { return nil }
        let fajr = midnight.addingTimeInterval(floor((noon - dawn) * 3600 + 0.5))
        let maghrib = midnight.addingTimeInterval(floor((noon + dusk) * 3600 + 0.5))
        return Day(fajr: fajr, maghrib: maghrib)
    }

    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
    private static func deg(_ r: Double) -> Double { r * 180 / .pi }
    private static func fix(_ a: Double, _ b: Double) -> Double {
        let wrapped = a - b * floor(a / b)
        return wrapped < 0 ? wrapped + b : wrapped
    }

    private static func sun(_ jd: Double) -> (Double, Double) {
        let d = jd - 2451545.0
        let g = fix(357.529 + 0.98560028 * d, 360)
        let q = fix(280.459 + 0.98564736 * d, 360)
        let l = fix(q + 1.915 * sin(rad(g)) + 0.020 * sin(rad(2 * g)), 360)
        let e = 23.439 - 0.00000036 * d
        let ra = fix(deg(atan2(cos(rad(e)) * sin(rad(l)), cos(rad(l)))) / 15, 24)
        let eqt = q / 15 - ra
        return (deg(asin(sin(rad(e)) * sin(rad(l)))), eqt - 24 * floor(eqt / 24 + 0.5))
    }
}

public enum Sex: String, Codable, CaseIterable, Sendable {
    case female = "FEMALE", male = "MALE"
}

/// The profile fields used for nutrition goals.
public struct Profile: Codable, Equatable, Sendable {
    public var weightKg: Double?
    public var heightCm: Int?
    public var ageYears: Int?
    public var sex: Sex?

    public init(weightKg: Double? = nil, heightCm: Int? = nil, ageYears: Int? = nil, sex: Sex? = nil) {
        self.weightKg = weightKg; self.heightCm = heightCm; self.ageYears = ageYears; self.sex = sex
    }
}

public enum GoalKind: String, Codable, CaseIterable, Sendable {
    case none = "NONE", maintain = "MAINTAIN", bulk = "BULK", cut = "CUT"
}

public enum DayOfWeek: String, Codable, CaseIterable, Sendable {
    case monday = "MONDAY", tuesday = "TUESDAY", wednesday = "WEDNESDAY", thursday = "THURSDAY"
    case friday = "FRIDAY", saturday = "SATURDAY", sunday = "SUNDAY"
}

/// The chosen goal and optional overrides for its defaults.
public struct GoalSettings: Codable, Equatable, Sendable {
    public var kind: GoalKind
    public var proteinPerKg: Double?
    public var change: Int?
    public var maintenance: Int?
    public var gymDays: Set<DayOfWeek>

    public init(kind: GoalKind = .none, proteinPerKg: Double? = nil, change: Int? = nil,
                maintenance: Int? = nil, gymDays: Set<DayOfWeek> = []) {
        self.kind = kind; self.proteinPerKg = proteinPerKg; self.change = change
        self.maintenance = maintenance; self.gymDays = gymDays
    }
}

/// The change in weight per week and the span of the weigh-ins.
public struct WeightTrend: Equatable, Sendable {
    public let kgPerWeek: Double
    public let days: Int

    public init(kgPerWeek: Double, days: Int) { self.kgPerWeek = kgPerWeek; self.days = days }
}

public enum Pace: Equatable, Sendable { case slow, onTrack, fast }

/// Daily energy and protein targets.
public struct GoalTargets: Equatable, Sendable {
    public let kcal: Int?
    public let maintenance: Int?
    public let estimated: Bool
    public let proteinGrams: Int?
    public let proteinPerMeal: ClosedRange<Int>?
    public let proteinPerKg: Double
    public let change: Int

    public init(kcal: Int?, maintenance: Int?, estimated: Bool, proteinGrams: Int?,
                proteinPerMeal: ClosedRange<Int>?, proteinPerKg: Double, change: Int) {
        self.kcal = kcal; self.maintenance = maintenance; self.estimated = estimated
        self.proteinGrams = proteinGrams; self.proteinPerMeal = proteinPerMeal
        self.proteinPerKg = proteinPerKg; self.change = change
    }
}

/// Nutrition goal defaults, targets and weight trends.
public enum Goals {
    public static let GYM_SHIFT = 200

    public static func proteinChoices(_ kind: GoalKind) -> [Double] {
        switch kind {
        case .bulk: return [1.6, 1.8, 2.0, 2.2]
        case .cut: return [2.0, 2.2, 2.4, 2.6]
        default: return [1.4, 1.6, 1.8, 2.0]
        }
    }

    public static func defaultProtein(_ kind: GoalKind) -> Double {
        switch kind {
        case .bulk: return 2.0
        case .cut: return 2.2
        default: return 1.6
        }
    }

    public static func changeChoices(_ kind: GoalKind) -> [Int] {
        switch kind {
        case .bulk: return [200, 250, 300]
        case .cut: return [-300, -400, -500]
        default: return []
        }
    }

    public static func defaultChange(_ kind: GoalKind) -> Int {
        switch kind {
        case .bulk: return 250
        case .cut: return -400
        default: return 0
        }
    }

    /// The target rate in kg per week, or nil for a goal with no weight change.
    public static func weeklyRate(_ kind: GoalKind, weightKg: Double?) -> ClosedRange<Double>? {
        guard let w = weightKg, w.isFinite, w >= 0 else { return nil }
        switch kind {
        case .bulk: return (w * 0.0025)...(w * 0.005)
        case .cut: return (w * 0.005)...(w * 0.01)
        default: return nil
        }
    }

    /// Least-squares slope over the last 28 days, with at least three weigh-ins over ten days.
    public static func trend(_ weighIns: [(Date, Double)], now: Date) -> WeightTrend? {
        let cutoff = now.addingTimeInterval(-28 * 86400)
        let recent = weighIns.filter { $0.0 > cutoff && $0.0 <= now }.sorted { $0.0 < $1.0 }
        guard recent.count >= 3, let start = recent.first?.0 else { return nil }
        let x = recent.map { floor($0.0.timeIntervalSince(start) / 60) / 1440 }
        guard let days = x.last, days >= 10 else { return nil }
        let y = recent.map { $0.1 }
        let count = Double(recent.count)
        let mx = x.reduce(0, +) / count
        let my = y.reduce(0, +) / count
        let numerator = x.indices.reduce(0.0) { $0 + (x[$1] - mx) * (y[$1] - my) }
        let denominator = x.reduce(0.0) { $0 + ($1 - mx) * ($1 - mx) }
        return WeightTrend(kgPerWeek: numerator / denominator * 7, days: Int(floor(days + 0.5)))
    }

    public static func pace(_ kind: GoalKind, weightKg: Double?, _ t: WeightTrend) -> Pace? {
        guard let rate = weeklyRate(kind, weightKg: weightKg) else { return nil }
        let toward = kind == .cut ? -t.kgPerWeek : t.kgPerWeek
        if toward < rate.lowerBound { return .slow }
        if toward > rate.upperBound { return .fast }
        return .onTrack
    }

    /// Moves 200 kcal to each gym day, offset by the rest days.
    public static func dayKcal(_ kcal: Int, _ s: GoalSettings, gym: Bool) -> Int {
        let n = s.gymDays.count
        guard n != 0, n != 7 else { return kcal }
        if gym { return kcal + GYM_SHIFT }
        let rest = GYM_SHIFT * n / (7 - n)
        return kcal - Int(floor(Double(rest) / 10 + 0.5)) * 10
    }

    /// Estimated maintenance using Mifflin–St Jeor and moderate activity.
    public static func maintenance(_ p: Profile) -> Int? {
        guard let w = p.weightKg, let h = p.heightCm, let a = p.ageYears, let sex = p.sex else { return nil }
        let rest = 10 * w + 6.25 * Double(h) - 5 * Double(a) + (sex == .male ? 5 : -161)
        return Int(floor(rest * 1.55 / 10 + 0.5)) * 10
    }

    public static func targets(_ p: Profile, _ s: GoalSettings) -> GoalTargets? {
        guard s.kind != .none else { return nil }
        let estimate = maintenance(p)
        let m = s.maintenance ?? estimate
        let perKg = s.proteinPerKg.flatMap { proteinChoices(s.kind).contains($0) ? $0 : nil } ?? defaultProtein(s.kind)
        let change = s.change.flatMap { changeChoices(s.kind).contains($0) ? $0 : nil } ?? defaultChange(s.kind)
        let proteinPerMeal = p.weightKg.flatMap { w -> ClosedRange<Int>? in
            let lower = Int(floor(w * 0.4 + 0.5)), upper = Int(floor(w * 0.5 + 0.5))
            return lower <= upper ? lower...upper : nil
        }
        return GoalTargets(kcal: m.map { $0 + change }, maintenance: m, estimated: s.maintenance == nil && estimate != nil,
                           proteinGrams: p.weightKg.map { Int(floor($0 * perKg + 0.5)) },
                           proteinPerMeal: proteinPerMeal, proteinPerKg: perKg, change: change)
    }
}

/// Collects the values for the last workout's ledger row.
public enum GymLog {
    public struct Meal: Equatable, Sendable {
        public let at: Date
        public let note: String?
        public let grams: Int?

        public init(at: Date, note: String?, grams: Int?) {
            self.at = at; self.note = note; self.grams = grams
        }
    }

    public struct Rapid: Equatable, Sendable {
        public let at: Date
        public let units: Double

        public init(at: Date, units: Double) { self.at = at; self.units = units }
    }

    public struct Line: Equatable, Sendable {
        public let at: Date
        public let session: String?
        public let minutes: Int
        public let meal: Meal?
        public let rapid: Rapid?
        public let before: Int?
        public let after: Int?
        public let twoHoursAfter: Int?

        public init(at: Date, session: String?, minutes: Int, meal: Meal?, rapid: Rapid?,
                    before: Int?, after: Int?, twoHoursAfter: Int?) {
            self.at = at; self.session = session; self.minutes = minutes; self.meal = meal; self.rapid = rapid
            self.before = before; self.after = after; self.twoHoursAfter = twoHoursAfter
        }
    }

    /// Finds the latest activity, nearby glucose and preceding meal and rapid insulin.
    public static func line(_ events: [LogEntry], glucose: [Reading]) -> Line? {
        guard let workout = events.filter({ $0.kind == .activity }).max(by: { $0.at < $1.at }) else { return nil }
        let start = workout.at
        let minutes = Int(workout.value ?? 0)
        let end = start.addingTimeInterval(Double(minutes) * 60)
        let cutoff = start.addingTimeInterval(-6 * 3600)
        func before(_ kind: LogEntry.Kind) -> LogEntry? {
            events.filter { $0.kind == kind && $0.at <= start && $0.at > cutoff }.max { $0.at < $1.at }
        }
        func at(_ t: Date) -> Int? {
            let nearest = glucose.min { abs($0.at.timeIntervalSince(t)) < abs($1.at.timeIntervalSince(t)) }
            guard let nearest, abs(nearest.at.timeIntervalSince(t)) <= 15 * 60 else { return nil }
            return nearest.mgDl
        }
        func nonBlank(_ note: String?) -> String? {
            guard let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return note
        }
        let session = nonBlank(workout.note)?.lowercased()
        let meal = before(.carb).map { entry in
            let note = nonBlank(entry.note)
            let grams = note == nil ? entry.value.map { Int($0.rounded(.toNearestOrAwayFromZero)) } : nil
            return Meal(at: entry.at, note: note, grams: grams)
        }
        let rapid = before(.insulin).map { Rapid(at: $0.at, units: $0.value ?? 0) }
        return Line(at: start, session: session, minutes: minutes, meal: meal, rapid: rapid,
                    before: at(start), after: at(end), twoHoursAfter: at(end.addingTimeInterval(2 * 3600)))
    }
}

/// Dates and resource keys for a meal-watch check-in.
public enum MealWatchCheck {
    public struct Check: Equatable, Sendable {
        public let mgDl: Int
        public let trend: Int?
        public let text: String
        public var title: String { "meal_watch_check_title" }

        public init(mgDl: Int, trend: Int?, text: String) {
            self.mgDl = mgDl; self.trend = trend; self.text = text
        }
    }

    public static let channel = "meal_watch"
    public static let channelLabel = "meal_watch_channel"

    public static func schedule(from: Date) -> [Date] {
        [30, 60].map { from.addingTimeInterval(Double($0 * 60)) }
    }

    public static func check(_ modes: ActiveModes, latest: Reading?) -> Check? {
        guard modes.mealWatchUntil != nil, let latest else { return nil }
        let falling = latest.trend == TrendDirection.falling.code || latest.trend == TrendDirection.fallingFast.code
        let text = falling || latest.mgDl < 100 ? "meal_watch_check_falling" : "meal_watch_check_fine"
        return Check(mgDl: latest.mgDl, trend: latest.trend, text: text)
    }
}
