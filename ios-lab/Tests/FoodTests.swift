import Foundation
import XCTest
@testable import SukoonCore

final class FoodTests: XCTestCase {
    private let t0 = ISO8601DateFormatter().date(from: "2026-10-04T12:00:00Z")!

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    private func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", Int32(number)))!
    }

    private func event(
        _ number: Int, _ kind: LogEntry.Kind, _ minutes: Int, _ value: Double? = nil,
        _ note: String? = nil, source: String? = nil
    ) -> LogEntry {
        var entry = LogEntry(id: id(number), at: at(minutes), kind: kind, value: value, note: note)
        entry.source = source
        return entry
    }

    private func reading(_ minutes: Int, _ mgDl: Int) -> Reading {
        Reading(at: at(minutes), mgDl: mgDl, trend: 0)
    }

    private func food(_ carbs: Double, _ name: String?, protein: Double? = nil) -> EatPlan.VoiceEntry {
        EatPlan.VoiceEntry(.carb, carbs, name, estimated: true, protein: protein)
    }

    func testProductBecomesFoodPer100GramsWithFirstBrand() throws {
        let json = """
        {"code":"6221024","product_name":"Foul medames","brands":"Americana, Halwani","product_quantity":400,
         "nutriments":{"carbohydrates_100g":13,"fiber_100g":5,"proteins_100g":7,"fat_100g":1.5,"energy-kcal_100g":110}}
        """
        let food = try XCTUnwrap(OpenFoodFacts.parse(Data(json.utf8)))
        XCTAssertEqual(food.brand, "Americana")
        XCTAssertEqual(food.packageGrams, 400)
        XCTAssertEqual(food.of(200)[Food.CARBS], 26, accuracy: 1e-9)
        XCTAssertEqual(food.of(200)[Food.KCAL], 220, accuracy: 1e-9)
        let amounts = portions(food)
        XCTAssertEqual(amounts.map(\.label), ["¼", "½", "1"])
        XCTAssertEqual(amounts.map(\.amount), [100, 200, 400])
    }

    func testProductWithoutCarbsIsNotFood() {
        let json = #"{"product_name":"Water","nutriments":{"energy-kcal_100g":0}}"#
        XCTAssertNil(OpenFoodFacts.parse(Data(json.utf8)))
    }

    func testFoodMadeByHandIsCountedInPortions() {
        let bowl = Food(name: "Koshari", per100: [70, 0, 0, 0, 0, 0], own: true)
        XCTAssertEqual(bowl.of(1.5)[Food.CARBS], 105, accuracy: 1e-9)
    }

    func testArabicSpellingsNormalizeTheSameWay() {
        XCTAssertEqual(Dishes.normalize("ملوخيه"), Dishes.normalize("مُلوخيّة"))
        XCTAssertEqual(Dishes.normalize("ارانب"), Dishes.normalize("أرانب"))
    }

    func testDishSearchUsesAliasesAndRequestedLanguage() {
        let json = """
        [{"en":"Molokhia","ar":"ملوخية","aliases":["Jew's mallow"],"per100":[],
          "portion":{"en":"1 bowl","ar":"1 طبق","grams":100}}]
        """
        let data = Data(json.utf8)
        let english = Dishes.search("مُلوخيّة", arabic: false, data: data)
        let arabic = Dishes.search("mallow", arabic: true, data: data)
        XCTAssertEqual(english.map(\.name), ["Molokhia"])
        XCTAssertEqual(english.first?.servingLabel, "bowl")
        XCTAssertEqual(arabic.map(\.name), ["ملوخية"])
        XCTAssertEqual(arabic.first?.servingLabel, "طبق")
    }

    func testUsdaSearchHitIncludesProteinAndPortion() throws {
        let json = """
        {"fdcId":172187,"description":"EGG, WHOLE, COOKED, SCRAMBLED","dataType":"Survey (FNDDS)",
         "foodNutrients":[
           {"nutrientNumber":"203","nutrientName":"Protein","value":10.0},
           {"nutrientNumber":"204","nutrientName":"Total lipid (fat)","value":11.0},
           {"nutrientNumber":"205","nutrientName":"Carbohydrate, by difference","value":1.6},
           {"nutrientNumber":"208","nutrientName":"Energy","value":149}
         ],
         "foodMeasures":[{"disseminationText":"1 large egg","gramWeight":61}]}
        """
        let food = try XCTUnwrap(UsdaFoods.parse(Data(json.utf8)))
        XCTAssertEqual(food.name, "Egg, whole, cooked, scrambled")
        XCTAssertEqual(food.per100, [1.6, 0, 0, 10, 11, 149])
        XCTAssertEqual(try XCTUnwrap(food.servingGrams), 61, accuracy: 1e-9)
        XCTAssertEqual(food.servingLabel, "1 large egg")
        let water = #"{"description":"Water","foodNutrients":[]}"#
        XCTAssertNil(UsdaFoods.parse(Data(water.utf8)))
    }

    func testKeypadKeepsAmountsInBounds() {
        XCTAssertEqual(Keypad.press("0", "4", decimals: true, maxWhole: 2), "4")
        XCTAssertEqual(Keypad.press("4", Keypad.POINT, decimals: true, maxWhole: 2), "4.")
        XCTAssertEqual(Keypad.press("4.", "5", decimals: true, maxWhole: 2), "4.5")
        XCTAssertEqual(Keypad.press("4.5", "5", decimals: true, maxWhole: 2), "4.5")
        XCTAssertEqual(Keypad.press("45", Keypad.POINT, decimals: false, maxWhole: 3), "45")
        XCTAssertEqual(Keypad.press("450", "1", decimals: false, maxWhole: 3), "450")
        XCTAssertEqual(Keypad.press("", Keypad.POINT, decimals: true, maxWhole: 2), "0.")
        XCTAssertEqual(Keypad.press("45", Keypad.DELETE, decimals: false, maxWhole: 3), "4")
    }

    func testEachRapidDoseSitsUnderTheNearestMealInItsWindow() {
        let events = [
            event(5, .insulin, 250, 2),
            event(4, .carb, 200, 60),
            event(3, .insulin, 190, 4),
            event(2, .basal, 5, 18),
            event(1, .insulin, 0, 3),
            event(0, .carb, 0, 45),
        ]
        let groups = groupEntries(events)
        XCTAssertEqual(groups.map(\.main.id), [id(5), id(4), id(2), id(0)])
        XCTAssertEqual(groups.first { $0.main.id == id(4) }?.insulin.map(\.id), [id(3)])
        XCTAssertEqual(groups.first { $0.main.id == id(0) }?.insulin.map(\.id), [id(1)])
    }

    func testMealResponseFindsStartPeakAndReturnToRange() throws {
        let readings = [reading(-5, 120), reading(30, 150), reading(60, 182), reading(85, 170), reading(120, 140)]
        let response = try XCTUnwrap(mealResponse(readings, mealAt: t0, now: at(300)))
        XCTAssertEqual(response.start, 120)
        XCTAssertEqual(response.peak, 182)
        XCTAssertEqual(response.backInRangeAt, at(85))
        XCTAssertFalse(response.stillRising)
        XCTAssertNil(mealResponse([reading(-40, 120), reading(30, 150)], mealAt: t0, now: t0))
    }

    func testRepeatsAreRecentLocalAndDistinct() {
        let events = [
            event(4, .insulin, 40, 4, "Apidra"),
            event(3, .carb, 30, 62, source: "com.myfitnesspal.android"),
            event(2, .insulin, 20, 4, "Apidra"),
            event(1, .fingerstick, 10, 121),
            event(0, .carb, 0, 45, "Breakfast"),
        ]
        XCTAssertEqual(recentRepeats(events).map(\.id), [id(4), id(0)])
        let totals = todayTotals(events, now: t0, zone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(totals.carbs, 107)
        XCTAssertEqual(totals.insulin, 8)
    }

    func testExplicitLinkKeepsDoseWithItsMealWhenTwoMealsShareATime() throws {
        let ten = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-08T10:00:00Z"))
        var first = LogEntry(id: id(1), at: ten, kind: .carb, value: 109)
        first.source = "com.myfitnesspal.android"
        var second = LogEntry(id: id(2), at: ten, kind: .carb, value: 213)
        second.source = "com.myfitnesspal.android"
        let dose = LogEntry(
            id: id(3), at: ten.addingTimeInterval(233 * 60), kind: .insulin, value: 12, mealId: second.id
        )
        let groups = groupEntries([dose, second, first])
        let secondGroup = try XCTUnwrap(groups.first { $0.main.id == second.id })
        let firstGroup = try XCTUnwrap(groups.first { $0.main.id == first.id })
        XCTAssertEqual(secondGroup.insulin, [dose])
        XCTAssertTrue(firstGroup.insulin.isEmpty)
        XCTAssertFalse(groups.contains { $0.main.id == dose.id })
    }

    func testFoodsSaidTogetherAreOnePlateWithTheDose() throws {
        let plan = eatPlan([
            food(30, "ful", protein: 9), food(25, "aish baladi", protein: 4),
            food(0, nil, protein: 12), EatPlan.VoiceEntry(.insulin, 5),
        ], unnamed: "Food")
        XCTAssertEqual(plan.plate.map(\.food.name), ["ful", "aish baladi", "Food"])
        let sums = plateSums(plan.plate)
        XCTAssertEqual(sums[Food.CARBS], 55)
        XCTAssertEqual(sums[3], 25)
        XCTAssertEqual(try XCTUnwrap(plan.insulin), 5)
        XCTAssertEqual(plan.rest, [])
    }

    func testTreatmentBasalMultipleDosesAndDoseWithoutFoodStayInRest() {
        let juice = EatPlan.VoiceEntry(.carb, 15, "juice", treatment: true)
        let basal = EatPlan.VoiceEntry(.basal, 20)
        let plan = eatPlan([
            food(40, "koshari"), juice, basal, EatPlan.VoiceEntry(.insulin, 4), EatPlan.VoiceEntry(.insulin, 2),
        ], unnamed: "Food")
        XCTAssertEqual(plan.plate.count, 1)
        XCTAssertNil(plan.insulin)
        XCTAssertEqual(plan.rest.map(\.amount), [15, 20, 4, 2])

        let onlyDose = eatPlan([EatPlan.VoiceEntry(.insulin, 6)], unnamed: "Food")
        XCTAssertNil(onlyDose.insulin)
        XCTAssertEqual(onlyDose.rest.count, 1)
    }

    func testPhotoFoodsShareNutrientsByCarbsOrBecomeOneFood() throws {
        let two = photoPlate(.init(
            title: "Breakfast", carbsGrams: 60, items: [("bread", 45), ("beans", 15)], proteinGrams: 20, kcal: 400
        ))
        XCTAssertEqual(two.map { $0.sums[Food.CARBS] }, [45, 15])
        XCTAssertEqual(plateSums(two)[3], 20, accuracy: 1e-9)
        XCTAssertEqual(plateSums(two)[Food.KCAL], 400, accuracy: 1e-9)

        let one = photoPlate(.init(title: "Koshari", carbsGrams: 90))
        XCTAssertEqual(one.count, 1)
        let item = try XCTUnwrap(one.first)
        XCTAssertEqual(item.food.name, "Koshari")
        XCTAssertEqual(item.sums[Food.CARBS], 90)
    }

    func testChangingCarbsScalesTheFoodOrGivesZeroCarbFoodItsCarbs() {
        let bread = PlateItem(food: Food(name: "bread", per100: [50, 2, 1, 8, 1, 250]), amount: 100)
        let more = withCarbs(bread, grams: 75)
        XCTAssertEqual(more.amount, 150, accuracy: 1e-9)
        XCTAssertEqual(more.sums[3], 12, accuracy: 1e-9)

        let eggs = portion("eggs", carbs: 0, protein: 12)
        let given = withCarbs(eggs, grams: 2)
        XCTAssertEqual(given.sums[Food.CARBS], 2, accuracy: 1e-9)
        XCTAssertEqual(given.sums[3], 12, accuracy: 1e-9)
    }
}

