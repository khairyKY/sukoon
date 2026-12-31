import XCTest
@testable import SukoonCore

final class EstimateTests: XCTestCase {
    func testPhotoKeepsEachRange() throws {
        let e = try Estimate.photo("""
        ```json
        {"title":"Lunch","carbs_g":65,"protein_g":13,"items":[{"name":"Koshari","carbs_g":60,"min_g":50,"max_g":75,"portion":"a small plate"},
         {"name":"Salad","carbs_g":5,"min_g":3,"max_g":8}],"confidence":"medium","note":"Oil can't be seen"}
        ```
        """)
        XCTAssertEqual(e.foods.map(\.carbs), [60, 5])
        XCTAssertEqual(e.foods[0].portion, "a small plate")
        XCTAssertEqual(Estimate.range(e.foods), 53...83)
        XCTAssertEqual(e.doubt, "Oil can't be seen")
        var foods = e.foods
        foods[0].fix(70)
        XCTAssertFalse(foods[0].guessed)
        XCTAssertEqual(foods[0].carbs, 70, accuracy: 0.001)
        XCTAssertEqual(Estimate.range(foods), 73...78)
    }

    func testABadRangeIsDropped() throws {
        let e = try Estimate.photo(#"{"title":"Rice","carbs_g":45,"items":[{"name":"Rice","carbs_g":45,"min_g":50,"max_g":60}]}"#)
        XCTAssertNil(e.foods[0].range)
        XCTAssertNil(Estimate.range(e.foods))
    }

    func testADoseIsOnlyRepeatedBack() throws {
        let e = try Estimate.words(#"{"entries":[{"type":"carbs","amount":60,"name":"koshari","estimated":true,"min_g":45,"max_g":80},{"type":"carbs","amount":15,"name":"bread","estimated":false},{"type":"rapid","amount":6,"estimated":false},{"type":"rapid","amount":4,"estimated":true},{"type":"carbs","amount":12,"name":"juice","treatment":true}]}"#, unnamed: "Meal")
        XCTAssertEqual(e.foods.map(\.guessed), [true, false])
        XCTAssertEqual(Estimate.range(e.foods), 60...95)
        XCTAssertEqual(e.said.map(\.type), [.insulin, .carb]) // the guessed dose is gone
        XCTAssertEqual(e.said.first?.amount, 6)
    }
}
