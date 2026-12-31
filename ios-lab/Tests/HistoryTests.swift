@testable import SukoonCore
import XCTest

final class HistoryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func every(_ minutes: Double, _ values: [Int]) -> [Reading] {
        values.enumerated().map { Reading(at: t0.addingTimeInterval(Double($0.offset) * minutes * 60), mgDl: $0.element) }
    }

    func testAShortLowAndAShortHighSurviveThinning() {
        var values = Array(repeating: 120, count: 20_000)
        values[7_000] = 52; values[15_000] = 301
        let thin = History.thinned(every(1, values), to: 300)
        XCTAssertLessThanOrEqual(thin.count, 302)
        XCTAssertTrue(thin.contains { $0.mgDl == 52 } && thin.contains { $0.mgDl == 301 })
        XCTAssertEqual(thin.last, every(1, values).last)
        XCTAssertEqual(thin, thin.sorted { $0.at < $1.at })
    }

    func testHoveringAround70IsOneLow() {
        XCTAssertEqual(History.lows(every(5, [80, 69, 71, 68, 72, 90])), 1)
        XCTAssertEqual(History.lows(every(5, [69, 80, 80, 80, 80, 69])), 2)
        XCTAssertEqual(History.lows([]), 0)
    }

    func testNoLineAcrossAHole() {
        let r = [0.0, 1, 60, 61].map { Reading(at: t0.addingTimeInterval($0 * 60), mgDl: 100) }
        XCTAssertEqual(History.stretches(r, gap: 20 * 60).map(\.count), [2, 2])
    }

    func testMeal() {
        let r = every(10, [110, 120, 170, 194, 170, 140, 128, 112])
        let meal = History.afterMeal(r, at: t0)
        XCTAssertEqual(meal?.start, 110)
        XCTAssertEqual(meal?.peak, 194)
        XCTAssertEqual(meal?.backBy, t0.addingTimeInterval(3600))
        XCTAssertNil(History.afterMeal(r, at: t0.addingTimeInterval(-3600)), "no reading near the meal, nothing to say")
    }

    func testArrow() {
        let now = t0.addingTimeInterval(15 * 60)
        func arrow(_ from: Int, _ to: Int, sent: Int? = nil) -> Int? {
            Feed(source: .cloud, readings: [Reading(at: t0, mgDl: from), Reading(at: now, mgDl: to, trend: sent)]).trend(now: now)
        }
        XCTAssertEqual(arrow(120, 120), 0)
        XCTAssertEqual(arrow(120, 100), -1)
        XCTAssertEqual(arrow(120, 80), -2)
        XCTAssertEqual(arrow(120, 160), 2)
        XCTAssertEqual(arrow(120, 120, sent: -2), -2, "the sending phone's word wins")
        XCTAssertNil(arrow(120, 80, sent: Reading.fingerPrick), "one finger-prick has no direction")
        XCTAssertNil(Feed(source: .cloud, readings: [Reading(at: t0, mgDl: 90, trend: 0)]).trend(now: now), "too old")
    }

    func testCloudRowsCarryTheArrow() throws {
        let rows = try CloudFeed.parse(Data(#"[{"ts":"2026-12-31T10:00:00+00:00","mg_dl":90,"trend":-1},{"ts":"2026-12-31T10:01:00.123456+00:00","mg_dl":89,"trend":9}]"#.utf8))
        XCTAssertEqual(rows.map(\.trend), [-1, Reading.fingerPrick])
    }

    func testAMealAndItsInsulinAreSavedTogetherOrNotAtAll() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        var book = try Logbook(file: file)
        XCTAssertThrowsError(try book.save([LogEntry(at: t0, kind: .carb, value: 45), LogEntry(at: t0, kind: .insulin, value: 450)]))
        XCTAssertTrue(try Logbook(file: file).entries.isEmpty)
        try book.save([LogEntry(at: t0, kind: .carb, value: 45), LogEntry(at: t0, kind: .insulin, value: 4.5)])
        XCTAssertEqual(try Logbook(file: file).entries.count, 2)
    }

    func testEachAccountHasItsOwnLogbook() {
        XCTAssertNil(Source.cloud.logbookName(user: nil))
        XCTAssertNotEqual(Source.cloud.logbookName(user: UUID()), Source.cloud.logbookName(user: UUID()))
        XCTAssertNotEqual(Source.cloud.logbookName(user: UUID()), Source.sample.logbookName(user: UUID()))
    }

    func testRestoringKeepsWhatIsHereAndAddsNothingTwice() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        var book = try Logbook(file: file)
        try book.save(LogEntry(at: t0, kind: .carb, value: 45))
        let backup = try Data(contentsOf: file)
        try book.save(LogEntry(at: t0, kind: .insulin, value: 4))
        try book.save(Logbook.read(backup: backup))
        XCTAssertEqual(book.entries.count, 2)
        XCTAssertThrowsError(try Logbook.read(backup: Data("[]".utf8)))
        XCTAssertThrowsError(try Logbook.read(backup: Data("not a logbook".utf8)))
    }
}