// Files supplied are ios-lab/Core/Food.swift and ios-lab/Tests/FoodTests.swift.
//
// Public API
// Food stores a food's nutrients, portion information, and lookup key.
// Food.of scales the nutrients to an amount.
// PlateItem stores one food and amount, with computed nutrient totals.
// PlateItem.CarbEstimate carries the photo estimate fields used by photoPlate.
// UsdaFoods builds requests and parses USDA foods.
// UsdaFoods.search builds a USDA search request.
// UsdaFoods.parseSearch parses a USDA search response.
// UsdaFoods.parse parses a USDA search hit.
// OpenFoodFacts builds requests and parses Open Food Facts products.
// OpenFoodFacts.Lookup carries a barcode result and its available metadata.
// OpenFoodFacts.search builds a product search request.
// OpenFoodFacts.lookup builds a barcode request.
// OpenFoodFacts.parseSearch parses product search hits.
// OpenFoodFacts.parseLookup parses a barcode response.
// OpenFoodFacts.parse parses one product.
// MyFoods stores remembered foods and reads the supplied Android foods array.
// MyFoods.all lists remembered foods in recency order.
// MyFoods.search matches remembered food names and brands.
// MyFoods.byCode finds a remembered food by barcode.
// MyFoods.remember stores the latest amount and moves the food to the front.
// MyFoods.encoded produces the remembered-food JSON array.
// portions returns the quick amounts and their label keys.
// Dishes searches a supplied catalog in Arabic and English.
// Dishes.search matches both languages and aliases and returns the requested display language.
// Dishes.normalize folds Arabic spelling variants.
// Nutrients holds a meal's optional nutrients beyond carbs.
// EntryDraft holds the editor's inputs using raw site values and UUID meal IDs.
// Keypad applies the amount pad rules.
// Keypad.press returns the edited amount.
// EntryGroup holds a logbook row and its grouped rapid doses.
// groupEntries groups rapid doses under meals.
// MealResponse holds a meal's glucose response.
// mealResponse finds the start, peak and return to range.
// recentRepeats picks up to three recent distinct local entries.
// UsualMeal holds a recurring meal, its usual carbs and the most recent nearby dose.
// usualMeals finds recurring named meals.
// todayTotals sums carbs and insulin for a local date.
// slowMeal calls the supplied rich-meal rule.
// plateSums totals the plate's nutrients.
// portion makes one portion from a food's nutrient amounts.
// EatPlan holds a plate, an accompanying dose and the remaining entries.
// EatPlan.VoiceEntry carries the spoken entry fields used by eatPlan.
// eatPlan groups spoken foods and one accompanying rapid dose.
// photoPlate turns a photo estimate into one or more foods.
// withCarbs adjusts a plate item to the given carbs.
//
// The source omitted dishes.json and a plate text formatter. The app supplies
// the catalog bytes and formats the food names, amounts and portion keys.
// The source omitted the rich-meal rule and full voice and photo models. The
// app supplies the rule and maps its models to the scoped input types.
// Request execution, retry timing, remote caches, Android preferences, and
// dose suggestions are outside this port. XCTest was not run.
