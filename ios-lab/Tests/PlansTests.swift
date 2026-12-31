import Foundation
import XCTest
@testable import SukoonCore

private let plansUTC = TimeZone(secondsFromGMT: 0)!

private func plansDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}

private func plansID(_ number: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
}

final class BasalReminderTests: XCTestCase {
    private let now = plansDate("2026-10-07T22:00:00Z")

    private func basal(_ hoursAgo: Int, units: Double = 20) -> LogEntry {
        LogEntry(at: now.addingTimeInterval(-Double(hoursAgo) * 3600), kind: .basal, value: units)
    }

    func testNextReminderTime() {
        let at = plansDate("2026-10-07T21:00:00Z")
        XCTAssertEqual(BasalReminder.nextAt(now: at, minuteOfDay: 22 * 60 + 30, timeZone: plansUTC),
                       plansDate("2026-10-07T22:30:00Z"))
        XCTAssertEqual(BasalReminder.nextAt(now: at, minuteOfDay: 20 * 60, timeZone: plansUTC),
                       plansDate("2026-10-08T20:00:00Z"))
        XCTAssertEqual(BasalReminder.nextAt(now: at, minuteOfDay: 21 * 60, timeZone: plansUTC),
                       plansDate("2026-10-08T21:00:00Z"))
    }

    func testRecentBasalCountsAsTaken() {
        XCTAssertTrue(BasalReminder.taken([basal(1)], now: now))
        XCTAssertFalse(BasalReminder.taken([basal(24)], now: now))
        let rapid = LogEntry(at: now.addingTimeInterval(-60), kind: .insulin, value: 4)
        XCTAssertFalse(BasalReminder.taken([rapid], now: now))
    }

    func testLastAmountAndMedianTime() {
        XCTAssertEqual(BasalReminder.lastDose([basal(48, units: 20), basal(24, units: 22)]), 22)
        XCTAssertNil(BasalReminder.lastDose([]))
        let minutes = [21 * 60 + 40, 21 * 60 + 50, 22 * 60 + 5]
        let doses = minutes.enumerated().map { index, minute in
            let day = plansDate("2026-10-0\(index + 1)T00:00:00Z")
            return LogEntry(at: day.addingTimeInterval(Double(minute) * 60), kind: .basal, value: 20)
        }
        XCTAssertEqual(BasalReminder.usualMinute(doses, timeZone: plansUTC), 21 * 60 + 50)
    }
}

final class CheckPlanTests: XCTestCase {
    private let lunch = ["WEEK:LUNCH": 14 * 60 + 30]

    // Thursday is a week day.
    private func t(_ time: String, _ day: String = "2026-10-29") -> Date {
        plansDate("\(day)T\(time):00Z")
    }

    private func meal(_ at: Date, _ grams: Double = 60, _ note: String? = nil) -> LogEntry {
        LogEntry(at: at, kind: .carb, value: grams, note: note)
    }

    private func prick(_ at: Date, _ mgDl: Int) -> LogEntry {
        LogEntry(at: at, kind: .fingerstick, value: Double(mgDl))
    }

    private func plan(_ now: Date, _ events: [LogEntry] = [], fp: Bool = true,
                      settings: CheckSettings = CheckSettings(bedtime: false), sent: [String: Date] = [:]) -> [Due] {
        CheckPlan.plan(now: now, timeZone: plansUTC, events: events, fingerPrickMode: fp,
                       settings: settings, learned: lunch, sent: sent).filter { $0.kind != .dayGaps }
    }

    func testMealTimesUseTheMedianByDayKindAndFixedTimesWin() {
        let events = [t("14:20", "2026-10-26"), t("14:40", "2026-10-27"), t("14:30", "2026-10-28"),
                      t("16:00", "2026-10-24"), t("08:00", "2026-10-28")].map { meal($0) }
        let learned = MealTimes.learned(events, now: t("17:00"), timeZone: plansUTC)
        XCTAssertEqual(learned, ["WEEK:LUNCH": 14 * 60 + 30])
        XCTAssertEqual(MealTimes.times(.week, learned: learned, fixed: ["WEEK:LUNCH": 13 * 60]), [.lunch: 13 * 60])
        XCTAssertTrue(MealTimes.times(.weekend, learned: learned, fixed: [:]).isEmpty)
    }

