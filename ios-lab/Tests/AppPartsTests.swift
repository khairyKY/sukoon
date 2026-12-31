import XCTest
@testable import SukoonCore

final class AppPartsTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-10-03T12:00:00Z")!
    private let rapid = InsulinAction()

    // The same three cases as Android's InsulinOnBoardTest.kt.
    func testADoseFadesAlongTheCurve() {
        XCTAssertEqual(InsulinOnBoard.remaining(minutes: 0, rapid), 1, accuracy: 1e-9)
        XCTAssertEqual(InsulinOnBoard.remaining(minutes: 75, rapid), 0.6726, accuracy: 1e-4)
        XCTAssertEqual(InsulinOnBoard.remaining(minutes: 150, rapid), 0.2682, accuracy: 1e-3)
        XCTAssertEqual(InsulinOnBoard.remaining(minutes: 300, rapid), 0, accuracy: 1e-9)
        let curve = stride(from: 0.0, through: 300, by: 10).map { InsulinOnBoard.remaining(minutes: $0, rapid) }
        XCTAssertTrue(zip(curve, curve.dropFirst()).allSatisfy { $1 <= $0 })
    }

    func testRapidDosesAddUpLongActingAndOldOnesDoNot() {
        func dose(_ minutesAgo: Double, _ units: Double, _ kind: LogEntry.Kind = .insulin) -> LogEntry {
            LogEntry(at: now.addingTimeInterval(-minutesAgo * 60), kind: kind, value: units)
        }
        let all = [dose(0, 4), dose(75, 2), dose(60, 18, .basal), dose(400, 6)]
        XCTAssertEqual(InsulinOnBoard.total(all, now: now, action: rapid), 4 + 2 * 0.6726, accuracy: 1e-3)
    }

    func testThePeakStaysWhereTheCurveWorks() {
        XCTAssertEqual(InsulinAction(peakMinutes: 120, durationMinutes: 120).sanitized(), InsulinAction(peakMinutes: 75, durationMinutes: 180))
    }

    func testTheLogbookSurvivesARestartAndRefusesNonsense() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var book = try Logbook(file: file)
        var lunch = LogEntry(at: now, kind: .carb, value: 45)
        try book.save(lunch)
        try book.save(LogEntry(at: now.addingTimeInterval(-900), kind: .insulin, value: 4.5))
        lunch.value = 50
        try book.save(lunch)
        XCTAssertThrowsError(try book.save(LogEntry(at: now, kind: .insulin, value: 450)))
        XCTAssertThrowsError(try book.save(LogEntry(at: now, kind: .insulin, value: .nan)))
        XCTAssertThrowsError(try book.save(LogEntry(at: now, kind: .carb)))
        XCTAssertEqual(try Logbook(file: file).entries.map(\.value), [4.5, 50])
        try book.delete(lunch.id)
        XCTAssertEqual(try Logbook(file: file).entries.map(\.value), [4.5])
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try Logbook(file: file), "a damaged logbook must not turn into an empty one")
    }

    func testMadeUpAndOldReadingsNeverReachAlarmsDosesOrFollowers() {
        let fresh = [Reading(at: now.addingTimeInterval(-60), mgDl: 120)]
        let old = [Reading(at: now.addingTimeInterval(-11 * 60), mgDl: 120)]
        let future = [Reading(at: now.addingTimeInterval(600), mgDl: 120)]
        XCTAssertNotNil(Feed(source: .sensor, readings: fresh).forDosing(now: now))
        XCTAssertNil(Feed(source: .sensor, readings: old).forDosing(now: now))
        XCTAssertNil(Feed(source: .sensor, readings: future).forDosing(now: now))
        XCTAssertNil(Feed(source: .sensor, readings: []).forDosing(now: now))
        let me = UUID()
        for source in [Source.sample, .fakeSensor] {
            XCTAssertNil(Feed(source: source, readings: fresh).forDosing(now: now))
            XCTAssertFalse(source.soundsRealAlarms || source.uploads)
            XCTAssertNotEqual(source.logbookName(user: me), Source.sensor.logbookName(user: me))
        }
        XCTAssertFalse(Source.cloud.soundsRealAlarms || Source.cloud.uploads)
    }

    func testTheSampleDayShowsEveryState() {
        let day = SampleData.day(endingAt: now)
        XCTAssertEqual(day.readings.count, 1440)
        XCTAssertEqual(day.readings.last?.at, now)
        XCTAssertTrue(day.isFresh(now: now))
        let sum = Summary(day.readings)!
        XCTAssertTrue(sum.low > 0 && sum.high > 0 && sum.inRange > 0.7, "\(sum)")
        XCTAssertTrue(day.readings.allSatisfy { (40...300).contains($0.mgDl) })
    }

    func testSummaryCountsTheEdgesAsInRange() {
        let s = Summary([69, 70, 180, 181].map { Reading(at: now, mgDl: $0) })!
        XCTAssertEqual([s.low, s.inRange, s.high], [0.25, 0.5, 0.25])
        XCTAssertEqual(s.average, 125)
        XCTAssertNil(Summary([]))
    }

    func testTheCloudIsOnlyEverRead() throws {
        let request = CloudFeed.request(base: URL(string: "https://example.invalid")!, publicKey: "k", token: "t", user: UUID(), since: now, offset: 1000)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.url?.path, "/rest/v1/readings")
        XCTAssertFalse(request.url!.absoluteString.contains("+"))
        let rows = #"[{"ts":"2026-10-03T12:00:00+00:00","mg_dl":101},{"ts":"2026-10-03T14:01:00.123456+02:00","mg_dl":99}]"#
        XCTAssertEqual(try CloudFeed.parse(Data(rows.utf8)), [Reading(at: now, mgDl: 101), Reading(at: now.addingTimeInterval(60), mgDl: 99)])
        XCTAssertThrowsError(try CloudFeed.parse(Data(#"[{"ts":"soon","mg_dl":101}]"#.utf8)))
    }
}
