import Foundation

/// The codes and links used to invite a follower.
public enum InviteCode {
    public static let length = 8
    public static let alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    public static let joinPage = "https://khairyky.github.io/sukoon/join.html"

    private static let query = try! NSRegularExpression(pattern: "[?&]c=([A-Za-z0-9-]+)")
    private static let whole = try! NSRegularExpression(
        pattern: "(?<![A-Za-z0-9])([A-Za-z0-9]{4})-?([A-Za-z0-9]{4})(?![A-Za-z0-9])"
    )

    public static func format(_ code: String) -> String {
        let units = Array(code.utf16)
        return stride(from: 0, to: units.count, by: 4).map { start in
            String(decoding: units[start..<min(start + 4, units.count)], as: UTF16.self)
        }.joined(separator: "-")
    }

    public static func link(_ code: String) -> String { "\(joinPage)?c=\(code)" }

    public static func normalize(_ typed: String) -> String {
        let allowed = typed.uppercased().utf8.filter { alphabet.utf8.contains($0) }
        return String(decoding: allowed.prefix(length), as: UTF8.self)
    }

    public static func find(_ text: String) -> String? {
        let input = text as NSString
        let range = NSRange(location: 0, length: input.length)
        if let match = query.firstMatch(in: text, range: range) {
            let code = normalize(input.substring(with: match.range(at: 1)))
            if code.count == length { return code }
        }
        for match in whole.matches(in: text, range: range) {
            let first = input.substring(with: match.range(at: 1))
            let second = input.substring(with: match.range(at: 2))
            let code = (first + second).uppercased()
            if code.allSatisfy({ alphabet.contains($0) }) { return code }
        }
        return nil
    }
}

public enum LluProblem: String, Equatable, Sendable {
    case wrongLogin = "WRONG_LOGIN", acceptTerms = "ACCEPT_TERMS"
    case unreachable = "UNREACHABLE", other = "OTHER"
}

public struct LluException: Error, Equatable, Sendable {
    public let problem: LluProblem
    public let statusCode: Int?

    public init(problem: LluProblem, statusCode: Int? = nil) {
        self.problem = problem
        self.statusCode = statusCode
    }
}

/// Request and response rules for Abbott's follow service.
public enum LibreLinkUp {
    public static let idPrefix = "llu:"
    public static let host = "https://api.libreview.io"
    public static let appVersion = "4.16.0"

    public struct Account: Equatable, Sendable {
        public let email: String
        public let token: String
        public let expiresAtSeconds: Int64
        /// The hash sent in the Account-Id header.
        public let accountId: String
        public let host: String

        public init(email: String, token: String, expiresAtSeconds: Int64, accountId: String, host: String = LibreLinkUp.host) {
            self.email = email
            self.token = token
            self.expiresAtSeconds = expiresAtSeconds
            self.accountId = accountId
            self.host = host
        }

        public init(email: String, token: String, expiresAtSeconds: Int64, userId: String, host: String = LibreLinkUp.host) {
            self.init(email: linkTrim(email), token: token, expiresAtSeconds: expiresAtSeconds,
                      accountId: LibreLinkUp.sha256(userId), host: host)
        }

        public func needsRenewal(now: Date) -> Bool {
            Double(expiresAtSeconds) - 60 < floor(now.timeIntervalSince1970)
        }
    }

    public struct Connection: Equatable, Sendable {
        public let patientId: String
        public let name: String
        public let latest: Reading?

        public init(patientId: String, name: String, latest: Reading?) {
            self.patientId = patientId
            self.name = name
            self.latest = latest
        }
    }

    public enum Login: Equatable, Sendable {
        case ok(token: String, expiresAtSeconds: Int64, userId: String)
        case redirect(region: String)
        case refused(problem: LluProblem)
    }

    public static func owns(_ id: String) -> Bool { id.hasPrefix(idPrefix) }
    public static func sha256(_ text: String) -> String { LinkDigest.sha256(text) }

    public static func loginRequest(email: String, password: String, host: String = host) throws -> URLRequest {
        try request(host: host, path: "/llu/auth/login", body: ["email": linkTrim(email), "password": password])
    }

    /// Starts at zero and allows two regional redirects.
    public static func redirectHost(region: String, redirects: Int) throws -> String {
        // The next request carries the password: only a plain region name may end up in the address.
        guard redirects <= 1, region.range(of: "^[A-Za-z0-9]{1,8}$", options: .regularExpression) != nil else { throw LluException(problem: .other) }
        return "https://api-\(region).libreview.io"
    }

    public static func connectionsRequest(account: Account) throws -> URLRequest {
        try request(host: account.host, path: "/llu/connections", account: account)
    }

    public static func graphRequest(id: String, account: Account) throws -> URLRequest {
        let patient = owns(id) ? String(id.dropFirst(idPrefix.count)) : id
        return try request(host: account.host, path: "/llu/connections/\(patient)/graph", account: account)
    }

    public static func response(_ data: Data, statusCode: Int) throws -> Data {
        guard (200...299).contains(statusCode) else {
            let problem: LluProblem = statusCode == 401 ? .wrongLogin : .other
            throw LluException(problem: problem, statusCode: statusCode)
        }
        return data
    }

    /// An authorized request may be repeated once after signing in again.
    public static func shouldRetry(_ error: LluException, retries: Int) -> Bool {
        error.problem == .wrongLogin && retries == 0
    }

