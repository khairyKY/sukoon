import Foundation
import XCTest
@testable import SukoonCore

final class AITests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: 3 * 3600)!
    private let now = ISO8601DateFormatter().date(from: "2026-10-02T12:00:00Z")!

    // Thirty hours at one reading per minute, with a high and a low.
    private var readings: [Reading] {
        (0..<(30 * 60)).reversed().map { minutesAgo in
            let mgDl: Int
            switch minutesAgo {
            case 110...130: mgDl = 250
            case 1190...1200: mgDl = 60
            default: mgDl = 100
            }
            return Reading(at: now.addingTimeInterval(-Double(minutesAgo) * 60), mgDl: mgDl, trend: 0)
        }
    }

    func testDataBriefCarriesLatestBothWindowsDaysAndLogbook() {
        let meal = LogEntry(at: now.addingTimeInterval(-3 * 3600), kind: .carb, value: 60, note: "koshari")
        let brief = AiPrompts.dataBrief(readings, events: [meal], now: now, timeZone: zone)

        XCTAssertTrue(brief.contains("LATEST: 100 mg/dL, trend steady, 0 min ago"), brief)
        XCTAssertTrue(brief.contains("DATA SOURCE: REAL"), brief)
        XCTAssertTrue(brief.contains("LAST 24H: mean"), brief)
        XCTAssertTrue(brief.contains("lowest 60 at") && brief.contains("highest 250 at"), brief)
        XCTAssertTrue(brief.contains("PER DAY"), brief)
        XCTAssertTrue(brief.contains("60 g carbs · koshari"), brief)
        XCTAssertTrue(brief.contains("13:00 210"), brief)
        XCTAssertLessThan(brief.utf16.count, 6_000)
    }

    func testEmptyDataBrief() {
        let brief = AiPrompts.dataBrief([], events: [], now: now, timeZone: zone)
        XCTAssertTrue(brief.contains("No glucose readings recorded yet."))
        XCTAssertTrue(brief.contains("(nothing logged)"))
    }

    func testDataBriefUsesSimulatedReadingsOnlyWhenThereAreNoRealReadings() {
        let real = Reading(at: now.addingTimeInterval(-60), mgDl: 100, trend: 0)
        let demo = Reading(at: now, mgDl: 250, trend: 0)
        let mixed = AiPrompts.dataBrief([real, demo], events: [], now: now, timeZone: zone,
                                        sources: ["LIBRE_BLE", "SIMULATED"])
        XCTAssertTrue(mixed.contains("DATA SOURCE: REAL (their libre ble)"))
        XCTAssertTrue(mixed.contains("LATEST: 100 mg/dL"))
        XCTAssertFalse(mixed.contains("250 at"))

        let demoOnly = AiPrompts.dataBrief([demo], events: [], now: now, timeZone: zone, sources: ["SIMULATED"])
        XCTAssertTrue(demoOnly.contains("DATA SOURCE: DEMO"))
        XCTAssertTrue(demoOnly.contains("LATEST: 250 mg/dL"))
    }

    func testCarbEstimateParsesPlainAndFencedJSONAndRejectsNonsense() throws {
        let json = #"{"title":"Koshari","carbs_g":92.4,"items":[{"name":"rice & pasta","carbs_g":80},{"name":"lentils","carbs_g":12}],"confidence":"medium","note":"portion size"}"#
        let estimate = try CarbEstimate.parse("```json\n\(json)\n```")
        XCTAssertEqual(estimate, try CarbEstimate.parse(json))
        XCTAssertEqual(estimate.carbsGrams, 92)
        XCTAssertEqual(estimate.title, "Koshari")
        XCTAssertEqual(estimate.items, [.init(name: "rice & pasta", carbsGrams: 80), .init(name: "lentils", carbsGrams: 12)])
        XCTAssertThrowsError(try CarbEstimate.parse(#"{"carbs_g": 5000}"#))
    }

    func testGeminiRequestRolesAndPhotoOnLastTurn() throws {
        let turns = [
            ChatTurn(fromUser: true, text: "q1"),
            ChatTurn(fromUser: false, text: "a1"),
            ChatTurn(fromUser: true, text: "q2"),
        ]
        let body = try GeminiClient.requestBody(
            systemPrompt: "sys", turns: turns, images: [Data([1, 2, 3])], jsonOutput: true
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let contents = try XCTUnwrap(json["contents"] as? [[String: Any]])
        XCTAssertEqual(contents.compactMap { $0["role"] as? String }, ["user", "model", "user"])
        let parts = contents.map { $0["parts"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(parts.map(\.count), [1, 1, 2])
        let photo = try XCTUnwrap(parts.last?.last?["inline_data"] as? [String: String])
        XCTAssertEqual(photo["data"], "AQID")
        let config = try XCTUnwrap(json["generationConfig"] as? [String: Any])
        XCTAssertEqual(config["responseMimeType"] as? String, "application/json")
        let thinking = try XCTUnwrap(config["thinkingConfig"] as? [String: Int])
        XCTAssertEqual(thinking["thinkingBudget"], 0)
    }

    func testGeminiRequestKeepsKeyInHeader() throws {
        let body = try GeminiClient.requestBody(systemPrompt: "sys", turns: [], thinkingOff: false)
        let request = try GeminiClient.request(model: GeminiClient.MODELS[0], key: "test-key", body: body, stream: true)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.httpBody, body)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "test-key")
        XCTAssertEqual(request.url?.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-latest:streamGenerateContent?alt=sse")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(json["generationConfig"])
    }

    func testGeminiReplySkipsThoughtsAndMapsErrors() throws {
        let reply = #"{"candidates":[{"content":{"parts":[{"text":"thinking…","thought":true},{"text":"You were steady."}]}}]}"#
        XCTAssertEqual(try GeminiClient.replyText(reply), "You were steady.")
        let badKey = #"{"error":{"message":"API key not valid."}}"#
        XCTAssertEqual(GeminiClient.errorText(code: 400, response: badKey), "ai_err_bad_key")
        XCTAssertEqual(GeminiClient.errorText(code: 503, response: ""), "ai_err_busy")
        XCTAssertNil(try GeminiClient.replyText(#"{"candidates":[]}"#))
    }

    func testGeminiStreamPartPreservesSpacesAndSkipsBadLines() {
        let chunk = #"{"candidates":[{"content":{"parts":[{"text":" next "}]}}]}"#
        XCTAssertEqual(GeminiClient.streamPart("data: " + chunk), " next ")
        XCTAssertEqual(GeminiClient.streamPart("data: [DONE]"), "")
        XCTAssertEqual(GeminiClient.streamPart("event: message"), "")
    }

    // The Android live API test is omitted. These tests use no network or credentials.

    func testNutritionLabelBecomesValuesPer100Grams() throws {
        let json = #"{"name":"Molto Magnum","per100g":{"carbs":48.5,"fiber":1.2,"sugar":22,"protein":6,"fat":21,"kcal":410},"serving_g":60}"#
        let facts = try XCTUnwrap(NutritionLabel.parse(json))
        XCTAssertEqual(facts.name, "Molto Magnum")
        XCTAssertEqual(facts.per100, [48.5, 1.2, 22, 6, 21, 410])
        XCTAssertEqual(try XCTUnwrap(facts.servingGrams), 60, accuracy: 0)
    }

    func testNutritionLabelRequiresCarbsAndDefaultsOtherValuesToZero() throws {
        let facts = try XCTUnwrap(NutritionLabel.parse(#"{"per100g":{"carbs":12}}"#))
        XCTAssertEqual(facts.per100, [12, 0, 0, 0, 0, 0])
        XCTAssertNil(NutritionLabel.parse(#"{"per100g":{"carbs":null,"kcal":200}}"#))
        XCTAssertNil(NutritionLabel.parse(#"{"error":"not a label"}"#))
        XCTAssertNil(NutritionLabel.parse(#"{"per100g":{"carbs":140}}"#))
        XCTAssertNil(NutritionLabel.parse("sorry"))
    }

    func testVoiceEntriesAreTypedRoundedAndRangeChecked() throws {
        let json = """
            ```json
            {"entries": [
              {"type": "carbs", "amount": 84.6, "name": "كشري", "estimated": true, "protein_g": 18, "fat_g": 12, "kcal": 520},
              {"type": "rapid", "amount": 6.3},
              {"type": "long", "amount": 20},
              {"type": "activity", "amount": 60, "activity": "STRENGTH", "effort": "HARD"},
              {"type": "carbs", "amount": 15, "name": "juice", "treatment": true},
              {"type": "rapid", "amount": null},
              {"type": "rapid", "amount": 400},
              {"type": "note", "name": "felt shaky"}
            ]}
            ```
            """
        let entries = try VoiceLog.parse(json)
        XCTAssertEqual(entries.map(\.type), [.carb, .insulin, .basal, .activity, .carb, .note])
        guard entries.count == 6 else { return }
        XCTAssertEqual(try XCTUnwrap(entries[0].amount), 85, accuracy: 1e-9)
        XCTAssertTrue(entries[0].estimated)
        XCTAssertEqual(try XCTUnwrap(entries[0].protein), 18, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(entries[1].amount), 6.5, accuracy: 1e-9)
        XCTAssertEqual(entries[3].name, "STRENGTH")
        XCTAssertEqual(entries[3].effort, "HARD")
        XCTAssertTrue(entries[4].treatment)
        XCTAssertEqual(entries.filter { $0.type == .insulin }.count, 1)
    }

    func testVoiceEntriesDropEstimatedInsulin() throws {
        let json = #"{"entries":[{"type":"rapid","amount":6,"estimated":true},{"type":"long","amount":20,"estimated":true}]}"#
        XCTAssertTrue(try VoiceLog.parse(json).isEmpty)
    }

    func testMealPhotoSizesAndQuality() {
        XCTAssertEqual(MealPhoto.sampleSize(width: 4096, height: 3072), 4)
        XCTAssertEqual(MealPhoto.sampleSize(width: 2047, height: 1000), 1)
        let scaled = MealPhoto.scaledSize(width: 1200, height: 800)
        XCTAssertEqual(scaled.width, 1024)
        XCTAssertEqual(scaled.height, 682)
        let unchanged = MealPhoto.scaledSize(width: 800, height: 1024)
        XCTAssertEqual(unchanged.width, 800)
        XCTAssertEqual(unchanged.height, 1024)
        XCTAssertEqual(MealPhoto.jpegQuality, 80)
    }

    func testMarkdownStripsMarksAndKeepsStyles() {
        let output = markdown("## Your night\nLows at **03:10**, *twice*.\n\n- one\n* two\n2) three")
        XCTAssertEqual(output.text, "Your nightLows at 03:10, twice. •\u{2002}one•\u{2002}two2.\u{2002}three")
        let text = output.text as NSString
        func fragments(_ style: Markdown.SpanStyle) -> [String] {
            output.spanStyles.filter { $0.style == style }.map { span in
                text.substring(with: NSRange(location: span.range.lowerBound, length: span.range.count))
            }
        }
        XCTAssertEqual(fragments(.semiBold), ["Your night", "03:10"])
        XCTAssertEqual(fragments(.italic), ["twice"])
        XCTAssertEqual(output.paragraphStyles.count, 6)
    }

    func testHalfStreamedBoldHidesItsStars() {
        let output = markdown("Your average is **142")
        XCTAssertEqual(output.text, "Your average is 142")
        XCTAssertTrue(output.spanStyles.isEmpty)
        XCTAssertEqual(markdown("5 * 3 stays").text, "5 * 3 stays")
    }
}