    func testBeforeMealCheckAndMissingMealQuestion() {
        let due = plan(t("14:00"))
        XCTAssertEqual(due.map(\.kind), [.beforeMeal, .mealMissing])
        XCTAssertEqual(due.map(\.at), [t("14:15"), t("14:50")])
    }

    func testSensorModeKeepsTheMealQuestion() {
        XCTAssertEqual(plan(t("14:00"), fp: false).map(\.kind), [.mealMissing])
    }

    func testLoggedMealReplacesBothWithATwoHourCheck() {
        let due = plan(t("14:10"), [meal(t("14:05"))])
        XCTAssertEqual(due.map(\.kind), [.afterMeal])
        XCTAssertEqual(due.map(\.at), [t("16:05")])
    }

    func testNearbyPrickAnswersBeforeAndAfterMealChecks() {
        XCTAssertFalse(plan(t("14:12"), [prick(t("14:10"), 120)]).contains { $0.kind == .beforeMeal })
        let events = [meal(t("14:00")), prick(t("15:35"), 150)]
        XCTAssertFalse(plan(t("15:40"), events).contains { $0.kind == .afterMeal })
    }

    func testLowRechecksEveryFifteenMinutesUntilRecoveryOrFourChecks() throws {
        let low = prick(t("15:00"), 60)
        let firstChecks = plan(t("15:05"), [low]).filter { $0.kind == .afterLow }
        XCTAssertEqual(firstChecks.count, 1)
        let first = try XCTUnwrap(firstChecks.first)
        XCTAssertEqual(first.at, t("15:15"))
        let secondChecks = plan(t("15:16"), [low], sent: [first.key: t("15:15")]).filter { $0.kind == .afterLow }
        XCTAssertEqual(secondChecks.map(\.at), [t("15:30")])
        XCTAssertFalse(plan(t("15:21"), [low, prick(t("15:20"), 95)]).contains { $0.kind == .afterLow })

        let millis = Int64(t("15:00").timeIntervalSince1970 * 1000)
        let asked = Dictionary(uniqueKeysWithValues: (0...3).map { ("low:\(millis):\($0)", t("15:15")) })
        XCTAssertFalse(plan(t("16:05"), [low], sent: asked).contains { $0.kind == .afterLow })
    }

    func testDailyCapKeepsLowRechecksAndMealQuestions() {
        let sent = Dictionary(uniqueKeysWithValues: (1...3).map { ("bed:x\($0)", t("09:00")) })
        let due = plan(t("14:00"), [prick(t("13:55"), 60)], settings: CheckSettings(bedtime: false, cap: 3), sent: sent)
        XCTAssertEqual(Set(due.map(\.kind)), Set([.afterLow, .mealMissing]))
    }

    func testSentAndExpiredChecksAreDropped() {
        let sent = ["pre:2026-10-29:LUNCH": t("14:15")]
        XCTAssertFalse(plan(t("14:16"), sent: sent).contains { $0.kind == .beforeMeal })
        XCTAssertFalse(plan(t("15:01")).contains { $0.kind == .beforeMeal })
        XCTAssertTrue(plan(t("15:01")).contains { $0.kind == .mealMissing })
    }

    func testEveningGapsExcludeSkippedAndLoggedMeals() {
        func gaps(sent: [String: Date] = [:], events: [LogEntry] = []) -> [Due] {
            CheckPlan.plan(now: t("21:50"), timeZone: plansUTC, events: events, fingerPrickMode: false,
                           settings: CheckSettings(), learned: lunch, sent: sent).filter { $0.kind == .dayGaps }
        }
        XCTAssertEqual(gaps().map(\.gaps), [[.lunch]])
        XCTAssertEqual(gaps().map(\.at), [t("22:00")])
        XCTAssertTrue(gaps(sent: ["no:meal:2026-10-29:LUNCH": t("14:55")]).isEmpty)
        XCTAssertTrue(gaps(events: [meal(t("15:10"))]).isEmpty)
    }

    func testBedtimeCheckInFingerPrickMode() {
        let due = plan(t("23:00"), settings: CheckSettings(bedtimeMinute: 23 * 60 + 30))
        XCTAssertEqual(due.first { $0.kind == .bedtime }?.at, t("23:30"))
    }

