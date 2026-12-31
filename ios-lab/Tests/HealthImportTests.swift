import XCTest
@testable import SukoonCore

final class HealthImportTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)
    private let mfp = "com.myfitnesspal.mfp"
    private func row(_ source: String, _ path: WritableKeyPath<LogEntry, Double?>, _ amount: Double, at: Date? = nil, hours: Double = 0, _ name: String? = nil) -> HealthImport.Nutrient {
        let at = at ?? noon
        return .init(source: source, from: at, to: at.addingTimeInterval(hours * 3600), path: path, amount: amount, name: name)
    }

    func testOneMomentIsOneMeal() {
        let meals = HealthImport.meals([row(mfp, \.value, 40, "Rice"), row(mfp, \.value, 12.34, "Beans"), row(mfp, \.kcal, 300, "Rice"),
                                        row("other", \.value, 52, at: noon.addingTimeInterval(300)), // passed on
                                        row(mfp, \.value, 200, at: noon.addingTimeInterval(7200), hours: 12)]) // a day's total
        XCTAssertEqual(meals.count, 1)
        XCTAssertEqual(meals[0].value, 52.3)
        XCTAssertEqual(meals[0].kcal, 300)
        XCTAssertEqual(meals[0].note, "Rice, Beans")
    }

    func testTwiceAddsNothingAndDeletedStaysGone() {
        let since = noon.addingTimeInterval(-86_400)
        let found = HealthImport.meals([row(mfp, \.value, 40), row(mfp, \.value, 20, at: noon.addingTimeInterval(3600))])
        let first = HealthImport.changes(found: found, log: [], seen: [], since: since)
        XCTAssertEqual(first.added, 2)
        let again = HealthImport.changes(found: found, log: first.save, seen: first.seen, since: since)
        XCTAssertTrue(again.save.isEmpty && again.gone.isEmpty)
        // You deleted one in Sukoon.
        XCTAssertTrue(HealthImport.changes(found: found, log: [first.save[0]], seen: first.seen, since: since).save.isEmpty)
        // It was removed in MyFitnessPal.
        XCTAssertEqual(HealthImport.changes(found: [found[0]], log: first.save, seen: first.seen, since: since).gone.map(\.id), [found[1].id])
        // Nothing at all may only mean reading isn't allowed.
        XCTAssertTrue(HealthImport.changes(found: [], log: first.save, seen: first.seen, since: since).gone.isEmpty)
    }

    func testAChangedMealKeepsYourTime() {
        var mine = HealthImport.meals([row(mfp, \.value, 40)])[0]
        mine.at = noon.addingTimeInterval(-1800); mine.timeSet = true
        let change = HealthImport.changes(found: HealthImport.meals([row(mfp, \.value, 55)]), log: [mine], seen: [mine.id], since: noon.addingTimeInterval(-86_400))
        XCTAssertEqual(change.save.first?.value, 55)
        XCTAssertEqual(change.save.first?.at, mine.at)
        XCTAssertEqual(change.added, 0)
    }
}
