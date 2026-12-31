import Foundation

/// Where the readings on screen come from.
public enum Source: String, Codable, CaseIterable, Sendable {
    case sensor, cloud, sample, fakeSensor

    /// Only a real sensor on this phone may sound a real alarm. The Android phone alarms for its own.
    public var soundsRealAlarms: Bool { self == .sensor }
    /// Made-up readings: labelled on every screen, never uploaded, kept in a logbook of their own.
    public var isMadeUp: Bool { self == .sample || self == .fakeSensor }
    /// Followers get what this phone's own sensor measured, and nothing else.
    public var uploads: Bool { self == .sensor }
    /// Each account has its own: someone else signing in never sees your doses as theirs. Nil when nobody is signed in.
    public func logbookName(user: UUID?) -> String? { isMadeUp ? "logbook-sample.json" : user.map { "logbook-\($0.uuidString.lowercased()).json" } }
}

/// The readings on screen together with where they came from, so neither is ever used without the other.
public struct Feed: Sendable {
    public static let freshFor: TimeInterval = 10 * 60

    public let source: Source
    public let readings: [Reading]

    public init(source: Source, readings: [Reading]) {
        self.source = source; self.readings = readings.sorted { $0.at < $1.at }
    }

    public func isFresh(now: Date) -> Bool {
        guard let last = readings.last else { return false }
        // A reading from the future means a wrong clock, not a fresh number.
        return (-120...Self.freshFor).contains(now.timeIntervalSince(last.at))
    }

    /// The arrow: what the sending phone said, or worked out here the way Android does. Nil for a finger-prick or an old reading.
    public func trend(now: Date) -> Int? {
        guard isFresh(now: now), let last = readings.last, last.trend != Reading.fingerPrick else { return nil }
        if let sent = last.trend { return min(max(sent, -2), 2) }
        let target = last.at.addingTimeInterval(-15 * 60)
        guard let before = readings.dropLast().min(by: { abs($0.at.timeIntervalSince(target)) < abs($1.at.timeIntervalSince(target)) }) else { return nil }
        let minutes = last.at.timeIntervalSince(before.at) / 60
        guard minutes > 0, minutes <= 30 else { return nil }
        let rate = Double(last.mgDl - before.mgDl) / minutes
        return rate < -2 ? -2 : rate < -1 ? -1 : rate <= 1 ? 0 : rate <= 2 ? 1 : 2
    }

    /// The number a dose may be worked out from: real, and fresh. Nil otherwise.
    public func forDosing(now: Date) -> Reading? { !source.isMadeUp && isFresh(now: now) ? readings.last : nil }
}

/// A day of made-up readings, one a minute, the same every time: a calm morning, a high after lunch, a low at night.
public enum SampleData {
    public static func day(endingAt end: Date) -> Feed {
        Feed(source: .sample, readings: (0..<1440).map { i in
            let minutesAgo = Double(1439 - i)
            func bump(_ centre: Double, _ width: Double, _ height: Double) -> Double {
                height * exp(-pow((minutesAgo - centre) / width, 2))
            }
            let v = 118 + bump(1200, 70, 60) + bump(840, 60, 92) - bump(500, 45, 62) + bump(150, 55, 48) + 4 * sin(minutesAgo / 17)
            return Reading(at: end.addingTimeInterval(-minutesAgo * 60), mgDl: Int(v.rounded()))
        })
    }
}

/// How a stretch of readings went. Low under 70, high over the top of the range.
public struct Summary: Equatable, Sendable {
    public let low, inRange, high: Double
    public let average: Int

    public init?(_ readings: [Reading], top: Int = 180) {
        guard !readings.isEmpty else { return nil }
        let n = Double(readings.count)
        low = Double(readings.filter { $0.mgDl < 70 }.count) / n
        high = Double(readings.filter { $0.mgDl > top }.count) / n
        inRange = 1 - low - high
        average = Int((Double(readings.reduce(0) { $0 + $1.mgDl }) / n).rounded())
    }
}

/// Your own readings from the Android phone's existing cloud feed. Reading only: this type can make nothing but GET requests.
public enum CloudFeed {
    public static let page = 1000

    public static func request(base: URL, publicKey: String, token: String, user: UUID, since: Date, offset: Int = 0) -> URLRequest {
        var parts = URLComponents(url: base.appendingPathComponent("rest/v1/readings"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [
            .init(name: "user_id", value: "eq.\(user.uuidString.lowercased())"),
            .init(name: "ts", value: "gte.\(ISO8601DateFormatter().string(from: since))"),
            .init(name: "order", value: "ts.asc"), .init(name: "select", value: "ts,mg_dl,trend"),
            .init(name: "limit", value: String(page)), .init(name: "offset", value: String(offset)),
        ]
        var request = URLRequest(url: parts.url!)
        request.httpMethod = "GET"
        request.setValue(publicKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Throws if any row is unreadable, rather than showing a gap as if nothing was measured.
    public static func parse(_ data: Data) throws -> [Reading] {
        struct Row: Decodable { let ts: String; let mg_dl: Int; let trend: Int? }
        return try JSONDecoder().decode([Row].self, from: data).map { row in
            guard let at = date(row.ts), (20...600).contains(row.mg_dl) else { throw URLError(.cannotParseResponse) }
            return Reading(at: at, mgDl: row.mg_dl, trend: row.trend)
        }
    }

    public static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: text) { return d }
        // Postgres gives up to six decimals; the formatter wants three or none, and a reading is a minute long.
        return plain.date(from: text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression))
    }
}