    func testUsualMealIsTheMostFrequentAtThatTime() {
        let events = [
            meal(t("14:00", "2026-10-20"), 55, "Ful + bread"),
            meal(t("14:10", "2026-10-21"), 65, "ful + bread"),
            meal(t("14:30", "2026-10-22"), 60, "Ful + bread"),
            meal(t("14:00", "2026-10-23"), 90, "Koshari"),
            meal(t("14:00", "2026-10-24"), 90, "Koshari"),
            meal(t("08:00", "2026-10-24"), 30, "Eggs"),
            meal(t("08:00", "2026-10-25"), 30, "Eggs"),
            meal(t("08:00", "2026-10-26"), 30, "Eggs"),
        ]
        XCTAssertEqual(MealTimes.usual(events, slot: .lunch, now: t("17:00"), timeZone: plansUTC),
                       UsualMeal(note: "Ful + bread", carbs: 60))
        XCTAssertNil(MealTimes.usual(events, slot: .dinner, now: t("17:00"), timeZone: plansUTC))
    }
}

final class DoseCheckTests: XCTestCase {
    private let now = plansDate("2026-10-21T14:00:00Z")

    private func ago(_ minutes: Int) -> Date { now.addingTimeInterval(-Double(minutes) * 60) }

    private func dose(_ minutes: Int, mealId: UUID? = nil) -> LogEntry {
        LogEntry(id: plansID(3), at: ago(minutes), kind: .insulin, value: 6, mealId: mealId)
    }

    private func meal(_ minutes: Int, _ grams: Double = 50) -> LogEntry {
        LogEntry(at: ago(minutes), kind: .carb, value: grams)
    }

    private func line(_ from: Int, _ start: Int, _ end: Int) -> [Reading] {
        stride(from: from, through: 0, by: -5).map { minute in
            let fraction = Double(from - minute) / Double(from)
            let mgDl = Int(Double(start) + Double(end - start) * fraction)
            return Reading(at: ago(minute), mgDl: mgDl, trend: 0)
        }
    }

    func testDoseWhileInRangeWithNoFoodAsksAboutAMeal() {
        let item = dose(30)
        XCTAssertTrue(DoseCheck.noFood(item, events: [item], readings: line(60, 130, 110), now: now))
        XCTAssertFalse(DoseCheck.noFood(item, events: [item, meal(10)], readings: line(60, 130, 110), now: now))
        XCTAssertFalse(DoseCheck.noFood(item, events: [item, meal(80)], readings: line(90, 130, 110), now: now))
        XCTAssertFalse(DoseCheck.noFood(item, events: [item], readings: line(60, 260, 240), now: now))
        XCTAssertFalse(DoseCheck.noFood(dose(30, mealId: plansID(9)), events: [], readings: line(60, 130, 110), now: now))
    }

    func testCorrectionOutcomes() {
        let item = dose(120)
        XCTAssertEqual(DoseCheck.correctionOutcome(item, events: [item], readings: line(130, 260, 165), now: now), .comingDown)
        XCTAssertEqual(DoseCheck.correctionOutcome(item, events: [item], readings: line(130, 260, 245), now: now), .stillHigh)
        XCTAssertEqual(DoseCheck.correctionOutcome(item, events: [item], readings: line(130, 260, 100), now: now), .dropping)
        XCTAssertNil(DoseCheck.correctionOutcome(item, events: [item], readings: line(130, 150, 120), now: now))
        XCTAssertNil(DoseCheck.correctionOutcome(item, events: [item, meal(100)], readings: line(130, 260, 165), now: now))
    }
}

final class MealReminderTests: XCTestCase {
    private let now = plansDate("2026-10-21T13:30:00Z")
    private func at(_ minutesAgo: Int) -> Date { now.addingTimeInterval(-Double(minutesAgo) * 60) }

    private var meal: LogEntry { LogEntry(id: plansID(7), at: at(25), kind: .carb, value: 60) }

    func testMealWithoutLoggedInsulinNeedsAReminder() {
        XCTAssertTrue(MealReminder.needsInsulin(meal, events: [meal], now: now))
    }

    func testInsulinWithinAnHourBeforeAfterOrLinkedCounts() {
        func dose(_ minutesAgo: Int, mealId: UUID? = nil) -> LogEntry {
            LogEntry(at: at(minutesAgo), kind: .insulin, value: 5, mealId: mealId)
        }
        XCTAssertFalse(MealReminder.needsInsulin(meal, events: [meal, dose(70)], now: now))
        XCTAssertFalse(MealReminder.needsInsulin(meal, events: [meal, dose(5)], now: now))
        XCTAssertFalse(MealReminder.needsInsulin(meal, events: [meal, dose(200, mealId: plansID(7))], now: now))
        XCTAssertTrue(MealReminder.needsInsulin(meal, events: [meal, dose(120)], now: now))
    }