    public static func parseLogin(_ json: Data) throws -> Login {
        let root = try LinkJSON.object(json)
        let status = LinkJSON.int(root["status"]) ?? -1
        let data = root["data"] as? LinkJSON.Object
        if LinkJSON.bool(data?["redirect"]) {
            return .redirect(region: try LinkJSON.requiredString(data?["region"]))
        }
        if status == 0, let ticket = data?["authTicket"] as? LinkJSON.Object {
            let user = data?["user"] as? LinkJSON.Object
            let token = try LinkJSON.requiredString(ticket["token"])
            let userId = try LinkJSON.requiredString(user?["id"])
            return .ok(token: token, expiresAtSeconds: LinkJSON.long(ticket["expires"]) ?? 0, userId: userId)
        }
        if status == 2 { return .refused(problem: .wrongLogin) }
        if status == 4 { return .refused(problem: .acceptTerms) }
        return .refused(problem: .other)
    }

    /// Factory times use a US clock in UTC.
    public static func parseTime(_ text: String) -> Date? {
        let text = linkTrim(text)
        let input = text as NSString
        let range = NSRange(location: 0, length: input.length)
        guard let match = factoryTime.firstMatch(in: text, range: range) else { return nil }
        let parts = (1...6).compactMap { Int(input.substring(with: match.range(at: $0))) }
        guard parts.count == 6 else { return nil }
        let (month, day, year) = (parts[0], parts[1], parts[2])
        let (hour, minute, second) = (parts[3], parts[4], parts[5])
        guard year > 0, (1...12).contains(month), (1...31).contains(day),
              (1...12).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }
        let calendar = LinkDates.calendar()
        let start = DateComponents(year: year, month: month, day: 1)
        guard let first = calendar.date(from: start),
              let days = calendar.range(of: .day, in: .month, for: first) else { return nil }
        let pm = input.substring(with: match.range(at: 7)) == "PM"
        let at = DateComponents(year: year, month: month, day: min(day, days.count),
                                hour: hour % 12 + (pm ? 12 : 0), minute: minute, second: second)
        return calendar.date(from: at)
    }

    public static func trend(_ arrow: Int) -> Int {
        switch arrow {
        case 1: return -2
        case 2: return -1
        case 4: return 1
        case 5: return 2
        default: return 0
        }
    }

    public static func parseConnections(_ json: Data) throws -> [Connection] {
        let root = try LinkJSON.object(json)
        guard let rows = root["data"] as? [Any] else { return [] }
        return try rows.map { row in
            let row = try LinkJSON.object(row)
            let patientId = try LinkJSON.requiredString(row["patientId"])
            let names = [row["firstName"], row["lastName"]].compactMap(LinkJSON.string)
            let name = names.filter { !linkTrim($0).isEmpty }.joined(separator: " ")
            return Connection(patientId: patientId, name: name, latest: measurement(row["glucoseMeasurement"]))
        }
    }

    /// History and the newest point, oldest first, one per timestamp.
    public static func parseGraph(_ json: Data, since: Date? = nil) throws -> [Reading] {
        let root = try LinkJSON.object(json)
        guard let data = root["data"] as? LinkJSON.Object else { return [] }
        let points = data["graphData"] as? [Any] ?? []
        var history = try points.compactMap { measurement(try LinkJSON.object($0)) }
        let connection = data["connection"] as? LinkJSON.Object
        if let latest = measurement(connection?["glucoseMeasurement"]) { history.append(latest) }
        return linkReadings(history, since: since)
    }

    private static let factoryTime = try! NSRegularExpression(
        pattern: #"^([0-9]+)/([0-9]+)/([0-9]{4}) ([0-9]+):([0-9]{2}):([0-9]{2}) (AM|PM)$"#
    )

    private static func measurement(_ value: Any?) -> Reading? {
        guard let row = value as? LinkJSON.Object,
              let text = LinkJSON.string(row["FactoryTimestamp"]), let at = parseTime(text),
              let value = LinkJSON.int(row["ValueInMgPerDl"]), value > 0 else { return nil }
        return Reading(at: at, mgDl: value, trend: trend(LinkJSON.int(row["TrendArrow"]) ?? 3))
    }

    private static func request(
        host: String, path: String, body: [String: String]? = nil, account: Account? = nil
    ) throws -> URLRequest {
        guard let url = URL(string: host + path), url.host != nil else {
            throw LluException(problem: .unreachable)
        }
        var request = try linkRequest(url, method: body == nil ? "GET" : "POST", body: body)
        request.setValue("llu.android", forHTTPHeaderField: "product")
        request.setValue(appVersion, forHTTPHeaderField: "version")
        request.setValue("no-cache", forHTTPHeaderField: "cache-control")
        if let account {
            request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
            request.setValue(account.accountId, forHTTPHeaderField: "Account-Id")
        }
        return request
    }
}

public struct DexcomException: Error, Equatable, Sendable {
    public let code: String?
    public let sessionEnded: Bool
    public let wrongLogin: Bool
    public let unreachable: Bool

    public init(code: String? = nil, sessionEnded: Bool = false, wrongLogin: Bool = false, unreachable: Bool = false) {
        self.code = code
        self.sessionEnded = sessionEnded
        self.wrongLogin = wrongLogin
        self.unreachable = unreachable
    }
}

/// Request and response rules for Dexcom Share.
public enum DexcomShare {
    public static let idPrefix = "dex:"
    public static let applicationId = "d89443d2-327c-4a6f-89e5-496bbb0317db"

    public enum Region: String, CaseIterable, Sendable {
        case us = "US", outsideUs = "OUTSIDE_US"

        public var host: String {
            switch self {
            case .us: return "https://share2.dexcom.com/ShareWebServices/Services"
            case .outsideUs: return "https://shareous1.dexcom.com/ShareWebServices/Services"
            }
        }
    }

    public struct Account: Equatable, Sendable {
        public let username: String
        public let region: Region
        public let accountId: String
        public let name: String

