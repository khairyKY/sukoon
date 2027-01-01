import Foundation
import XCTest
@testable import SukoonCore

/// Android's DoseTest, MealChangeTest, CalibratorTest and RatioLearnerTest cases, then what only the iPhone checks.
final class DoseTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-10-08T15:00:00Z")!
    private let utc = TimeZone(secondsFromGMT: 0)!
    private func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
    private var settings: DoseSettings {
        var s = DoseSettings()
        s.enabled = true; s[.lunch] = 12; s.correctionFactor = 50; s.step = 0.5
        return s
    }
    private func advise(_ carbs: Double?, _ glucose: Int?, _ trend: TrendDirection? = .steady, onBoard: Double = 0, s: DoseSettings? = nil) -> DoseAdvice? {
        Dose.advise(s ?? settings, slot: .lunch, carbs: carbs, glucose: glucose, trend: trend, onBoard: onBoard, now: now)
    }

    func testMealAndCorrection() {
        XCTAssertEqual(advise(45, 160)?.suggestion?.units, 4.5)
        XCTAssertEqual(advise(45, 160)?.suggestion?.correctionUnits, 1)
        let busy = advise(45, 160, onBoard: 3)?.suggestion
        XCTAssertEqual(busy?.correctionUnits, 0) // insulin working offsets the correction, never the meal
        XCTAssertEqual(busy?.units, 3.5)
        XCTAssertEqual(advise(45, 90)?.suggestion?.units, 3)
        XCTAssertEqual(advise(nil, 80, .rising)?.suggestion?.units, 0)
        var small = settings
        small.maxDose = 8
        XCTAssertEqual(advise(200, 300, s: small)?.suggestion?.units, 8)
        XCTAssertEqual(advise(200, 300, s: small)?.suggestion?.capped, true)
    }

    func testLowsComeFirst() {
        XCTAssertEqual(advise(45, 65), .treatLowFirst(glucose: 65))
        XCTAssertEqual(advise(45, 95, .falling), .treatLowFirst(glucose: 95))
        XCTAssertNil(advise(45, 160, s: DoseSettings()))
        let low = ago(20)
        XCTAssertEqual(Dose.lowAt([(ago(40), 70), (low, 66), (now, 76)], now: now), low)
        XCTAssertNil(Dose.lowAt([(ago(300), 55), (now, 76)], now: now))
        XCTAssertEqual(Dose.advise(settings, slot: .lunch, carbs: 30, glucose: 76, trend: .steady, onBoard: 0, lowAt: low, now: now), .afterLow(at: low, until: low.addingTimeInterval(7200)))
        XCTAssertNil(Dose.correction(settings, glucose: 220, trend: .steady, readingAt: now, now: now, top: 180, onBoard: 0, lastCarbsAt: nil, slot: .lunch, lowAt: low))
    }

    func testStartingPoints() {
        let logbook = DoseFormulas(completeDays: 4, totalDailyDose: 40, gramsPerUnit500: 12.5, mgDlPerUnit1800: 45)
        XCTAssertEqual(StartingPoints.suggest(logbook, Profile(weightKg: 80))?.source, .logbook)
        let weight = StartingPoints.suggest(nil, Profile(weightKg: 80, ageYears: 30))
        XCTAssertEqual(weight?.ratio, 12.5)
        XCTAssertEqual(weight?.factor, 45)
        XCTAssertEqual(StartingPoints.suggest(nil, Profile())?.source, .common)
        XCTAssertEqual(StartingPoints.suggest(nil, Profile(weightKg: 50, ageYears: 14))?.factor, 35)
        XCTAssertNil(StartingPoints.suggest(nil, Profile(ageYears: 9)))
    }

    func testStepMovesTwentyPercentAtMost() {
        XCTAssertEqual(RatioLearner.step(nil, 10), 10)
        XCTAssertEqual(RatioLearner.step(15, 10), 12)
        XCTAssertEqual(RatioLearner.step(12, 11), 11)
    }

    func testALowIsNeverRaised() {
        let c = Calibrator.fit([CalibrationPair(at: ago(60), raw: 100, meter: 120, trend: .steady)], now: now).calibration!
        XCTAssertEqual([64, 54, 70].map(c.apply), [64, 54, 90])
        XCTAssertEqual(Calibration(slope: 3, intercept: 0, pairsUsed: 1).apply(100), 100) // a broken saved fit changes nothing
        // No arrow with the reading: not known to be steady, so not used.
        let prick = LogEntry(at: ago(60), kind: .fingerstick, value: 120)
        XCTAssertTrue(Calibrator.pairs([prick], raw: [Reading(at: ago(60), mgDl: 100)]).isEmpty)
        XCTAssertTrue(Calibrator.pairs([prick], raw: [Reading(at: ago(66), mgDl: 100, trend: 0)]).isEmpty)
        XCTAssertEqual(Calibrator.pairs([prick], raw: [Reading(at: ago(62), mgDl: 100, trend: 0)]).count, 1)
    }

    // MARK: every answer Android gave, for the same inputs (Tests/android-results.json, made by running Android's own code)

    private func rows(_ name: String) throws -> [[Any]] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("android-results.json")
        let all = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        let rows = all[name] as! [[Any]]
        XCTAssertGreaterThan(rows.count, 10)
        return rows
    }
    private func d(_ x: Any) -> Double? { (x as? NSNumber)?.doubleValue }
    private func i(_ x: Any) -> Int? { (x as? NSNumber)?.intValue }
    private let t0 = ISO8601DateFormatter().date(from: "2026-12-10T00:00:00Z")!
    private func at(_ minute: Int) -> Date { t0.addingTimeInterval(Double(minute) * 60) }
    private func trend(_ x: Any) -> TrendDirection? { i(x).flatMap(TrendDirection.init(code:)) }
    private func dose(_ x: Any) -> DoseSettings {
        let v = x as! [Any]
        var s = DoseSettings()
        s.enabled = true; s[.lunch] = d(v[0]); s.correctionFactor = d(v[1]); s.target = i(v[2])!; s.maxDose = d(v[3])!; s.step = d(v[4])!; s.afterLowMinutes = i(v[5])!
        return s
    }
    private func same(_ a: Double?, _ b: Double?, _ row: Any, line: UInt = #line) {
        if let a, let b { XCTAssertEqual(a, b, accuracy: 1e-6, "\(row)", line: line) } else { XCTAssertTrue(a == nil && b == nil, "\(row)", line: line) }
    }
    private func check(_ advice: DoseAdvice?, _ expected: Any, _ row: Any, line: UInt = #line) {
        let e = expected as! [Any]
        switch (advice, e[0] as! String) {
        case (nil, "none"): break
        case (.treatLowFirst(let g)?, "low"): XCTAssertEqual(g, i(e[1]), "\(row)", line: line)
        case (.afterLow(let low, let until)?, "after"): XCTAssertEqual([low, until], [at(i(e[1])!), at(i(e[2])!)], "\(row)", line: line)
        case (.suggestion(let s)?, "dose"):
            same(s.units, d(e[1]), row, line: line); same(s.mealUnits, d(e[2]), row, line: line); same(s.correctionUnits, d(e[3]), row, line: line); same(s.onBoardUsed, d(e[4]), row, line: line)
            XCTAssertEqual(s.capped, i(e[5]) == 1, "\(row)", line: line)
        default: XCTFail("\(String(describing: advice)) for \(row)", line: line)
        }
    }

    func testAdviceIsAndroids() throws {
        let changes: [DoseChange?] = [nil, DoseChange(.afterWorkout, mealFactor: 0.5, correctionFactor: 0.5), DoseChange(.inWorkout, correctionFactor: 0.5), DoseChange(.suhoor, mealFactor: 1 - 30.0 / 100)]
        for r in try rows("advise") {
            check(Dose.advise(dose(r[0]), slot: .lunch, carbs: d(r[1]), glucose: i(r[2]), trend: trend(r[3]), onBoard: d(r[4])!, lowAt: i(r[5]).map(at), now: at(600), change: changes[i(r[6])!]), r[7], r)
        }
        for r in try rows("correction") {
            let s = Dose.correction(dose(r[0]), glucose: i(r[1]), trend: trend(r[2]), readingAt: at(600 - i(r[3])!), now: at(600), top: i(r[4])!, onBoard: d(r[5])!, lastCarbsAt: i(r[6]).map(at), slot: .lunch, lowAt: i(r[8]).map(at), lastInsulinAt: i(r[7]).map(at))
            check(s.map(DoseAdvice.suggestion), r[9], r)
        }
        for r in try rows("meal") {
            let s = Dose.mealDose(dose(r[0]), carbs: d(r[1])!, mealAt: at(i(r[2])!), insulinSince: i(r[3]) == 1, glucose: i(r[4]), trend: trend(r[5]), readingAt: at(600 - i(r[6])!), now: at(600), onBoard: d(r[7])!, slot: .lunch, lowAt: i(r[8]).map(at))
            check(s.map(DoseAdvice.suggestion), r[9], r)
        }
    }

    func testAChangedMealIsAndroids() throws {
        for r in try rows("changed") {
            let g = MealChange.assess(planned: d(r[0])!, eaten: d(r[1])!, dose: d(r[2])!, doseAt: at(i(r[3])!), mealAt: at(i(r[4])!), now: at(600), ratio: d(r[5]), factor: d(r[6]), glucose: i(r[7]),
                                      action: InsulinAction(peakMinutes: i(r[8])!, durationMinutes: i(r[9])!), step: d(r[10])!, lowSince2h: i(r[11]) == 1)
            guard let e = r[12] as? [Any] else { XCTAssertNil(g, "\(r)"); continue }
            same(g?.gapUnits, d(e[0]), r); same(g?.stillActing, d(e[1]), r); same(g?.topUpUnits, d(e[5]), r)
            XCTAssertEqual(g?.ahead, i(e[2]), "\(r)"); XCTAssertEqual(g?.by, at(i(e[3])!), "\(r)"); XCTAssertEqual(g?.coverCarbs, i(e[4]), "\(r)")
        }
    }

    func testModesAreAndroids() throws {
        for r in try rows("modes") {
            let n = at(i(r[2])!), f = FastingSettings(on: i(r[0]) == 1, suhoorEnds: i(r[1])!, iftar: 17 * 3600 + 40 * 60)
            var m = Modes.active(now: n, zone: utc, manualWorkoutUntil: i(r[4]).map(at), manualWorkoutStart: i(r[3]).map(at), events: [], fasting: f)
            let c = Modes.doseChange(m, now: n, mealAt: i(r[5]).map(at), zone: utc, afterWorkoutCutPercent: i(r[6])!)
            if i(r[7]) == 1 { m.mealWatchUntil = n.addingTimeInterval(3600) }
            XCTAssertEqual(Modes.alarmSettings(AlarmSettings(), m).low, i(r[8]), "\(r)")
            guard let e = r[9] as? [Any] else { XCTAssertNil(c, "\(r)"); continue }
            let names: [DoseChange.Reason: String] = [.afterWorkout: "AFTER_WORKOUT", .inWorkout: "IN_WORKOUT", .suhoor: "SUHOOR"]
            XCTAssertEqual(c.flatMap { names[$0.reason] }, e[0] as? String, "\(r)")
            same(c?.mealFactor, d(e[1]), r); same(c?.correctionFactor, d(e[2]), r)
            XCTAssertEqual(c?.mealCutPercent, i(e[3]), "\(r)")
        }
    }

    func testCalibrationIsAndroids() throws {
        for r in try rows("calibration") {
            let pairs = (r[0] as! [[Any]]).map { CalibrationPair(at: at(i($0[0])!), raw: i($0[1])!, meter: i($0[2])!, trend: trend($0[3])!) }
            let f = Calibrator.fit(pairs, now: at(600))
            XCTAssertEqual(f.skipped.count, i(r[1]), "\(r)")
            guard let e = r[2] as? [Any] else { XCTAssertNil(f.calibration, "\(r)"); continue }
            same(f.calibration?.slope, d(e[0]), r); same(f.calibration?.intercept, d(e[1]), r)
            XCTAssertEqual(f.calibration?.pairsUsed, i(e[2]), "\(r)")
            XCTAssertEqual([41, 55, 69, 70, 95, 150, 260, 480].map { f.calibration!.apply($0) }, (e[3] as! [Any]).compactMap(i), "\(r)")
        }
    }

    func testLearningIsAndroids() throws {
        for (k, r) in try rows("learning").enumerated() {
            let ids = Dictionary(uniqueKeysWithValues: (r[0] as! [[Any]]).map { (i($0[3])!, UUID()) })
            let events = (r[0] as! [[Any]]).map { e -> LogEntry in
                var x = LogEntry(id: ids[i(e[3])!]!, at: at(i(e[1])!), kind: .init(rawValue: e[0] as! String)!, value: d(e[2]), mealId: i(e[4]).flatMap { ids[$0] }, treatment: i(e[6]) == 1)
                x.fat = d(e[5]); x.summary = i(e[7]) == 1
                return x
            }
            let readings = (r[1] as! [[Any]]).map { Reading(at: at(i($0[0])!), mgDl: i($0[1])!, trend: 0) }
            let rep = RatioLearner.report(readings, events, factor: d(r[2]), timeZone: utc, action: InsulinAction())
            same(rep.factor, d(r[3]), k)
            let meals = r[4] as! [[Any]]
            XCTAssertEqual(rep.meals.map(\.verdict.rawValue), meals.map { $0[1] as! String }, "\(k)")
            for (m, e) in zip(rep.meals, meals) { XCTAssertEqual(m.at, at(i(e[0])!), "\(k)"); same(m.ratio, d(e[2]), k) }
            let learned = r[5] as! [[Any]]
            XCTAssertEqual(rep.learned.map(\.slot.rawValue), learned.map { $0[0] as! String }, "\(k)")
            for (l, e) in zip(rep.learned, learned) { same(l.ratio, d(e[1]), k); same(l.low, d(e[2]), k); same(l.high, d(e[3]), k) }
            if let e = r[6] as? [Any] {
                same(rep.fit?.factor, d(e[0]), k)
                XCTAssertEqual(rep.fit?.meals, i(e[1]), "\(k)"); XCTAssertEqual(rep.fit?.corrections, i(e[2]), "\(k)")
                XCTAssertEqual(rep.fit?.ratios, Dictionary(uniqueKeysWithValues: (e[3] as! [[Any]]).map { (MealSlot(rawValue: $0[0] as! String)!, d($0[1])!) }), "\(k)")
            } else { XCTAssertNil(rep.fit, "\(k)") }
            var mine = DoseSettings()
            mine.enabled = true; mine[.lunch] = 11; mine.correctionFactor = 50
            XCTAssertEqual(RatioLearner.nudge(rep, mine)?.key, r[7] as? String, "\(k)")
            // Nothing from before the day the logbook was whole.
            XCTAssertTrue(RatioLearner.report(readings, events, factor: d(r[2]), timeZone: utc, action: InsulinAction(), from: at(10 * 1440)).meals.allSatisfy { $0.at >= at(10 * 1440) })
        }
    }

    // MARK: only on the iPhone: no number without a whole logbook

    private func gate(_ entries: [LogEntry] = [], _ confirmed: InsulinConfirmed? = nil, meal: LogEntry? = nil, own: Bool = true, madeUp: Bool = false, readings: [Reading]? = nil, at when: Date? = nil) -> DoseBlock? {
        let n = when ?? now, r = readings ?? stride(from: 0.0, to: 300, by: 5).map { Reading(at: n.addingTimeInterval(-$0 * 60), mgDl: 150, trend: 0) }
        return DoseGate.check(own: own, madeUp: madeUp, current: FingerPricks.current(r.max { $0.at < $1.at }, pricks: FingerPricks.of(entries), now: n), readings: r, entries: entries, action: InsulinAction(), settings: settings, confirmed: confirmed, meal: meal, now: n)
    }
    private func confirm(_ entries: [LogEntry] = []) -> InsulinConfirmed { InsulinConfirmed(at: now, entries: entries, action: InsulinAction()) }

    func testNoNumberUntilConfirmed() {
        let dose = LogEntry(at: ago(100), kind: .insulin, value: 4), old = LogEntry(at: ago(301), kind: .insulin, value: 9), basal = LogEntry(at: ago(60), kind: .basal, value: 20)
        XCTAssertEqual(gate([old, dose, basal]), .confirm(doses: [dose], gaps: []))
        XCTAssertNil(gate([old, dose, basal], confirm([old, dose, basal])))
        XCTAssertEqual(gate(own: false, readings: nil), .notYours)
        XCTAssertEqual(gate([], confirm(), madeUp: true), .notYours)
    }

    func testAConfirmationEnds() {
        let dose = LogEntry(at: ago(100), kind: .insulin, value: 4), yes = confirm([dose])
        XCTAssertNil(gate([dose], yes, at: now.addingTimeInterval(600)))
        XCTAssertEqual(gate([dose], yes, at: now.addingTimeInterval(601)), .confirm(doses: [dose], gaps: [])) // old
        XCTAssertEqual(gate([dose], yes, at: now.addingTimeInterval(-60)), .confirm(doses: [dose], gaps: [])) // the clock went back
        XCTAssertEqual(gate([], yes), .confirm(doses: [], gaps: [])) // the dose was deleted
        var less = dose
        less.value = 2
        XCTAssertEqual(gate([less], yes), .confirm(doses: [less], gaps: [])) // or made smaller
        XCTAssertNil(gate([dose, LogEntry(at: now, kind: .insulin, value: 1)], yes)) // one more is counted, not missing
    }

    func testCarbsForALowCountAsALow() {
        let juice = LogEntry(at: ago(30), kind: .carb, value: 15, treatment: true)
        XCTAssertEqual(DoseGate.lowAt([], [juice], now: now), juice.at)
        XCTAssertNil(DoseGate.lowAt([], [LogEntry(at: ago(30), kind: .carb, value: 15)], now: now))
    }

    func testPrayerTimesFromTheSkyStillCutSuhoor() {
        let fajr = now.addingTimeInterval(-10 * 3600 + 42) // 05:00:42
        XCTAssertEqual(Modes.secondOfDay(fajr, timeZone: utc), 5 * 3600)
    }

    func testOldOrMissingReadingsGiveNoNumber() {
        XCTAssertEqual(gate([], confirm(), readings: []), .noReading)
        XCTAssertEqual(gate([], confirm(), readings: [Reading(at: ago(11), mgDl: 150, trend: 0)]), .noReading)
        XCTAssertEqual(gate([], confirm(), readings: [Reading(at: now.addingTimeInterval(60), mgDl: 150, trend: 0)]), .noReading) // from the future
        XCTAssertEqual(gate([LogEntry(at: now.addingTimeInterval(600), kind: .insulin, value: 3)], confirm()), .clock)
        // A hole that could hide a low is named before you confirm.
        let holed = (0...10).map { Reading(at: ago(Double($0)), mgDl: 150, trend: 0) } + [Reading(at: ago(55), mgDl: 150, trend: 0)]
        guard case .confirm(_, let gaps)? = gate(readings: holed) else { return XCTFail() }
        XCTAssertEqual(gaps, [DateInterval(start: ago(120), end: ago(55)), DateInterval(start: ago(55), end: ago(10))])
    }

    func testAMealIsNeverDosedTwice() {
        let meal = LogEntry(at: ago(30), kind: .carb, value: 60)
        XCTAssertNil(gate([meal], confirm([meal]), meal: meal))
        let linked = LogEntry(at: ago(50), kind: .insulin, value: 5, mealId: meal.id), before = LogEntry(at: ago(85), kind: .insulin, value: 2)
        XCTAssertEqual(gate([linked, meal], confirm([linked, meal]), meal: meal), .alreadyDosed(units: 5, at: linked.at))
        XCTAssertEqual(gate([before, linked, meal], confirm(), meal: meal), .alreadyDosed(units: 7, at: linked.at))
        // Dessert, 20 minutes after a dosed lunch: lunch's insulin is lunch's. If lunch was deleted and its dose kept, it may be this meal's.
        let lunch = LogEntry(at: ago(20), kind: .carb, value: 60), its = LogEntry(at: ago(20), kind: .insulin, value: 5, mealId: lunch.id), dessert = LogEntry(at: now, kind: .carb, value: 20)
        XCTAssertNil(gate([lunch, its], confirm([its]), meal: dessert))
        XCTAssertEqual(gate([its], confirm([its]), meal: dessert), .alreadyDosed(units: 5, at: its.at))
        let late = LogEntry(at: ago(61), kind: .carb, value: 60)
        XCTAssertEqual(gate([late], confirm([late]), meal: late), .mealTooOld)
        var imported = LogEntry(at: ago(10), kind: .carb, value: 60)
        imported.source = "app"
        let early = LogEntry(at: ago(150), kind: .insulin, value: 6)
        XCTAssertEqual(gate([early, imported], confirm([early]), meal: imported), .alreadyDosed(units: 6, at: early.at))
    }

    func testTheWholeAnswer() {
        func answer(_ entries: [LogEntry] = [], _ readings: [Reading]? = nil, on: Bool = true, own: Bool = true, madeUp: Bool = false, yes: Bool = true, carbs: Double? = 48) -> DoseAnswer? {
            var s = settings
            s.enabled = on
            for slot in MealSlot.allCases { s[slot] = 12 }
            let r = readings ?? stride(from: 290.0, through: 0, by: -5).map { Reading(at: ago($0), mgDl: 160, trend: 0) }
            return DoseGate.answer(s, carbs: carbs, meal: carbs.map { LogEntry(at: now, kind: .carb, value: $0) }, own: own, madeUp: madeUp, readings: r, entries: entries, action: InsulinAction(), confirmed: yes ? confirm(entries) : nil, timeZone: utc, now: now)
        }
        XCTAssertEqual(answer()?.suggestion?.units, 5)
        XCTAssertEqual(answer(carbs: nil)?.suggestion?.units, 1)
        XCTAssertNil(answer(on: false))
        XCTAssertEqual(answer(own: false), .blocked(.notYours))
        XCTAssertEqual(answer(madeUp: true), .blocked(.notYours))
        XCTAssertEqual(answer([], []), .blocked(.noReading))
        XCTAssertEqual(answer(yes: false), .blocked(.confirm(doses: [], gaps: [])))
        // A low is said before anything is asked, also when only the finger-prick is low.
        XCTAssertEqual(answer([], [Reading(at: now, mgDl: 64, trend: 0)], yes: false), .advice(.treatLowFirst(glucose: 64)))
        XCTAssertEqual(answer([LogEntry(at: ago(3), kind: .fingerstick, value: 58)], yes: false), .advice(.treatLowFirst(glucose: 58)))
        let low = ago(40)
        XCTAssertEqual(answer([LogEntry(at: low, kind: .fingerstick, value: 65)]), .advice(.afterLow(at: low, until: low.addingTimeInterval(7200))))
        // What's still working comes off the correction.
        let busy = answer([LogEntry(at: ago(90), kind: .insulin, value: 6)])?.suggestion
        XCTAssertEqual(busy?.correctionUnits, 0)
        XCTAssertEqual(busy?.units, 4)
    }

    func testSettingsOutsideTheLimitsAreNeverUsed() {
        var s = DoseSettings()
        s[.lunch] = -3; s[.dinner] = .infinity; s.correctionFactor = 0; s.target = 20; s.maxDose = 900; s.step = 0; s.afterLowMinutes = 0
        let good = s.sanitized()
        XCTAssertTrue(good.carbRatio.isEmpty)
        XCTAssertNil(good.correctionFactor)
        XCTAssertEqual([Double(good.target), good.maxDose, good.step, Double(good.afterLowMinutes)], [80, 10, 1, 30])
    }

    func testMealWatchEnds() {
        let until = now.addingTimeInterval(3600)
        XCTAssertEqual(Modes.mealWatch(until: until, start: now, events: [], now: now), until)
        XCTAssertNil(Modes.mealWatch(until: now, start: ago(60), events: [], now: now))
        XCTAssertNil(Modes.mealWatch(until: until, start: ago(10), events: [LogEntry(at: ago(5), kind: .carb, value: 15)], now: now))
        XCTAssertEqual(Modes.mealWatch(until: until, start: ago(10), events: [LogEntry(at: ago(5), kind: .carb, value: 5)], now: now), until)
    }

    /// The raised line goes back by itself: it is worked out from the workout's own end each time, never written over yours.
    func testTheLowLineGoesBackAfterAWorkout() {
        func low(_ minutes: Double) -> Int {
            let at = now.addingTimeInterval(minutes * 60)
            return Modes.alarmSettings(AlarmSettings(), Modes.active(now: at, zone: utc, manualWorkoutUntil: now.addingTimeInterval(3600), manualWorkoutStart: now, events: [])).low
        }
        XCTAssertEqual([low(-1), low(0), low(59), low(60), low(120)], [70, 100, 100, 70, 70])
    }
}