    func testSmallSnacksTreatmentsCatchUpsAndOldMealsAreExcluded() {
        var snack = meal
        snack.value = 8
        var treatment = meal
        treatment.treatment = true
        var catchUp = meal
        catchUp.summary = true
        var old = meal
        old.at = at(200)
        XCTAssertFalse(MealReminder.needsInsulin(snack, events: [], now: now))
        XCTAssertFalse(MealReminder.needsInsulin(treatment, events: [], now: now))
        XCTAssertFalse(MealReminder.needsInsulin(catchUp, events: [], now: now))
        XCTAssertFalse(MealReminder.needsInsulin(old, events: [], now: now))
    }
}

final class MorningSummaryTests: XCTestCase {
    private let from = plansDate("2026-10-20T00:00:00Z")
    private var to: Date { from.addingTimeInterval(86_400) }

    private func day(_ mgDl: (Int) -> Int) -> [Reading] {
        stride(from: 0, to: 24 * 60, by: 5).map { minute in
            Reading(at: from.addingTimeInterval(Double(minute) * 60), mgDl: mgDl(minute), trend: 0)
        }
    }

    func testSteadyDay() throws {
        let y = try XCTUnwrap(MorningSummary.yesterday(day { _ in 120 }, from: from, to: to))
        XCTAssertEqual(y, Yesterday(inRange: 100, lows: 0, lowest: nil, highMinutes: 0))
        let words = MorningSummary.words(y)
        XCTAssertEqual(words, [.title(inRange: 100), .noLows, .noHighs])
        XCTAssertEqual(words.map(\.key), ["morning_title", "morning_no_lows", "morning_no_highs"])
    }

    func testLowEpisodesAndMinutesHigh() throws {
        let readings = day { minute in
            switch minute {
            case 135: return 52
            case 120..<150: return 60
            case 600: return 65
            case 900..<1020: return 220
            default: return 120
            }
        }
        let y = try XCTUnwrap(MorningSummary.yesterday(readings, from: from, to: to))
        XCTAssertEqual(y, Yesterday(inRange: 89, lows: 1, lowest: 52, highMinutes: 120))
        let words = MorningSummary.words(y, hasInsight: true)
        XCTAssertEqual(words, [.title(inRange: 89), .lows(count: 1, lowest: 52), .highs(minutes: 120), .insight])
        XCTAssertEqual(words.map(\.key), ["morning_title", "morning_lows", "morning_highs", "morning_insight"])
    }

    func testInsufficientCoverageAndReadingsFromAnotherDay() {
        let readings = day { _ in 120 }
        XCTAssertNil(MorningSummary.yesterday(Array(readings.prefix(5 * 12)), from: from, to: to))
        let tomorrow = readings.map { Reading(at: $0.at.addingTimeInterval(86_400), mgDl: $0.mgDl, trend: $0.trend) }
        XCTAssertNil(MorningSummary.yesterday(tomorrow, from: from, to: to))
    }
}

final class RiseCheckTests: XCTestCase {
    private let now = plansDate("2026-10-29T14:30:00Z")
    private func ago(_ minutes: Int) -> Date { now.addingTimeInterval(-Double(minutes) * 60) }

    private func climb(_ from: Int, _ to: Int) -> [Reading] {
        stride(from: 25, through: 0, by: -1).map { minute in
            Reading(at: ago(minute), mgDl: to - (to - from) * minute / 25)
        }
    }

    private func event(_ kind: LogEntry.Kind, _ minutesAgo: Int, _ value: Double = 50) -> LogEntry {
        LogEntry(at: ago(minutesAgo), kind: kind, value: value)
    }

    private func unexplained(_ readings: [Reading], events: [LogEntry] = [], asked: [Date] = []) -> Bool {
        RiseCheck.unexplained(readings, events: events, now: now, timeZone: plansUTC, asked: asked)
    }

    func testSteadyClimbWithoutExplanationAsks() {
        XCTAssertTrue(unexplained(climb(100, 150)))
    }

