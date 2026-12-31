import Foundation

struct Reading: Equatable {
    var at: Date
    var value: Int
    var trend: Int? // -2…2, as the sensor phone sends it

    private static let trends = ["DoubleDown": -2, "FortyFiveDown": -1, "Flat": 0, "FortyFiveUp": 1, "DoubleUp": 2]

    /// The Widget link's answer (Nightscout's format), oldest first; nil when it isn't one.
    static func parse(_ data: Data) -> [Reading]? {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            guard let ms = row["date"] as? Double, let value = row["sgv"] as? Int, (20...600).contains(value) else { return nil }
            return Reading(at: Date(timeIntervalSince1970: ms / 1000), value: value, trend: (row["direction"] as? String).flatMap { trends[$0] })
        }.sorted { $0.at < $1.at }
    }
}

enum Level { case veryLow, low, inRange, high }

/// Everything a widget shows, worked out as on Android (WidgetModel.kt).
struct Glucose {
    static let staleAfter: TimeInterval = 10 * 60
    static let graphHours = 3

    let latest: Reading
    /// Older than 10 minutes: greyed out, dashes for the number, never shown as current.
    let stale: Bool
    /// Change over the last ~5 minutes.
    let delta: Int?
    /// Percent of today's readings from 70 to 180.
    let inRangeToday: Int?
    let graph: [Reading]
    let now: Date

    init?(_ readings: [Reading], now: Date, calendar: Calendar = .current) {
        guard let latest = readings.last else { return nil }
        self.latest = latest
        self.now = now
        stale = !(-60...Self.staleAfter).contains(now.timeIntervalSince(latest.at)) // a time ahead of the phone's clock proves nothing either
        let before = readings.filter { (180..<480).contains(latest.at.timeIntervalSince($0.at)) }
        delta = before.min { abs(latest.at.timeIntervalSince($0.at) - 300) < abs(latest.at.timeIntervalSince($1.at) - 300) }.map { latest.value - $0.value }
        let today = readings.filter { $0.at >= calendar.startOfDay(for: now) && $0.at <= now }
        inRangeToday = today.isEmpty ? nil : Int((100 * Double(today.filter { (70...180).contains($0.value) }.count) / Double(today.count)).rounded())
        graph = readings.filter { $0.at >= now.addingTimeInterval(-Double(Self.graphHours) * 3600) }
    }

    /// nil when stale: an old number has no level.
    var level: Level? {
        if stale { return nil }
        if latest.value < 55 { return .veryLow }
        if latest.value < 70 { return .low }
        return latest.value > 180 ? .high : .inRange
    }

    /// When to draw: now, and the moment this reading turns old. That second one needs no refresh,
    /// so the number goes away on time even if iOS never lets the widget fetch again.
    static func moments(_ readings: [Reading], now: Date) -> [Date] {
        guard let turnsOld = readings.last?.at.addingTimeInterval(staleAfter + 1), turnsOld > now else { return [now] }
        return [now, turnsOld]
    }
}

/// The Android app's own widget words (values, values-ar-rEG).
struct Words {
    let ar: Bool
    init(_ lang: String) { ar = lang.hasPrefix("ar") }

    private func pick(_ en: String, _ arabic: String) -> String { ar ? arabic : en }

    func state(_ level: Level?) -> String {
        switch level {
        case .veryLow: pick("Very low", "واطي جدًا")
        case .low: pick("Low", "واطي")
        case .inRange: pick("In range", "في المعدل")
        case .high: pick("High", "عالي")
        case nil: pick("No signal", "مفيش إشارة")
        }
    }
    func last(_ value: Int) -> String { pick("last \(value)", "آخر قراية \(value)") }
    func today(_ percent: Int) -> String { pick("In range today \(percent)%", "في المدى النهارده \(percent)%") }
    func trend(_ trend: Int) -> String {
        [pick("falling fast", "نازل بسرعة"), pick("falling", "نازل"), pick("steady", "ثابت"), pick("rising", "طالع"), pick("rising fast", "طالع بسرعة")][trend + 2]
    }
    var inRange: String { pick("in range", "في المعدل") }
    var hours: String { pick("last 3 h", "آخر 3 ساعات") }
    var unit: String { pick("mg/dL", "ملغم/دل") }
    var fastCarbs: String { pick("Take 15 g fast carbs", "خد 15 جم نشويات سريعة") }
    var noReadings: String { pick("No readings yet", "لسه مفيش قرايات") }
    var openApp: String { pick("Open Sukoon once to start this widget", "افتح سكون مرة علشان الويدجت يشتغل") }
    var offline: String { pick("Offline", "مفيش نت") }
    var noFolder: String { pick("This install can't share readings with widgets", "النسخة دي مش قادرة توصّل القرايات للويدجت") }
}
