import Foundation

/// Finger-prick calibration, for a sensor connected to this iPhone: the same rules and limits as Android's Calibration.kt.
/// Readings that come from the Android phone are never adjusted here; that phone may already have done it.
public struct CalibrationPair: Equatable, Sendable {
    public let at: Date
    public let raw, meter: Int
    public let trend: TrendDirection
    public init(at: Date, raw: Int, meter: Int, trend: TrendDirection) { self.at = at; self.raw = raw; self.meter = meter; self.trend = trend }
}

/// Reading → slope × reading + intercept, within limits. A reading under 70 is never raised: a low is never hidden.
public struct Calibration: Codable, Equatable, Sendable {
    public let slope, intercept: Double
    public let pairsUsed: Int
    public init(slope: Double, intercept: Double, pairsUsed: Int) { self.slope = slope; self.intercept = intercept; self.pairsUsed = pairsUsed }

    public func apply(_ raw: Int) -> Int {
        // A saved fit outside the limits is no fit at all.
        guard (Calibrator.slopes).contains(slope), abs(intercept) <= Calibrator.interceptLimit else { return raw }
        let adjusted = min(max(roundToInt(slope * Double(raw) + intercept), 40), 500)
        return raw < Calibrator.low ? min(adjusted, raw) : adjusted
    }
    public func apply(_ r: Reading) -> Reading { Reading(at: r.at, mgDl: apply(r.mgDl), trend: r.trend) }
}

public enum Calibrator {
    public enum Skip: Equatable, Sendable { case changingFast, tooFarApart }
    public struct Result: Equatable, Sendable {
        public let calibration: Calibration?
        public let used: [CalibrationPair]
        public let skipped: [CalibrationPair]
        public let why: [Skip]
    }

    public static let low = 70, maxPairs = 4
    public static let maxAge: TimeInterval = 7 * 86_400
    public static let slopes = 0.8...1.25
    public static let interceptLimit = 20.0
    private static let minSpread = 40

    /// The newest 4 steady pricks of the last 7 days, newer ones weighing more.
    public static func fit(_ pairs: [CalibrationPair], now: Date) -> Result {
        let recent = pairs.filter { (0...maxAge).contains(now.timeIntervalSince($0.at)) }.sorted { $0.at > $1.at }
        func skip(_ p: CalibrationPair) -> Skip? {
            if p.trend == .fallingFast || p.trend == .risingFast { return .changingFast }
            return Double(abs(p.meter - p.raw)) > max(40, 0.4 * Double(p.meter)) ? .tooFarApart : nil
        }
        let skipped = recent.filter { skip($0) != nil }
        let used = Array(recent.filter { skip($0) == nil }.prefix(maxPairs))
        guard !used.isEmpty else { return Result(calibration: nil, used: [], skipped: skipped, why: skipped.compactMap(skip)) }

        let w = used.indices.map { 1 / Double($0 + 1) }, total = w.reduce(0, +) // newest first: 1, ½, ⅓, ¼
        func sum(_ f: (Int) -> Double) -> Double { used.indices.reduce(0) { $0 + w[$1] * f($1) } }
        let mx = sum { Double(used[$0].raw) } / total, my = sum { Double(used[$0].meter) } / total
        var slope = 1.0
        if used.count >= 2, used.map(\.raw).max()! - used.map(\.raw).min()! >= minSpread {
            let sxx = sum { pow(Double(used[$0].raw) - mx, 2) }
            let sxy = sum { (Double(used[$0].raw) - mx) * (Double(used[$0].meter) - my) }
            slope = min(max(sxy / sxx, slopes.lowerBound), slopes.upperBound)
        }
        let intercept = min(max(my - slope * mx, -interceptLimit), interceptLimit)
        return Result(calibration: Calibration(slope: slope, intercept: intercept, pairsUsed: used.count), used: used, skipped: skipped, why: skipped.compactMap(skip))
    }

    /// Each prick next to the raw sensor reading nearest it, within 5 minutes.
    public static func pairs(_ entries: [LogEntry], raw: [Reading]) -> [CalibrationPair] {
        entries.compactMap { e in
            guard e.kind == .fingerstick, let value = e.value, value > 0, let r = History.nearest(raw.filter { !$0.isPrick }, to: e.at, within: 5 * 60),
                  // A sensor sends no arrow: it's worked out from the readings up to then. Still none: not known to be steady.
                  let trend = Feed(source: .sensor, readings: raw.filter { $0.at <= r.at && $0.at > r.at.addingTimeInterval(-3600) }).trend(now: r.at).flatMap(TrendDirection.init(code:)) else { return nil }
            return CalibrationPair(at: e.at, raw: r.mgDl, meter: roundToInt(value), trend: trend)
        }
    }
}