    func testSmallFlatteningOrLowRisesAreIgnored() {
        XCTAssertFalse(unexplained(climb(110, 130)))
        XCTAssertFalse(unexplained(climb(70, 115)))
        let peaked = climb(100, 150).map { reading in
            reading.at > ago(12) ? Reading(at: reading.at, mgDl: 150) : reading
        }
        XCTAssertFalse(unexplained(peaked))
    }

    func testFoodInsulinAndWorkoutExplainARise() {
        XCTAssertFalse(unexplained(climb(100, 150), events: [event(.carb, 60)]))
        XCTAssertFalse(unexplained(climb(100, 150), events: [event(.insulin, 30, 4)]))
        XCTAssertFalse(unexplained(climb(100, 150), events: [event(.activity, 120, 60)]))
        XCTAssertTrue(unexplained(climb(100, 150), events: [event(.carb, 200)]))
    }

    func testAtMostTwiceADayAndThreeHoursApart() {
        XCTAssertFalse(unexplained(climb(100, 150), asked: [ago(120)]))
        XCTAssertFalse(unexplained(climb(100, 150), asked: [ago(400), ago(300)]))
        XCTAssertTrue(unexplained(climb(100, 150), asked: [ago(300)]))
    }

    func testStaleReadingIsIgnored() {
        let stale = climb(100, 150).map { Reading(at: $0.at.addingTimeInterval(-900), mgDl: $0.mgDl) }
        XCTAssertFalse(unexplained(stale))
    }
}

final class SupplyTests: XCTestCase {
    private let now = plansDate("2026-10-14T12:00:00Z")

    private func basal(_ daysAgo: Int, _ units: Double) -> LogEntry {
        LogEntry(at: now.addingTimeInterval(-Double(daysAgo) * 86_400), kind: .basal, value: units)
    }

    func testRemainingSubtractsDosesAndPrimingSinceTheCount() {
        let stock = Stock(penUnits: 450, pens: 1, openLeft: 100, at: now.addingTimeInterval(-3 * 86_400 - 60))
        let doses = (0...2).map { basal($0, 20) } + [basal(5, 20)]
        XCTAssertEqual(Supply.remaining(stock, events: doses, kind: .long), 450 + 100 - 3 * 22, accuracy: 1e-9)
        XCTAssertEqual(Supply.remaining(stock, events: doses, kind: .rapid) - 550, 0, accuracy: 1e-9)
    }

    func testDaysLeftRequiresDosesOnThreeDays() throws {
        let doses = (0...6).map { basal($0, 20) }
        let rate = try XCTUnwrap(Supply.perDay(doses, kind: .long, now: now, timeZone: plansUTC))
        XCTAssertEqual(rate, 22, accuracy: 1e-9)
        XCTAssertEqual(Supply.daysLeft(100, perDay: rate), 4)
        XCTAssertNil(Supply.perDay(Array(doses.prefix(2)), kind: .long, now: now, timeZone: plansUTC))
    }

    func testPickupKeepsTheOpenPenAndOpeningStartsItFull() {
        let stock = Stock(penUnits: 300, pens: 2, openLeft: 300, at: now.addingTimeInterval(-86_400))
        let picked = Supply.addPens(stock, remainingNow: 2 * 300 + 120, added: 3, now: now)
        XCTAssertEqual(picked.pens, 5)
        XCTAssertEqual(picked.openLeft, 120, accuracy: 1e-9)
        XCTAssertEqual(Supply.openPen(picked, now: now).openLeft, 300, accuracy: 1e-9)
        XCTAssertEqual(Supply.openPen(picked, now: now).pens, 4)
        let pickup = Pickup(next: plansDate("2026-10-17T00:00:00Z"))
        XCTAssertEqual(Supply.daysToPickup(pickup, today: plansDate("2026-10-14T00:00:00Z"), timeZone: plansUTC), 3)
    }
}

final class ClinicTests: XCTestCase {
    private let today = plansDate("2026-10-14T00:00:00Z")

    private func daysAgo(_ days: Int) -> Date { today.addingTimeInterval(-Double(days) * 86_400) }

