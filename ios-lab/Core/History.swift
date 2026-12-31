import Foundation

/// Looking back over readings: what the graphs, the logbook and Trends say about them.
public enum History {
    /// About `count` points for a graph. A stretch with a low keeps its lowest number and one with a high its highest,
    /// so neither can disappear from a long graph.
    public static func thinned(_ readings: [Reading], to count: Int, top: Int = 180) -> [Reading] {
        guard readings.count > count, count > 0, let first = readings.first, let last = readings.last else { return readings }
        let step = max(last.at.timeIntervalSince(first.at) / Double(count), 1)
        let groups = Dictionary(grouping: readings.dropLast()) { Int($0.at.timeIntervalSince(first.at) / step) }
        return groups.sorted { $0.key < $1.key }.map { _, part in
            let lowest = part.min { $0.mgDl < $1.mgDl }!, highest = part.max { $0.mgDl < $1.mgDl }!
            return lowest.mgDl < 70 ? lowest : highest.mgDl > top ? highest : part[part.count / 2]
        } + [last]
    }

    /// Stretches without a hole of `gap` seconds: a line is never drawn across missing readings.
    public static func stretches(_ readings: [Reading], gap: TimeInterval) -> [[Reading]] {
        readings.reduce(into: []) { out, r in
            if let last = out.last?.last, r.at.timeIntervalSince(last.at) <= gap { out[out.count - 1].append(r) } else { out.append([r]) }
        }
    }

    /// Times under 70. One low ends after 15 minutes back at 70 or over, so hovering around the line counts once.
    public static func lows(_ readings: [Reading]) -> Int {
        var count = 0
        var lastLow: Date?
        for r in readings where r.mgDl < 70 {
            if lastLow.map({ r.at.timeIntervalSince($0) > 15 * 60 }) ?? true { count += 1 }
            lastLow = r.at
        }
        return count
    }

    public static func nearest(_ readings: [Reading], to at: Date, within: TimeInterval) -> Reading? {
        readings.filter { $0.trend != Reading.fingerPrick && abs($0.at.timeIntervalSince(at)) <= within }
            .min { abs($0.at.timeIntervalSince(at)) < abs($1.at.timeIntervalSince(at)) }
    }

    /// What a meal did: where it started, the highest within 3 hours, and when it was back within 20 of the start.
    public static func afterMeal(_ readings: [Reading], at: Date) -> (start: Int, peak: Int, backBy: Date?)? {
        guard let start = nearest(readings, to: at, within: 10 * 60) else { return nil }
        let after = readings.filter { $0.at > at && $0.at <= at.addingTimeInterval(5 * 3600) && $0.trend != Reading.fingerPrick }
        guard let peak = after.filter({ $0.at <= at.addingTimeInterval(3 * 3600) }).max(by: { $0.mgDl < $1.mgDl }), peak.mgDl > start.mgDl else { return nil }
        let back = peak.mgDl > start.mgDl + 20 ? after.first { $0.at > peak.at && $0.mgDl <= start.mgDl + 20 }?.at : nil
        return (start.mgDl, peak.mgDl, back)
    }
}
