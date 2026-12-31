import Foundation
import XCTest
@testable import SukoonCore

final class LinksTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private var t: Date { date("2026-10-03T04:00:00Z") }

    func testInviteTyping() {
        XCTAssertEqual(InviteCode.normalize("abcd-efgh"), "ABCDEFGH")
        XCTAssertEqual(InviteCode.normalize("ab o0 i1 cd"), "ABCD")
        XCTAssertEqual(InviteCode.normalize("abcdefghjk"), "ABCDEFGH")
    }

    func testInviteInPastedText() {
        XCTAssertEqual(InviteCode.find(InviteCode.link("K7MPQ2XZ")), "K7MPQ2XZ")
        let message = "Kai invited you. Tap to follow: https://khairyky.github.io/sukoon/join.html?c=K7MPQ2XZ Or enter K7MP-Q2XZ"
        XCTAssertEqual(InviteCode.find(message), "K7MPQ2XZ")
        XCTAssertEqual(InviteCode.find("k7mp-q2xz"), "K7MPQ2XZ")
        XCTAssertEqual(InviteCode.find("code: K7MPQ2XZ."), "K7MPQ2XZ")
        XCTAssertNil(InviteCode.find("hello world"))
        XCTAssertNil(InviteCode.find("ABCDEFG0"))
        XCTAssertNil(InviteCode.find("ABCDEFGHJ"))
    }

    func testInviteFormatting() {
        XCTAssertEqual(InviteCode.format("K7MPQ2XZ"), "K7MP-Q2XZ")
        XCTAssertEqual(InviteCode.link("K7MPQ2XZ"), "https://khairyky.github.io/sukoon/join.html?c=K7MPQ2XZ")
    }

    func testLibreLoginAnswers() throws {
        let ok = Data(#"{"status":0,"data":{"user":{"id":"abc-123"},"authTicket":{"token":"T","expires":1791000000,"duration":15552000000}}}"#.utf8)
        let redirect = Data(#"{"status":0,"data":{"redirect":true,"region":"eu"}}"#.utf8)
        let wrong = Data(#"{"status":2,"error":{"message":"incorrect username/password"}}"#.utf8)
        let terms = Data(#"{"status":4,"data":{"step":{"type":"tou"}}}"#.utf8)
        XCTAssertEqual(try LibreLinkUp.parseLogin(ok), .ok(token: "T", expiresAtSeconds: 1_791_000_000, userId: "abc-123"))
        XCTAssertEqual(try LibreLinkUp.parseLogin(redirect), .redirect(region: "eu"))
        XCTAssertEqual(try LibreLinkUp.parseLogin(wrong), .refused(problem: .wrongLogin))
        XCTAssertEqual(try LibreLinkUp.parseLogin(terms), .refused(problem: .acceptTerms))
    }

    func testLibreAccountIdHash() {
        XCTAssertEqual(LibreLinkUp.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testLibreConnectionsAndGraph() throws {
        let connections = try LibreLinkUp.parseConnections(Data(#"""
        {"status":0,"data":[{"patientId":"p1","firstName":"Abdo","lastName":"Islam","glucoseMeasurement":{
        "FactoryTimestamp":"10/7/2026 9:52:31 AM","Timestamp":"10/7/2026 12:52:31 PM","ValueInMgPerDl":142,"TrendArrow":4}}]}
        """#.utf8))
        XCTAssertEqual(connections.count, 1)
        let connection = try XCTUnwrap(connections.first)
        XCTAssertEqual(connection.name, "Abdo Islam")
        let latest = try XCTUnwrap(connection.latest)
        XCTAssertEqual(latest.at, date("2026-10-07T09:52:31Z"))
        XCTAssertEqual(latest.mgDl, 142)
        XCTAssertEqual(latest.trend, 1)

        let graph = try LibreLinkUp.parseGraph(Data(#"""
        {"status":0,"data":{"connection":{"glucoseMeasurement":{"FactoryTimestamp":"10/7/2026 10:01:00 AM","ValueInMgPerDl":150,"TrendArrow":5}},
        "graphData":[{"FactoryTimestamp":"10/7/2026 9:45:00 AM","ValueInMgPerDl":130},{"FactoryTimestamp":"10/7/2026 9:30:00 AM","ValueInMgPerDl":120},
        {"FactoryTimestamp":"bad","ValueInMgPerDl":1}]}}
        """#.utf8))
        XCTAssertEqual(graph.map(\.mgDl), [120, 130, 150])
        XCTAssertEqual(graph.last?.trend, 2)
        XCTAssertTrue(zip(graph, graph.dropFirst()).allSatisfy { $0.0.at < $0.1.at })
        XCTAssertNil(LibreLinkUp.parseTime("13/45/2026 9:00:00 AM"))
    }

    func testLibreRequestsAndRenewal() throws {
        let host = try LibreLinkUp.redirectHost(region: "eu", redirects: 1)
        XCTAssertEqual(host, "https://api-eu.libreview.io")
        XCTAssertThrowsError(try LibreLinkUp.redirectHost(region: "eu", redirects: 2))
        XCTAssertThrowsError(try LibreLinkUp.redirectHost(region: "x.example/", redirects: 0))

        let login = try LibreLinkUp.loginRequest(email: " user@example.com ", password: " pass ")
        XCTAssertEqual(login.url?.absoluteString, "https://api.libreview.io/llu/auth/login")
        XCTAssertEqual(login.httpMethod, "POST")
        XCTAssertEqual(login.value(forHTTPHeaderField: "product"), "llu.android")
        XCTAssertEqual(login.value(forHTTPHeaderField: "version"), "4.16.0")
        XCTAssertEqual(login.value(forHTTPHeaderField: "cache-control"), "no-cache")
        XCTAssertEqual(login.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertNil(login.value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(login.httpBody)
        let credentials = try JSONSerialization.jsonObject(with: body) as? [String: String]
        XCTAssertEqual(credentials, ["email": "user@example.com", "password": " pass "])

        let account = LibreLinkUp.Account(email: "user@example.com", token: "T", expiresAtSeconds: 100, userId: "abc", host: host)
        let graph = try LibreLinkUp.graphRequest(id: "llu:p1", account: account)
        XCTAssertEqual(graph.url?.absoluteString, "\(host)/llu/connections/p1/graph")
        XCTAssertEqual(graph.httpMethod, "GET")
        XCTAssertEqual(graph.value(forHTTPHeaderField: "Authorization"), "Bearer T")
        XCTAssertEqual(graph.value(forHTTPHeaderField: "Account-Id"), LibreLinkUp.sha256("abc"))
        XCTAssertFalse(account.needsRenewal(now: Date(timeIntervalSince1970: 40.9)))
        XCTAssertTrue(account.needsRenewal(now: Date(timeIntervalSince1970: 41)))
        XCTAssertThrowsError(try LibreLinkUp.response(Data(), statusCode: 401)) { error in
            guard let error = error as? LluException else { return XCTFail() }
            XCTAssertEqual(error.problem, .wrongLogin)
            XCTAssertTrue(LibreLinkUp.shouldRetry(error, retries: 0))
            XCTAssertFalse(LibreLinkUp.shouldRetry(error, retries: 1))
        }
        XCTAssertThrowsError(try LibreLinkUp.response(Data(), statusCode: 429)) { error in
            XCTAssertEqual(error as? LluException, LluException(problem: .other, statusCode: 429))
        }
    }

    func testDexcomReadings() throws {
        let rows = Data(#"""
        [{"WT":"Date(1791328200000)","ST":"Date(1791328200000)","DT":"Date(1791328200000+0300)","Value":150,"Trend":"FortyFiveUp"},
        {"WT":"Date(1791327900000)","Value":140,"Trend":"Flat"},
        {"WT":"Date(1791327600000)","Value":130,"Trend":7},
        {"WT":"nonsense","Value":120,"Trend":"Flat"},
        {"WT":"Date(1791327300000)","Value":5,"Trend":"Flat"}]
        """#.utf8)
        let readings = try DexcomShare.parseReadings(rows)
        XCTAssertEqual(readings.map(\.mgDl), [130, 140, 150])
        XCTAssertEqual(readings.last?.at, Date(timeIntervalSince1970: 1_791_328_200))
        XCTAssertEqual(readings.map(\.trend), [-2, 0, 1])
    }

    func testDexcomErrors() {
        let expired = DexcomShare.parseError(#"{"Code":"SessionIdNotFound","Message":"Session not active or timed out"}"#)
        XCTAssertTrue(expired.sessionEnded)
        XCTAssertTrue(DexcomShare.parseError(#"{"Code":"AccountPasswordInvalid"}"#).wrongLogin)
        XCTAssertTrue(DexcomShare.parseError(#"{"Code":"SSO_AuthenticateAccountNotFound"}"#).wrongLogin)
        XCTAssertEqual(DexcomShare.unquote("\"abc-123\"\n"), "abc-123")
        XCTAssertTrue(DexcomShare.shouldRetry(expired, retries: 0))
        XCTAssertFalse(DexcomShare.shouldRetry(expired, retries: 1))
    }

    func testDexcomRequests() throws {
        let auth = try DexcomShare.authenticateRequest(username: " user ", password: "secret", region: .us)
        XCTAssertEqual(auth.url?.absoluteString, "\(DexcomShare.Region.us.host)/General/AuthenticatePublisherAccount")
        let authBody = try XCTUnwrap(auth.httpBody)
        let credentials = try JSONSerialization.jsonObject(with: authBody) as? [String: String]
        XCTAssertEqual(credentials, ["accountName": "user", "password": "secret", "applicationId": DexcomShare.applicationId])

        let account = DexcomShare.Account(username: "user", region: .outsideUs, accountId: "abc", name: " ")
        let session = try DexcomShare.sessionRequest(account: account, password: "secret")
        XCTAssertEqual(session.url?.absoluteString, "\(DexcomShare.Region.outsideUs.host)/General/LoginPublisherAccountById")
        XCTAssertEqual(session.httpMethod, "POST")
        XCTAssertEqual(session.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(account.displayName, "user")

        let readings = try DexcomShare.readingsRequest(region: .outsideUs, sessionId: "S", minutes: 30)
        let path = "/Publisher/ReadPublisherLatestGlucoseValues?sessionId=S&minutes=30&maxCount=7"
        XCTAssertEqual(readings.url?.absoluteString, DexcomShare.Region.outsideUs.host + path)
        XCTAssertEqual(readings.httpBody, Data("{}".utf8))
    }

    func testCsvMergesReadingsAndLogbook() {
        let readings = [Reading(at: t.addingTimeInterval(600), mgDl: 182, trend: 1)]
        var meal = LogEntry(at: t.addingTimeInterval(300), kind: .carb, value: 60, note: "koshari, large")
        meal.source = "com.myfitnesspal.android"
        meal.protein = 28
        meal.fat = 22
        meal.kcal = 640
        let rapid = LogEntry(at: t, kind: .insulin, value: 6, site: "ABDOMEN_LEFT")
        let basal = LogEntry(at: t.addingTimeInterval(900), kind: .basal, value: 18)
        let zone = TimeZone(secondsFromGMT: 3 * 3600)!
        let csv = CsvExport.build(readings: readings, events: [meal, rapid, basal], zone: zone)
        let lines = [
            CsvExport.header,
            "2026-10-03T07:00:00+03:00,insulin,,6,rapid,,,abdomen_left,,,,,",
            "2026-10-03T07:05:00+03:00,meal,60,,,182,\"koshari, large\",,com.myfitnesspal.android,,28,22,640",
            "2026-10-03T07:10:00+03:00,glucose,,,,182,,,,,,,",
            "2026-10-03T07:15:00+03:00,insulin,,18,basal,182,,,,,,,",
        ]
        XCTAssertEqual(csv, lines.joined(separator: "\n") + "\n")
    }

    func testFingerPricksExportToCsvAndNightscout() throws {
        let prick = LogEntry(at: t, kind: .fingerstick, value: 112)
        let lines = CsvExport.build(readings: [], events: [prick], zone: utc).split(separator: "\n")
        XCTAssertEqual(lines[1], "2026-10-03T04:00:00Z,fingerstick,,,,112,,,,,,,")
        let json = NightscoutUploader.treatmentJson(prick)
        XCTAssertEqual(json["eventType"] as? String, "BG Check")
        XCTAssertEqual(try XCTUnwrap(json["glucose"] as? Double), 112.0, accuracy: 0)
        XCTAssertEqual(json["glucoseType"] as? String, "Finger")
    }

    func testCsvEscaping() {
        XCTAssertEqual(CsvExport.escape("plain"), "plain")
        XCTAssertEqual(CsvExport.escape("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(CsvExport.escape("a\r\nb"), "\"a\r\nb\"")
    }

    func testNightscoutPayloadsAndHash() throws {
        XCTAssertEqual(NightscoutUploader.sha1("test"), "a94a8fe5ccb19ba61c4c0873d391e987982fbbd3")
        let reading = Reading(at: t, mgDl: 140, trend: -1)
        let json = NightscoutUploader.entryJson(reading)
        XCTAssertEqual(json["type"] as? String, "sgv")
        XCTAssertEqual(json["sgv"] as? Int, 140)
        XCTAssertEqual(json["date"] as? Int64, Int64(t.timeIntervalSince1970 * 1000))
        XCTAssertEqual(json["direction"] as? String, "FortyFiveDown")
        let meal = NightscoutUploader.treatmentJson(LogEntry(at: t, kind: .carb, value: 45))
        XCTAssertEqual(meal["eventType"] as? String, "Carb Correction")
        XCTAssertEqual(try XCTUnwrap(meal["carbs"] as? Double), 45.0, accuracy: 0)
        let demo = Feed(source: .sample, readings: [reading])
        XCTAssertEqual(try NightscoutUploader.entriesBody(demo), Data("[]".utf8))
    }

    func testDigestsAcrossTwoBlocks() {
        let text = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
        XCTAssertEqual(LibreLinkUp.sha256(text), "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(NightscoutUploader.sha1(text), "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
    }

    func testGlucoseMeasurementWithOffsetAndContext() throws {
        let packet = Data([0x13, 0xD4, 0x00, 0xEA, 0x07, 10, 29, 19, 1, 30, 0x00, 0x00, 0x8E, 0xB0, 0x11])
        let measurement = try XCTUnwrap(GlucoseProfile.measurement(packet))
        XCTAssertEqual(measurement.sequence, 212)
        XCTAssertEqual(measurement.at, DateComponents(year: 2026, month: 10, day: 29, hour: 19, minute: 1, second: 30))
        XCTAssertEqual(measurement.mgDl, 142)
        XCTAssertTrue(measurement.hasContext)
    }

    func testGlucoseMeasurementInMmolAndTimeOffset() throws {
        let packet = Data([0x07, 0x01, 0x00, 0xEA, 0x07, 1, 2, 3, 4, 5, 0x3C, 0x00, 0x4E, 0xC0, 0x11])
        let measurement = try XCTUnwrap(GlucoseProfile.measurement(packet))
        XCTAssertEqual(measurement.at, DateComponents(year: 2026, month: 1, day: 2, hour: 4, minute: 4, second: 5))
        XCTAssertEqual(measurement.mgDl, 141)
    }

    func testGlucoseContextMealFlag() throws {
        let before = try XCTUnwrap(GlucoseProfile.context(Data([0x02, 0xD4, 0x00, 0x01])))
        let after = try XCTUnwrap(GlucoseProfile.context(Data([0x83, 0xD4, 0x00, 0x00, 0x01, 0x10, 0xE0, 0x02])))
        let none = try XCTUnwrap(GlucoseProfile.context(Data([0x00, 0xD4, 0x00])))
        XCTAssertEqual(before.meal, .before)
        XCTAssertEqual(after.meal, .after)
        XCTAssertNil(none.meal)
    }

    func testGlucoseRecordAccess() {
        XCTAssertEqual(GlucoseProfile.requestAfter(212), Data([0x01, 0x03, 0x01, 0xD4, 0x00]))
        XCTAssertEqual(GlucoseProfile.racpReply(Data([0x05, 0x00, 0xD4, 0x00])), .count(records: 212))
        XCTAssertEqual(GlucoseProfile.racpReply(Data([0x06, 0x00, 0x01, 0x01])), .done(ok: true, code: 1))
        XCTAssertEqual(GlucoseProfile.racpReply(Data([0x06, 0x00, 0x01, 0x06])), .done(ok: true, code: 6))
        XCTAssertEqual(GlucoseProfile.racpReply(Data([0x06, 0x00, 0x01, 0x02])), .done(ok: false, code: 2))
    }

    func testShortGlucosePacketAndMissingConcentration() throws {
        XCTAssertNil(GlucoseProfile.measurement(Data([0x02, 0x01, 0x00])))
        let measurement = try XCTUnwrap(GlucoseProfile.measurement(Data([0x00, 0x01, 0x00, 0xEA, 0x07, 1, 2, 3, 4, 5])))
        XCTAssertNil(measurement.mgDl)
    }

    func testMeterImportSkipsTwinsAndFutureTestsAndAdvancesCursor() throws {
        let now = date("2026-10-29T16:00:00Z")
        let zone = TimeZone(secondsFromGMT: 3 * 3600)!
        func measurement(_ sequence: Int, minute: Int, value: Int?) -> GlucoseProfile.Measurement {
            let at = DateComponents(year: 2026, month: 10, day: 29, hour: 19, minute: minute, second: 0)
            return .init(sequence: sequence, at: at, mgDl: value, hasContext: false)
        }
        let received = [
            measurement(215, minute: 2, value: nil),
            measurement(214, minute: 6, value: 142),
            measurement(212, minute: 0, value: 142),
            measurement(213, minute: 5, value: 141),
        ]
        let twin = LogEntry(at: now.addingTimeInterval(-180), kind: .fingerstick, value: 142)
        let initial = MeterState(phase: .syncing, error: "meter_err_sync")
        let result = MeterSync.save(initial, received: received, meals: [213: .before], existing: [twin],
                                    lastSeq: 211, now: now, zone: zone)
        XCTAssertEqual(result.lastSeq, 215)
        XCTAssertEqual(result.state.lastSync, now)
        XCTAssertEqual(result.state.imported, 1)
        XCTAssertEqual(result.state.phase, .syncing)
        XCTAssertNil(result.state.error)
        let entry = try XCTUnwrap(result.entries.first)
        XCTAssertEqual(entry.at, now.addingTimeInterval(300))
        XCTAssertEqual(entry.kind, .fingerstick)
        XCTAssertEqual(entry.value, 141)
        XCTAssertEqual(entry.note, "meter_before_meal")
    }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
}