    func testLabsAreDueByTheirInterval() throws {
        let labs = [
            LabResult(kind: .hba1c, value: 7.1, date: daysAgo(100)),
            LabResult(kind: .hba1c, value: 6.9, date: daysAgo(30)),
            LabResult(kind: .egfr, value: 110, date: daysAgo(400)),
        ]
        XCTAssertFalse(Clinic.due(.hba1c, labs: labs, today: today, timeZone: plansUTC))
        XCTAssertTrue(Clinic.due(.egfr, labs: labs, today: today, timeZone: plansUTC))
        XCTAssertTrue(Clinic.due(.ldl, labs: labs, today: today, timeZone: plansUTC))
        let latest = try XCTUnwrap(Clinic.latest(labs, timeZone: plansUTC)[.hba1c])
        XCTAssertEqual(latest.value, 6.9, accuracy: 1e-9)
    }

    func testQuestionsFromFindingsAndDueLabs() {
        // The finding inputs carry the attention levels from 4 drifting nights out of 5 and 0 out of 5.
        let insights: [Clinic.Finding] = [
            .basalDrift(medianDrift: 42, attention: true),
            .basalDrift(medianDrift: 5, attention: false),
            .dawnRise(medianRise: 35),
        ]
        let labs = [
            LabResult(kind: .hba1c, value: 7, date: today), LabResult(kind: .egfr, value: 110, date: today),
            LabResult(kind: .uacr, value: 10, date: today), LabResult(kind: .ldl, value: 90, date: today),
        ]
        XCTAssertEqual(Clinic.questions(insights, labs: labs, today: today, timeZone: plansUTC),
                       [AutoQuestion(kind: .basalUp, a: 42), AutoQuestion(kind: .dawn, a: 35)])
        XCTAssertTrue(Clinic.questions([], labs: [], today: today, timeZone: plansUTC).contains(AutoQuestion(kind: .hba1cDue)))
    }
}

final class AlarmLogTests: XCTestCase {
    func testEntriesRoundTripAndSeparatorsAreSanitized() {
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        let fired = AlarmLog.Entry(at: at, type: .low, kind: .fired, mgDl: 64,
                                   sounded: false, screen: true, posted: false, who: "Mum|Dad")
        let expected = AlarmLog.Entry(at: at, type: .low, kind: .fired, mgDl: 64,
                                      sounded: false, screen: true, posted: false, who: "Mum/Dad")
        XCTAssertEqual(AlarmLog.decode(AlarmLog.encode(fired)), expected)
        let snoozed = AlarmLog.Entry(at: at.addingTimeInterval(60), type: .high, kind: .snoozed, minutes: 60)
        XCTAssertEqual(AlarmLog.decode(AlarmLog.encode(snoozed)), snoozed)
    }

    func testUnreadableLinesAreSkipped() {
        XCTAssertNil(AlarmLog.decode("garbage"))
        XCTAssertNil(AlarmLog.decode("1|NOT_A_TYPE|FIRED||0|s|"))
    }
}

final class FingerSitesTests: XCTestCase {
    private func prick(_ minute: Int, _ finger: Finger?, kind: LogEntry.Kind = .fingerstick) -> LogEntry {
        LogEntry(at: Date(timeIntervalSince1970: Double(minute) * 60), kind: kind, value: 110, site: finger?.rawValue)
    }

    func testNoLoggedFingerMeansNoSuggestion() {
        XCTAssertNil(FingerSites.next([]))
        XCTAssertNil(FingerSites.next([prick(1, nil)]))
    }

    func testNextFingerIsUnusedAndAlternatesHands() {
        XCTAssertEqual(FingerSites.next([prick(1, .rightMiddle)]), .leftMiddle)
        XCTAssertEqual(FingerSites.next([prick(1, .leftMiddle)]), .rightMiddle)
    }

    func testLongestRestedFingerComesNext() {
        let fingers = Finger.allCases.filter { $0.digit != .thumb }
        let history = fingers.enumerated().map { prick($0.offset + 1, $0.element) }
        XCTAssertEqual(FingerSites.next(history), fingers.first)
    }

    func testFingerRequiresAFingerPrickEntry() {
        XCTAssertNil(prick(1, nil).finger)
        XCTAssertNil(prick(0, .leftRing, kind: .insulin).finger)
        XCTAssertEqual(prick(1, .leftRing).finger, .leftRing)
    }
}

final class InjectionSitesTests: XCTestCase {
    private let now = plansDate("2026-10-07T22:00:00Z")

    private func dose(_ daysAgo: Int, _ site: InjectionSite?, kind: LogEntry.Kind = .basal) -> LogEntry {
        LogEntry(at: now.addingTimeInterval(-Double(daysAgo) * 86_400), kind: kind, value: 20, site: site?.rawValue)
    }