        public init(username: String, region: Region, accountId: String, name: String) {
            self.username = linkTrim(username)
            self.region = region
            self.accountId = accountId
            self.name = linkTrim(name)
        }

        public var displayName: String { name.isEmpty ? username : name }
    }

    public static func owns(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    public static func authenticateRequest(username: String, password: String, region: Region) throws -> URLRequest {
        try post(region, path: "/General/AuthenticatePublisherAccount",
                 body: ["accountName": linkTrim(username), "password": password, "applicationId": applicationId])
    }

    public static func sessionRequest(account: Account, password: String) throws -> URLRequest {
        try post(account.region, path: "/General/LoginPublisherAccountById",
                 body: ["accountId": account.accountId, "password": password, "applicationId": applicationId])
    }

    public static func readingsRequest(region: Region, sessionId: String, minutes: Int = 1440) throws -> URLRequest {
        let query: [URLQueryItem] = [
            .init(name: "sessionId", value: sessionId),
            .init(name: "minutes", value: String(minutes)),
            .init(name: "maxCount", value: String(minutes / 5 + 1)),
        ]
        return try post(region, path: "/Publisher/ReadPublisherLatestGlucoseValues", query: query, body: [:])
    }

    public static func minutes(since: Date, now: Date) -> Int {
        let elapsed = LinkDates.millis(now) - LinkDates.millis(since)
        return min(max(Int(elapsed / 60_000), 5), 1440)
    }

    public static func response(_ data: Data, statusCode: Int) throws -> Data {
        guard (200...299).contains(statusCode) else {
            throw parseError(String(decoding: data, as: UTF8.self))
        }
        return data
    }

    public static func shouldRetry(_ error: DexcomException, retries: Int) -> Bool {
        error.sessionEnded && retries == 0
    }

    public static func unquote(_ text: String) -> String {
        linkTrim(text).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    public static func trend(_ value: Any?) -> Int {
        switch LinkJSON.string(value) {
        case "DoubleUp", "1", "SingleUp", "2": return 2
        case "FortyFiveUp", "3": return 1
        case "FortyFiveDown", "5": return -1
        case "SingleDown", "6", "DoubleDown", "7": return -2
        default: return 0
        }
    }

    /// The server sends the newest points first. Keep the first of any duplicates.
    public static func parseReadings(_ json: Data, since: Date? = nil) throws -> [Reading] {
        guard let rows = try JSONSerialization.jsonObject(with: json) as? [Any] else {
            throw URLError(.cannotParseResponse)
        }
        let readings = try rows.compactMap { value -> Reading? in
            let row = try LinkJSON.object(value)
            guard let value = LinkJSON.int(row["Value"]), (20...600).contains(value),
                  let text = LinkJSON.string(row["WT"]) else { return nil }
            let input = text as NSString
            let range = NSRange(location: 0, length: input.length)
            guard let match = whenPattern.firstMatch(in: text, range: range),
                  let millis = Int64(input.substring(with: match.range(at: 1))) else { return nil }
            return Reading(at: LinkDates.date(millis), mgDl: value, trend: trend(row["Trend"]))
        }
        return linkReadings(readings, since: since)
    }

    public static func parseError(_ text: String) -> DexcomException {
        let json = try? LinkJSON.object(Data(text.utf8))
        let code = LinkJSON.string(json?["Code"]) ?? ""
        if code.hasPrefix("SessionNotValid") || code.hasPrefix("SessionIdNotFound") {
            return DexcomException(code: code, sessionEnded: true)
        }
        if code.range(of: "Password", options: .caseInsensitive) != nil ||
            code.contains("AccountNotFound") || code.contains("Authenticate") {
            return DexcomException(code: code, wrongLogin: true)
        }
        return DexcomException(code: linkTrim(code).isEmpty ? nil : code)
    }

    private static let whenPattern = try! NSRegularExpression(pattern: #"Date\(([0-9]+)"#)

    private static func post(
        _ region: Region, path: String, query: [URLQueryItem] = [], body: [String: String]
    ) throws -> URLRequest {
        var parts = URLComponents(string: region.host + path)
        if !query.isEmpty { parts?.queryItems = query }
        guard let url = parts?.url else { throw DexcomException(unreachable: true) }
        return try linkRequest(url, method: "POST", body: body)
    }
}

/// Readings and logbook entries in one CSV, oldest first.
public enum CsvExport {
    public static let header = "timestamp,type,carbs_g,insulin_units,insulin_type,glucose_mgdl,notes,injection_site,source_app,fiber_g,protein_g,fat_g,kcal"

    public static func build(readings: [Reading], events: [LogEntry], zone: TimeZone = .current) -> String {
        let time = LinkDates.Stamp(zone: zone)
        let sorted = readings.sorted { $0.at < $1.at }
        let lookup = sorted.map { LinkDates.millis($0.at) }
        var rows = readings.map { r in
            (at: r.at, csv: row(time.string(r.at), "glucose", glucose: String(r.mgDl)))
        }
        for entry in events {
            let millis = LinkDates.millis(entry.at)
            let at = LinkDates.date(millis)
            let ts = time.string(at, exactMillis: millis)
            let amount = entry.value.map(number) ?? ""
            let glucose = nearest(lookup, millis).map { String(sorted[$0].mgDl) } ?? ""
            let nutrients = [entry.fiber, entry.protein, entry.fat, entry.kcal].map { $0.map(number) ?? "" }
            let extra = [entry.site?.lowercased() ?? "", entry.source ?? ""] + nutrients
            let csv: String
            switch entry.kind {
            case .carb:
                csv = row(ts, "meal", carbs: amount, glucose: glucose, notes: entry.note, extra: extra)
            case .insulin:
                csv = row(ts, "insulin", insulin: amount, insulinType: "rapid", glucose: glucose, notes: entry.note, extra: extra)
            case .basal:
                csv = row(ts, "insulin", insulin: amount, insulinType: "basal", glucose: glucose, notes: entry.note, extra: extra)
            case .fingerstick:
                csv = row(ts, "fingerstick", glucose: amount, notes: entry.note, extra: extra)
            case .activity:
                csv = row(ts, "activity", glucose: glucose, notes: quantityNote(entry, unit: "min"), extra: extra)
            case .note:
                csv = row(ts, "note", glucose: glucose, notes: entry.note, extra: extra)
            case .weight:
                csv = row(ts, "weight", glucose: glucose, notes: quantityNote(entry, unit: "kg"), extra: extra)
            case .ketone:
                csv = row(ts, "ketones", glucose: glucose, notes: quantityNote(entry, unit: "mmol/L"), extra: extra)
            }
            rows.append((at: at, csv: csv))
        }
        return ([header] + rows.sorted { $0.at < $1.at }.map(\.csv)).joined(separator: "\n") + "\n"
    }

    /// Quotes fields that contain a comma, quote or line break.
    public static func escape(_ field: String) -> String {
        guard field.utf8.contains(where: { [44, 34, 10, 13].contains($0) }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func row(
        _ ts: String, _ type: String, carbs: String = "", insulin: String = "",
        insulinType: String = "", glucose: String = "", notes: String? = nil,
        extra: [String] = Array(repeating: "", count: 6)
    ) -> String {
        let fields = [ts, type, carbs, insulin, insulinType, glucose, escape(notes ?? "")]
        return (fields + extra.map(escape)).joined(separator: ",")
    }

    private static func quantityNote(_ entry: LogEntry, unit: String) -> String {
        [entry.value.map { "\(number($0)) \(unit)" }, entry.note].compactMap { $0 }.joined(separator: " · ")
    }

    private static func number(_ value: Double) -> String {
        guard value.truncatingRemainder(dividingBy: 1) == 0 else { return linkDecimal(value) }
        let integer = Int64(exactly: value) ?? (value.sign == .minus ? Int64.min : Int64.max)
        return String(integer)
    }

    /// Binary search the sorted timestamps. The earlier reading wins a tie.
    private static func nearest(_ times: [Int64], _ target: Int64) -> Int? {
        var low = 0, high = times.count - 1
        while low <= high {
            let mid = low + (high - low) / 2
            if times[mid] == target { return mid }
            if times[mid] < target { low = mid + 1 } else { high = mid - 1 }
        }
        let before = low > 0 ? target - times[low - 1] : Int64.max
        let after = low < times.count ? times[low] - target : Int64.max
        guard min(before, after) <= 5 * 60_000 else { return nil }
        return before <= after ? low - 1 : low
    }
}

/// Nightscout's entries and treatments payloads.
public enum NightscoutUploader {
    public static func sha1(_ text: String) -> String { LinkDigest.sha1(text) }

    public static func direction(_ trend: Int?) -> String {
        switch trend {
        case -2: return "SingleDown"
        case -1: return "FortyFiveDown"
        case 1: return "FortyFiveUp"
        case 2: return "SingleUp"
        default: return "Flat"
        }
    }

    public static func entryJson(_ reading: Reading) -> [String: Any] {
        entryJson(reading, time: LinkDates.Stamp())
    }

    public static func treatmentJson(_ entry: LogEntry) -> [String: Any] {
        treatmentJson(entry, time: LinkDates.Stamp())
    }

    public static func entriesBody(_ feed: Feed) throws -> Data {
        let time = LinkDates.Stamp()
        let readings = feed.source.isMadeUp ? [] : feed.readings
        return try JSONSerialization.data(withJSONObject: readings.map { entryJson($0, time: time) })
    }

    public static func treatmentsBody(_ entries: [LogEntry]) throws -> Data {
        let time = LinkDates.Stamp()
        return try JSONSerialization.data(withJSONObject: entries.map { treatmentJson($0, time: time) })
    }

    private static func entryJson(_ reading: Reading, time: LinkDates.Stamp) -> [String: Any] {
        [
            "type": "sgv", "sgv": reading.mgDl, "date": LinkDates.millis(reading.at),
            "dateString": time.string(reading.at, instant: true),
            "direction": direction(reading.trend), "device": "Sukoon",
        ]
    }

    private static func treatmentJson(_ entry: LogEntry, time: LinkDates.Stamp) -> [String: Any] {
        let millis = LinkDates.millis(entry.at)
        let created = time.string(entry.at, exactMillis: millis, instant: true)
        var json: [String: Any] = ["created_at": created, "enteredBy": "Sukoon"]
        if let note = entry.note { json["notes"] = note }
        let value = entry.value ?? 0
        switch entry.kind {
        case .carb:
            json["eventType"] = "Carb Correction"
            json["carbs"] = value
        case .insulin:
            json["eventType"] = "Correction Bolus"
            json["insulin"] = value
        case .basal, .weight, .ketone:
            json["eventType"] = "Note"
            let amount = linkDecimal(value)
            let quantity: String
            switch entry.kind {
            case .basal: quantity = "Basal \(amount) U"
            case .weight: quantity = "Weight \(amount) kg"
            default: quantity = "Ketones \(amount) mmol/L"
            }
            json["notes"] = [quantity, entry.note].compactMap { $0 }.joined(separator: " · ")
        case .fingerstick:
            json["eventType"] = "BG Check"
            json["glucose"] = value
            json["glucoseType"] = "Finger"
            json["units"] = "mg/dl"
        case .activity:
            json["eventType"] = "Exercise"
            json["duration"] = value
        case .note:
            json["eventType"] = "Note"
        }
        return json
    }
}

/// The standard Bluetooth glucose service and its packet formats.
public enum GlucoseProfile {
    public static let service = uuid16(0x1808)
    public static let measurement = uuid16(0x2A18)
    public static let context = uuid16(0x2A34)
    public static let racp = uuid16(0x2A52)
    public static let cccd = uuid16(0x2902)

    public enum Meal: String, CaseIterable, Sendable {
        case before = "BEFORE", after = "AFTER", fasting = "FASTING", casual = "CASUAL", bedtime = "BEDTIME"
    }

    public struct Measurement: Equatable, Sendable {
        public let sequence: Int
        /// The meter's local clock, with no time zone.
        public let at: DateComponents
        public let mgDl: Int?
        public let hasContext: Bool

        public init(sequence: Int, at: DateComponents, mgDl: Int?, hasContext: Bool) {
            self.sequence = sequence
            self.at = at
            self.mgDl = mgDl
            self.hasContext = hasContext
        }
    }

    public struct Context: Equatable, Sendable {
        public let sequence: Int
        public let meal: Meal?

        public init(sequence: Int, meal: Meal?) {
            self.sequence = sequence
            self.meal = meal
        }
    }

    public enum RacpReply: Equatable, Sendable {
        case count(records: Int)
        case done(ok: Bool, code: Int)
    }

    public static func requestAll() -> Data { Data([0x01, 0x01]) }

    public static func requestAfter(_ sequence: Int) -> Data {
        Data([0x01, 0x03, 0x01, UInt8(truncatingIfNeeded: sequence), UInt8(truncatingIfNeeded: sequence >> 8)])
    }

    public static func requestCount() -> Data { Data([0x04, 0x01]) }

    public static func racpReply(_ data: Data) -> RacpReply? {
        let bytes = Array(data)
        guard bytes.count >= 4 else { return nil }
        switch bytes[0] {
        case 0x05: return .count(records: u16(bytes, 2))
        case 0x06:
            let code = Int(bytes[3])
            return .done(ok: code == 0x01 || code == 0x06, code: code)
        default: return nil
        }
    }

    public static func measurement(_ data: Data) -> Measurement? {
        let bytes = Array(data)
        guard bytes.count >= 10 else { return nil }
        let flags = bytes[0]
        let sequence = u16(bytes, 1)
        func signed(_ index: Int) -> Int { Int(Int8(bitPattern: bytes[index])) }
        let clock = DateComponents(
            year: u16(bytes, 3), month: min(max(signed(5), 1), 12), day: min(max(signed(6), 1), 31),
            hour: signed(7) % 24, minute: signed(8) % 60, second: signed(9) % 60
        )
        guard var wall = LinkDates.wallDate(clock) else { return nil }
        var index = 10
        if flags & 0x01 != 0 {
            guard bytes.count >= index + 2 else { return nil }
            let offset = Int16(bitPattern: UInt16(u16(bytes, index)))
            wall = wall.addingTimeInterval(Double(offset) * 60)
            index += 2
        }
        var mgDl: Int?
        if flags & 0x02 != 0 {
            guard bytes.count >= index + 3 else { return nil }
            let value = sfloat(bytes, index)
            let converted = flags & 0x04 != 0 ? value * 1000 * 18.0182 : value * 100_000
            let rounded = floor(converted + 0.5)
            if (10.0...1000.0).contains(rounded) { mgDl = Int(rounded) }
        }
        return Measurement(sequence: sequence, at: LinkDates.wallComponents(wall), mgDl: mgDl, hasContext: flags & 0x10 != 0)
    }

    public static func context(_ data: Data) -> Context? {
        let bytes = Array(data)
        guard bytes.count >= 3 else { return nil }
        let flags = bytes[0]
        var index = 3
        if flags & 0x80 != 0 { index += 1 }
        if flags & 0x01 != 0 { index += 3 }
        var meal: Meal?
        if flags & 0x02 != 0, bytes.count > index {
            switch bytes[index] {
            case 1: meal = .before
            case 2: meal = .after
            case 3: meal = .fasting
            case 4: meal = .casual
            case 5: meal = .bedtime
            default: break
            }
        }
        return Context(sequence: u16(bytes, 1), meal: meal)
    }

    /// IEEE 11073 SFLOAT has a signed 4-bit exponent and a signed 12-bit mantissa.
    static func sfloat(_ bytes: [UInt8], _ index: Int) -> Double {
        let raw = u16(bytes, index)
        var mantissa = raw & 0x0FFF
        var exponent = raw >> 12
        if mantissa >= 0x0800 { mantissa -= 0x1000 }
        if exponent >= 0x08 { exponent -= 0x10 }
        return Double(mantissa) * pow(10, Double(exponent))
    }

    private static func u16(_ bytes: [UInt8], _ index: Int) -> Int {
        Int(bytes[index]) | (Int(bytes[index + 1]) << 8)
    }

    private static func uuid16(_ short: Int) -> UUID {
        UUID(uuidString: String(format: "0000%04x-0000-1000-8000-00805f9b34fb", UInt32(short)))!
    }
}

/// The state of meter discovery, pairing and sync.
public struct MeterState: Equatable, Sendable {
    public enum Phase: String, Sendable {
        case idle = "IDLE", searching = "SEARCHING", pairing = "PAIRING", waiting = "WAITING", syncing = "SYNCING"
    }

    public struct FoundMeter: Equatable, Sendable {
        public let address: String
        public let name: String

        public init(address: String, name: String) {
            self.address = address
            self.name = name
        }
    }

    public var address: String?
    public var name: String?
    public var phase: Phase
    public var found: [FoundMeter]
    public var hasService: Bool?
    public var onMeter: Int?
    public var lastSync: Date?
    public var imported: Int
    public var error: String?

    public init(
        address: String? = nil, name: String? = nil, phase: Phase = .idle, found: [FoundMeter] = [],
        hasService: Bool? = nil, onMeter: Int? = nil, lastSync: Date? = nil, imported: Int = 0, error: String? = nil
    ) {
        self.address = address
        self.name = name
        self.phase = phase
        self.found = found
        self.hasService = hasService
        self.onMeter = onMeter
        self.lastSync = lastSync
        self.imported = imported
        self.error = error
    }
}

/// Meter state changes and the import to apply after a successful transfer.
public enum MeterSync {
    public static let searchFor: TimeInterval = 20
    private static let twinMillis: Int64 = 3 * 60_000

    public struct SyncResult: Equatable, Sendable {
        public let state: MeterState
        public let entries: [LogEntry]
        public let lastSeq: Int

        public init(state: MeterState, entries: [LogEntry], lastSeq: Int) {
            self.state = state
            self.entries = entries
            self.lastSeq = lastSeq
        }
    }

    public static func search(_ state: MeterState, scannerAvailable: Bool, allowed: Bool) -> MeterState {
        guard scannerAvailable else { return fail(state, "meter_err_bluetooth") }
        guard allowed else { return fail(state, "meter_err_permission") }
        var state = state
        state.phase = .searching
        state.found = []
        state.error = nil
        return state
    }

    public static func scan(
        _ state: MeterState, address: String, scanName: String?, deviceName: String?, services: [UUID]
    ) -> MeterState {
        guard let name = scanName ?? deviceName else { return state }
        guard services.contains(GlucoseProfile.service) ||
                name.range(of: "CareSens", options: .caseInsensitive) != nil ||
                name.range(of: "meter", options: .caseInsensitive) != nil else { return state }
        guard !state.found.contains(where: { $0.address == address }) else { return state }
        var state = state
        state.found.append(.init(address: address, name: name))
        return state
    }

    public static func stopSearch(_ state: MeterState) -> MeterState {
        var state = state
        if state.phase == .searching { state.phase = .idle }
        return state
    }

    public static func pair(_ state: MeterState, address: String, name: String, deviceAvailable: Bool) -> MeterState {
        guard deviceAvailable else { return fail(stopSearch(state), "meter_err_bluetooth") }
        return MeterState(address: address, name: name, phase: .pairing)
    }

    public static func pairingFailed(_ state: MeterState) -> MeterState { fail(state, "meter_err_pin") }

    public static func forget(_ state: MeterState, keepError: Bool = false) -> MeterState {
        MeterState(error: keepError ? state.error : nil)
    }

    public static func connect(_ state: MeterState, allowed: Bool, deviceAvailable: Bool) -> MeterState {
        guard state.address != nil else { return state }
        guard allowed else { return fail(state, "meter_err_permission") }
        guard deviceAvailable else { return fail(state, "meter_err_bluetooth") }
        var state = state
        state.phase = .waiting
        state.error = nil
        return state
    }

    public static func connected(_ state: MeterState) -> MeterState {
        var state = state
        state.phase = .syncing
        return state
    }

    public static func disconnected(_ state: MeterState) -> MeterState {
        var state = state
        if state.phase == .syncing { state.phase = .waiting }
        return state
    }

    public static func servicesDiscovered(_ state: MeterState, hasService: Bool, hasRacp: Bool) -> MeterState {
        var state = state
        state.hasService = hasService
        return hasService && hasRacp ? state : fail(state, "meter_err_no_service")
    }

    public static func counted(_ state: MeterState, records: Int) -> MeterState {
        var state = state
        state.onMeter = records
        return state
    }

    public static func requestRecords(after lastSeq: Int) -> Data {
        lastSeq < 0 ? GlucoseProfile.requestAll() : GlucoseProfile.requestAfter(lastSeq)
    }

    public static func finished(_ state: MeterState, ok: Bool) -> MeterState {
        ok ? state : fail(state, "meter_err_sync")
    }

    public static func fail(_ state: MeterState, _ error: String) -> MeterState {
        var state = state
        state.phase = .idle
        state.error = error
        return state
    }

    /// Keep a hand-entered twin and advance the cursor even past skipped tests.
    public static func save(
        _ state: MeterState, received: [GlucoseProfile.Measurement], meals: [Int: GlucoseProfile.Meal],
        existing: [LogEntry], lastSeq: Int = -1, now: Date, zone: TimeZone = .current,
        makeId: () -> UUID = { UUID() }
    ) -> SyncResult {
        let bySequence = Dictionary(received.map { ($0.sequence, $0) }, uniquingKeysWith: { _, newer in newer })
        let ordered = bySequence.values.sorted { $0.sequence < $1.sequence }
        let since = LinkDates.millis(now.addingTimeInterval(-120 * 86_400))
        let pricks = existing.filter { $0.kind == .fingerstick && LinkDates.millis($0.at) >= since }
        let latestAllowed = now.addingTimeInterval(5 * 60)
        var entries: [LogEntry] = []
        for test in ordered {
            guard let value = test.mgDl, let at = LinkDates.inZone(test.at, zone), at <= latestAllowed else { continue }
            let millis = LinkDates.millis(at)
            let twin = pricks.contains {
                abs(LinkDates.millis($0.at) - millis) <= twinMillis && abs(($0.value ?? 0) - Double(value)) < 1
            }
            if twin { continue }
            let note = meals[test.sequence].map(mealNote)
            entries.append(LogEntry(id: makeId(), at: at, kind: .fingerstick, value: Double(value), note: note))
        }
        var state = state
        state.lastSync = now
        state.imported = entries.count
        state.error = nil
        return SyncResult(state: state, entries: entries, lastSeq: max(ordered.last?.sequence ?? -1, lastSeq))
    }

    public static func mealNote(_ meal: GlucoseProfile.Meal) -> String {
        switch meal {
        case .before: return "meter_before_meal"
        case .after: return "meter_after_meal"
        case .fasting: return "meter_fasting"
        case .casual: return "meter_casual"
        case .bedtime: return "meter_bedtime"
        }
    }
}

private func linkTrim(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func linkReadings(_ readings: [Reading], since: Date?) -> [Reading] {
    var seen: Set<Date> = []
    return readings.filter { reading in
        (since.map { reading.at >= $0 } ?? true) && seen.insert(reading.at).inserted
    }.sorted { $0.at < $1.at }
}

private func linkRequest(_ url: URL, method: String, body: [String: String]?) throws -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
    return request
}

private enum LinkJSON {
    typealias Object = [String: Any]

    static func object(_ data: Data) throws -> Object {
        try object(JSONSerialization.jsonObject(with: data) as Any)
    }

    static func object(_ value: Any) throws -> Object {
        guard let object = value as? Object else { throw URLError(.cannotParseResponse) }
        return object
    }

    static func requiredString(_ value: Any?) throws -> String {
        guard let text = value as? String else { throw URLError(.cannotParseResponse) }
        return text
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            return isBoolean(number) ? (number.boolValue ? "true" : "false") : number.stringValue
        }
        return nil
    }

    static func bool(_ value: Any?) -> Bool {
        string(value)?.lowercased() == "true"
    }

    static func long(_ value: Any?) -> Int64? {
        if let text = value as? String {
            if let integer = Int64(text) { return integer }
            guard let number = Double(text), number.isFinite else { return nil }
            return Int64(exactly: number.rounded(.towardZero)) ?? (number < 0 ? Int64.min : Int64.max)
        }
        guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
        return number.int64Value
    }

    static func int(_ value: Any?) -> Int? { long(value).map { Int(Int32(truncatingIfNeeded: $0)) } }

    private static func isBoolean(_ value: NSNumber) -> Bool {
        value === NSNumber(value: true) || value === NSNumber(value: false)
    }
}

private enum LinkDates {
    static let utc = TimeZone(secondsFromGMT: 0)!
    private static let wallFields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]

    static func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }

    static func millis(_ at: Date) -> Int64 {
        let value = at.timeIntervalSince1970 * 1000
        let nearest = value.rounded()
        return Int64(abs(value - nearest) <= value.ulp ? nearest : floor(value))
    }

    static func date(_ millis: Int64) -> Date {
        let whole = Date(timeIntervalSince1970: Double(millis / 1000))
        return whole.addingTimeInterval(Double(millis % 1000) / 1000)
    }

    static func wallComponents(_ at: Date) -> DateComponents {
        var parts = calendar().dateComponents(wallFields, from: at)
        parts.isLeapMonth = nil
        return parts
    }

    static func wallDate(_ at: DateComponents) -> Date? {
        let parts = DateComponents(year: at.year, month: at.month, day: at.day,
                                   hour: at.hour, minute: at.minute, second: at.second)
        guard let date = calendar().date(from: parts), wallComponents(date) == parts else { return nil }
        return date
    }

    /// Use the earlier instant in a clock overlap. Move a skipped local time forward by the gap.
    static func inZone(_ at: DateComponents, _ zone: TimeZone) -> Date? {
        guard let wall = wallDate(at) else { return nil }
        let before = zone.secondsFromGMT(for: wall.addingTimeInterval(-2 * 86_400))
        let after = zone.secondsFromGMT(for: wall.addingTimeInterval(2 * 86_400))
        let offsets = [before, after]
        let matches = offsets.compactMap { offset -> Date? in
            let candidate = wall.addingTimeInterval(-Double(offset))
            return zone.secondsFromGMT(for: candidate) == offset ? candidate : nil
        }
        return matches.min() ?? wall.addingTimeInterval(-Double(before))
    }

    struct Stamp {
        let zone: TimeZone
        let formatter: DateFormatter

        init(zone: TimeZone = LinkDates.utc) {
            self.zone = zone
            formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = LinkDates.calendar()
            formatter.timeZone = zone
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        }

        func string(_ at: Date, exactMillis: Int64? = nil, instant: Bool = false) -> String {
            let base: Date
            var fraction: String
            if let exactMillis {
                let remainder = Int((exactMillis % 1000 + 1000) % 1000)
                base = Date(timeIntervalSince1970: Double(exactMillis / 1000 - (exactMillis % 1000 < 0 ? 1 : 0)))
                fraction = remainder == 0 ? "" : String(format: "%03d", remainder)
                if !instant {
                    while fraction.last == "0" { fraction.removeLast() }
                }
            } else {
                let seconds = at.timeIntervalSinceReferenceDate
                var whole = floor(seconds)
                let part = seconds - whole
                let tolerance = max(seconds.ulp / 2, 0.0000000005)
                var scale = 1.0, width = 0
                while width < 9, abs((part * scale).rounded() / scale - part) > tolerance {
                    scale *= 10
                    width += 1
                }
                let digits = Int((part * scale).rounded())
                if Double(digits) == scale { whole += 1 }
                base = Date(timeIntervalSinceReferenceDate: whole)
                fraction = digits == 0 || Double(digits) == scale ? "" : String(format: "%0*d", width, digits)
                if instant, !fraction.isEmpty {
                    fraction += String(repeating: "0", count: (3 - fraction.count % 3) % 3)
                }
            }
            let subsecond = fraction.isEmpty ? "" : "." + fraction
            let offset = zone.secondsFromGMT(for: base)
            if offset == 0 { return formatter.string(from: base) + subsecond + "Z" }
            let magnitude = abs(offset)
            let sign = offset < 0 ? "-" : "+"
            var suffix = String(format: "%02d:%02d", magnitude / 3600, magnitude / 60 % 60)
            if magnitude % 60 != 0 { suffix += String(format: ":%02d", magnitude % 60) }
            return formatter.string(from: base) + subsecond + sign + suffix
        }
    }
}

/// Formats a number for the export formats shared with Android.
private func linkDecimal(_ value: Double) -> String {
    if value.isNaN { return "NaN" }
    let sign = value.sign == .minus ? "-" : ""
    if value.isInfinite { return sign + "Infinity" }
    if value == 0 { return sign + "0.0" }

    let scientific = String(value.magnitude).split(separator: "e")
    let parts = scientific[0].split(separator: ".")
    let shift = scientific.count > 1 ? Int(scientific[1]) ?? 0 : 0
    var exponent = parts[0].count - 1 + shift
    var digits = Array(parts.joined())
    while digits.first == "0" { digits.removeFirst(); exponent -= 1 }
    while digits.last == "0" { digits.removeLast() }
    if exponent < -3 || exponent >= 7 {
        let fraction = digits.count == 1 ? "0" : String(digits.dropFirst())
        return "\(sign)\(digits[0]).\(fraction)E\(exponent)"
    }
    if exponent < 0 {
        return sign + "0." + String(repeating: "0", count: -exponent - 1) + String(digits)
    }
    let split = exponent + 1
    if split >= digits.count {
        return sign + String(digits) + String(repeating: "0", count: split - digits.count) + ".0"
    }
    return sign + String(digits[..<split]) + "." + String(digits[split...])
}

/// The two digests used in the service headers.
private enum LinkDigest {
    static func sha1(_ text: String) -> String {
        let message = words(text)
        var state: [UInt32] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0]
        for offset in stride(from: 0, to: message.count, by: 16) {
            var w = Array(message[offset..<offset + 16])
            for i in 16..<80 {
                w.append(left(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1))
            }
            var (a, b, c, d, e) = (state[0], state[1], state[2], state[3], state[4])
            for i in 0..<80 {
                let f: UInt32, k: UInt32
                switch i {
                case 0..<20: (f, k) = ((b & c) | (~b & d), 0x5a827999)
                case 20..<40: (f, k) = (b ^ c ^ d, 0x6ed9eba1)
                case 40..<60: (f, k) = ((b & c) | (b & d) | (c & d), 0x8f1bbcdc)
                default: (f, k) = (b ^ c ^ d, 0xca62c1d6)
                }
                let next = left(a, 5) &+ f &+ e &+ k &+ w[i]
                (a, b, c, d, e) = (next, a, left(b, 30), c, d)
            }
            state = zip(state, [a, b, c, d, e]).map { $0.0 &+ $0.1 }
        }
        return hex(state)
    }

    static func sha256(_ text: String) -> String {
        let message = words(text)
        var state: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]
        for offset in stride(from: 0, to: message.count, by: 16) {
            var w = Array(message[offset..<offset + 16])
            for i in 16..<64 {
                let x = w[i - 15], y = w[i - 2]
                let s0 = right(x, 7) ^ right(x, 18) ^ (x >> 3)
                let s1 = right(y, 17) ^ right(y, 19) ^ (y >> 10)
                w.append(w[i - 16] &+ s0 &+ w[i - 7] &+ s1)
            }
            var (a, b, c, d) = (state[0], state[1], state[2], state[3])
            var (e, f, g, h) = (state[4], state[5], state[6], state[7])
            for i in 0..<64 {
                let s1 = right(e, 6) ^ right(e, 11) ^ right(e, 25)
                let choose = (e & f) ^ (~e & g)
                let t1 = h &+ s1 &+ choose &+ sha256Constants[i] &+ w[i]
                let s0 = right(a, 2) ^ right(a, 13) ^ right(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ majority
                (e, f, g, h) = (d &+ t1, e, f, g)
                (a, b, c, d) = (t1 &+ t2, a, b, c)
            }
            state = zip(state, [a, b, c, d, e, f, g, h]).map { $0.0 &+ $0.1 }
        }
        return hex(state)
    }

    private static func words(_ text: String) -> [UInt32] {
        var bytes = Array(text.utf8)
        let bitCount = UInt64(bytes.count) * 8
        bytes.append(0x80)
        bytes.append(contentsOf: repeatElement(0, count: (120 - bytes.count % 64) % 64))
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: bitCount >> shift))
        }
        return stride(from: 0, to: bytes.count, by: 4).map { i in
            let high = (UInt32(bytes[i]) << 24) | (UInt32(bytes[i + 1]) << 16)
            let low = (UInt32(bytes[i + 2]) << 8) | UInt32(bytes[i + 3])
            return high | low
        }
    }

    private static func left(_ word: UInt32, _ bits: Int) -> UInt32 { (word << bits) | (word >> (32 - bits)) }
    private static func right(_ word: UInt32, _ bits: Int) -> UInt32 { (word >> bits) | (word << (32 - bits)) }
    private static func hex(_ words: [UInt32]) -> String { words.map { String(format: "%08x", $0) }.joined() }

    private static let sha256Constants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]
}