    func testLongestRestedSiteAndSeparateRapidRotation() {
        let history = [
            dose(6, .thighRight), dose(5, .buttockLeft), dose(4, .thighLeft), dose(1, .buttockLeft),
            dose(0, .thighLeft), dose(0, .abdomenRight, kind: .insulin),
        ]
        XCTAssertEqual(InjectionSites.next(history, type: .basal), .thighRight)
        XCTAssertEqual(InjectionSites.next(history, type: .insulin), .abdomenLeft)
        XCTAssertNil(InjectionSites.next([dose(0, nil)], type: .basal))
        XCTAssertEqual(InjectionSites.lastUsed(history, type: .basal, site: .buttockLeft), now.addingTimeInterval(-86_400))
    }

    func testHalfOfAtLeastTenDosesAtOneSiteIsCrowded() throws {
        let abdomen = (0..<6).map { dose($0, .abdomenRight, kind: .insulin) }
        let arm = (0..<5).map { dose($0, .armLeft, kind: .insulin) }
        let crowded = try XCTUnwrap(InjectionSites.crowded(abdomen + arm, now: now))
        XCTAssertEqual(crowded.site, .abdomenRight)
        XCTAssertEqual(crowded.count, 6)
        XCTAssertEqual(crowded.total, 11)
        let spread = InjectionSite.allCases.flatMap { [dose(1, $0, kind: .insulin), dose(2, $0, kind: .insulin)] }
        XCTAssertNil(InjectionSites.crowded(spread, now: now))
    }
}

final class ParentLockTests: XCTestCase {
    func testPinRoundTripsThroughASaltedHash() throws {
        let stored = ParentLock.encode("2468")
        let fields = stored.components(separatedBy: ":")
        XCTAssertEqual(fields.count, 2)
        let salt = try XCTUnwrap(fields.first.flatMap { Data(base64Encoded: $0) })
        XCTAssertEqual(salt.count, 16)
        XCTAssertEqual(fields.last?.count, 64)
        XCTAssertTrue(ParentLock.matches("2468", stored: stored))
        XCTAssertFalse(ParentLock.matches("2469", stored: stored))
        XCTAssertFalse(ParentLock.matches("2468", stored: nil))
        XCTAssertFalse(ParentLock.matches("2468", stored: "garbage"))
        XCTAssertNotEqual(ParentLock.encode("2468"), stored)
    }

    func testPinRequiresFourToEightDigits() {
        XCTAssertTrue(ParentLock.valid("1234"))
        XCTAssertFalse(ParentLock.valid("123"))
        XCTAssertFalse(ParentLock.valid("12a4"))
        XCTAssertFalse(ParentLock.valid("123456789"))
    }

    func testLockAppliesToChildrenAndUnknownAges() {
        XCTAssertTrue(ParentLock.appliesTo(12))
        XCTAssertTrue(ParentLock.appliesTo(17))
        XCTAssertTrue(ParentLock.appliesTo(nil))
        XCTAssertFalse(ParentLock.appliesTo(18))
        XCTAssertFalse(ParentLock.appliesTo(45))
    }
}

final class AfterWorkoutCheckTests: XCTestCase {
    private let now = plansDate("2026-10-12T18:00:00Z")

    private func workout(_ id: Int, startMinutesAgo: Int, minutes: Double, kind: LogEntry.Kind = .activity) -> LogEntry {
        let at = now.addingTimeInterval(-Double(startMinutesAgo) * 60)
        return LogEntry(id: plansID(id), at: at, kind: kind, value: minutes)
    }

    func testCheckIsDueThirtyToNinetyMinutesAfterEndAndOnlyOnce() {
        let events = [
            workout(1, startMinutesAgo: 75, minutes: 40),
            workout(2, startMinutesAgo: 50, minutes: 40),
            workout(3, startMinutesAgo: 200, minutes: 60),
            workout(4, startMinutesAgo: 75, minutes: 40, kind: .carb),
        ]
        XCTAssertEqual(AfterWorkoutCheck.dueWorkouts(events, now: now, done: []).map(\.id), [plansID(1)])
        XCTAssertTrue(AfterWorkoutCheck.dueWorkouts(events, now: now, done: [plansID(1)]).isEmpty)
    }
}

// SharedModes JSON and clinic usualMeals are outside the supplied production sources.
