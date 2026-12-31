import Foundation
import XCTest
@testable import SukoonCore

final class HomeTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    private func modeTime(_ time: String) -> Date { date("2026-10-13T\(time):00Z") }

    private func workout(_ start: String, _ minutes: Double) -> LogEntry {
        LogEntry(at: modeTime(start), kind: .activity, value: minutes)
    }

    private func active(_ time: String, _ events: [LogEntry] = [], fasting: FastingSettings = FastingSettings(),
                        sick: Date? = nil, manualUntil: Date? = nil, manualStart: Date? = nil) -> ActiveModes {
        Modes.active(now: modeTime(time), zone: utc, manualWorkoutUntil: manualUntil,
                     manualWorkoutStart: manualStart, events: events, fasting: fasting, sickSince: sick)
    }

    func testWorkoutAndNightRaiseTheLowAlarm() {
        let lift = [workout("17:00", 60)]
        let during = active("17:30", lift)
        XCTAssertTrue(during.workingOut)
        XCTAssertEqual(Modes.alarmSettings(AlarmSettings(), during).low, 100)
        let evening = active("20:00", lift)
        XCTAssertTrue(evening.lateLowWatch && !evening.nightWatch)
        XCTAssertEqual(Modes.alarmSettings(AlarmSettings(), evening).low, 70)
        let night = active("23:30", lift)
        XCTAssertTrue(night.nightWatch)
        XCTAssertEqual(Modes.alarmSettings(AlarmSettings(), night).low, 80)
        var base = AlarmSettings()
        base.low = 90
        XCTAssertEqual(Modes.alarmSettings(base, night).low, 90)
        let tomorrow = modeTime("17:30").addingTimeInterval(25 * 3600)
        XCTAssertFalse(Modes.active(now: tomorrow, zone: utc, events: lift).lateLowWatch)
    }

    func testManualWorkoutCountsLikeALoggedOne() {
        let start = modeTime("10:00"), end = modeTime("11:00")
        XCTAssertTrue(active("10:30", manualUntil: end, manualStart: start).workingOut)
        XCTAssertTrue(active("12:00", manualUntil: end, manualStart: start).lateLowWatch)
    }

    func testFastingRunsFromSuhoorToIftar() {
        var f = FastingSettings(on: true, suhoorEnds: 4 * 3600 + 20 * 60, iftar: 17 * 3600 + 40 * 60)
        XCTAssertTrue(active("12:00", fasting: f).fastingNow)
        XCTAssertFalse(active("18:00", fasting: f).fastingNow)
        XCTAssertFalse(active("04:00", fasting: f).fastingNow)
        f.on = false
        XCTAssertFalse(active("12:00", fasting: f).fastingNow)
    }

    func testBeforeLiftingAndKetoneBands() {
        XCTAssertEqual(Modes.beforeWorkout(85), .carbsAndWait)
        XCTAssertEqual(Modes.beforeWorkout(110), .smallCarbs)
        XCTAssertNil(Modes.beforeWorkout(150))
        XCTAssertEqual(Modes.beforeWorkout(110, trend: .falling), .carbsAndWait)
        XCTAssertEqual(Modes.beforeWorkout(150, trend: .fallingFast), .smallCarbs)
        XCTAssertNil(Modes.beforeWorkout(150, trend: .rising))
        XCTAssertEqual(Modes.beforeWorkout(290), .ketonesFirst)
        XCTAssertEqual(Modes.ketoneBand(0.4), .normal)
        XCTAssertEqual(Modes.ketoneBand(1.8), .high)
        XCTAssertEqual(Modes.ketoneBand(3.0), .danger)
        var base = AlarmSettings()
        base.highSnoozeMinutes = 120
        XCTAssertEqual(Modes.alarmSettings(base, active("12:00", sick: modeTime("08:00"))).highSnoozeMinutes, 60)
    }

    func testMealWatchCheckTimesAndKeys() {
        let now = modeTime("12:00")
        XCTAssertEqual(MealWatchCheck.schedule(from: now), [modeTime("12:30"), modeTime("13:00")])
        let modes = ActiveModes(mealWatchUntil: modeTime("14:00"))
        func check(_ mgDl: Int, _ trend: Int) -> MealWatchCheck.Check? {
            MealWatchCheck.check(modes, latest: Reading(at: now, mgDl: mgDl, trend: trend))
        }
        XCTAssertNil(MealWatchCheck.check(ActiveModes(), latest: Reading(at: now, mgDl: 100)))
        XCTAssertNil(MealWatchCheck.check(modes, latest: nil))
        XCTAssertEqual(check(99, 0)?.text, "meal_watch_check_falling")
        XCTAssertEqual(check(100, -1)?.text, "meal_watch_check_falling")
        XCTAssertEqual(check(100, 0)?.text, "meal_watch_check_fine")
    }

    private func near(_ expected: String, _ actual: Date, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(actual.timeIntervalSince(date(expected))), 120, file: file, line: line)
    }

    func testCairoPrayerTimesForEachMethod() throws {
        let day = DateComponents(year: 2026, month: 10, day: 14)
        let egypt = try XCTUnwrap(PrayerTimes.of(day, lat: 30.0444, lng: 31.2357))
        near("2026-10-14T02:30:00Z", egypt.fajr)
        near("2026-10-14T15:26:00Z", egypt.maghrib)
        near("2026-10-14T02:37:00Z", try XCTUnwrap(PrayerTimes.of(day, lat: 30.0444, lng: 31.2357, method: .mwl)).fajr)
        near("2026-10-14T02:34:00Z", try XCTUnwrap(PrayerTimes.of(day, lat: 30.0444, lng: 31.2357, method: .ummAlQura)).fajr)
    }

    func testAlexandriaPrayerTimesAndRamadan() throws {
        let day = DateComponents(year: 2026, month: 10, day: 14)
        let alex = try XCTUnwrap(PrayerTimes.of(day, lat: 31.2001, lng: 29.9187))
        near("2026-10-14T02:35:00Z", alex.fajr)
        near("2026-10-14T15:30:00Z", alex.maghrib)
        let ramadan = DateComponents(year: 2027, month: 2, day: 20)
        let cairo = try XCTUnwrap(PrayerTimes.of(ramadan, lat: 30.0444, lng: 31.2357))
        let alexRamadan = try XCTUnwrap(PrayerTimes.of(ramadan, lat: 31.2001, lng: 29.9187))
        near("2027-02-20T03:03:00Z", cairo.fajr)
        near("2027-02-20T15:47:00Z", cairo.maghrib)
        near("2027-02-20T03:09:00Z", alexRamadan.fajr)
        near("2027-02-20T15:51:00Z", alexRamadan.maghrib)
        XCTAssertTrue((3...5).contains(Int(alexRamadan.maghrib.timeIntervalSince(cairo.maghrib) / 60)))
    }

    func testNearestCityWithin25Kilometres() {
        XCTAssertEqual(PrayerTimes.km(30.0444, 31.2357, 31.2001, 29.9187), 180, accuracy: 5)
        XCTAssertEqual(PrayerTimes.nearest(lat: 30.04, lng: 31.24), .cairo)
        XCTAssertEqual(PrayerTimes.nearest(lat: 30.79, lng: 31.0), .tanta)
        XCTAssertNil(PrayerTimes.nearest(lat: 26.82, lng: 30.8))
    }

    func testPlaceMovesOnlyPast10Kilometres() {
        XCTAssertFalse(PrayerTimes.moved(fromLat: 30.04, fromLng: 31.24, lat: 30.08, lng: 31.24))
        XCTAssertTrue(PrayerTimes.moved(fromLat: 30.04, fromLng: 31.24, lat: 30.79, lng: 31.0))
        XCTAssertTrue(PrayerTimes.moved(fromLat: 30.92, fromLng: 29.70, lat: 31.20, lng: 29.92))
    }

    func testGeocodedPlaceUsesTownThenDistrictThenGovernorate() {
        XCTAssertEqual(PrayerTimes.placeName("Tanta", "Tanta", "Gharbia Governorate"), "Tanta")
        XCTAssertEqual(PrayerTimes.placeName(" ", "Borg El Arab", "Alexandria Governorate"), "Borg El Arab")
        XCTAssertEqual(PrayerTimes.placeName(nil, nil, "محافظة الإسكندرية"), "محافظة الإسكندرية")
        XCTAssertNil(PrayerTimes.placeName(nil, "", nil))
    }

    func testNoFajrInAWhiteNight() {
        XCTAssertNil(PrayerTimes.of(DateComponents(year: 2026, month: 6, day: 21), lat: 64, lng: 25))
    }

    private let profile = Profile(weightKg: 75, heightCm: 178, ageYears: 21, sex: .male)

    func testMaintenanceAndLeanBulkTargets() throws {
        XCTAssertEqual(Goals.maintenance(profile), 2730)
        let t = try XCTUnwrap(Goals.targets(profile, GoalSettings(kind: .bulk)))
        XCTAssertEqual(t.kcal, 2980)
        XCTAssertEqual(t.proteinGrams, 150)
        XCTAssertEqual(t.proteinPerMeal, 30...38)
        XCTAssertTrue(t.estimated)
    }

    func testGoalDefaultsAndChoicesFromOtherGoals() throws {
        let cut = try XCTUnwrap(Goals.targets(profile, GoalSettings(kind: .cut)))
        XCTAssertEqual(cut.kcal, 2730 + Goals.defaultChange(.cut))
        XCTAssertEqual(cut.proteinPerKg, Goals.defaultProtein(.cut), accuracy: 1e-9)
        let maintain = try XCTUnwrap(Goals.targets(profile, GoalSettings(kind: .maintain, change: 250)))
        XCTAssertEqual(maintain.kcal, 2730)
        XCTAssertNil(Goals.targets(profile, GoalSettings(kind: .none)))
    }

    func testWeightTrendNeedsTenDaysAndPaceFollowsTheGoal() throws {
        let now = modeTime("07:00")
        func day(_ days: Double, _ kg: Double) -> (Date, Double) { (now.addingTimeInterval(-days * 86400), kg) }
        XCTAssertNil(Goals.trend([day(6, 75), day(3, 75.2), day(0, 75.3)], now: now))
        let weighIns = [day(21, 75), day(17, 75.4), day(14, 75.1), day(10, 75.6), day(7, 75.5), day(3, 76), day(0, 75.9)]
        let t = try XCTUnwrap(Goals.trend(weighIns, now: now))
        XCTAssertEqual(t.days, 21)
        XCTAssertEqual(Goals.pace(.bulk, weightKg: 75, t), .onTrack)
        XCTAssertEqual(Goals.pace(.cut, weightKg: 75, WeightTrend(kgPerWeek: -1, days: 14)), .fast)
        XCTAssertEqual(Goals.pace(.cut, weightKg: 75, t), .slow)
        XCTAssertNil(Goals.pace(.maintain, weightKg: 75, t))
        XCTAssertNil(Goals.trend([day(40, 70), day(35, 71), day(30, 72)], now: now))
    }

    func testGymDaysGainCaloriesAndRestDaysGiveThemBack() {
        let s = GoalSettings(kind: .bulk, gymDays: [.monday, .wednesday, .friday, .saturday])
        XCTAssertEqual(Goals.dayKcal(2980, s, gym: true), 3180)
        XCTAssertEqual(Goals.dayKcal(2980, s, gym: false), 2710)
        XCTAssertEqual(Goals.dayKcal(2980, GoalSettings(kind: .bulk), gym: true), 2980)
    }

    func testOwnMaintenanceWinsAndMissingProfileHasNoCalories() throws {
        let t = try XCTUnwrap(Goals.targets(profile, GoalSettings(kind: .bulk, change: 200, maintenance: 2500)))
        XCTAssertEqual(t.kcal, 2700)
        XCTAssertFalse(t.estimated)
        XCTAssertNil(Goals.maintenance(Profile(weightKg: 75)))
        XCTAssertNil(try XCTUnwrap(Goals.targets(Profile(), GoalSettings(kind: .bulk))).kcal)
    }

    private func gymTime(_ time: String) -> Date { date("2026-10-29T\(time):00Z") }

    func testLastWorkoutSuppliesTheLedgerRow() throws {
        let meal = LogEntry(at: gymTime("15:30"), kind: .carb, value: 60, note: "ful + bread")
        let rapid = LogEntry(at: gymTime("15:35"), kind: .insulin, value: 6)
        let training = LogEntry(at: gymTime("17:00"), kind: .activity, value: 55, note: "STRENGTH")
        let readings = [Reading(at: gymTime("16:58"), mgDl: 142), Reading(at: gymTime("17:56"), mgDl: 118),
                        Reading(at: gymTime("19:50"), mgDl: 96), Reading(at: gymTime("12:00"), mgDl: 200)]
        let row = try XCTUnwrap(GymLog.line([meal, rapid, training], glucose: readings))
        let expectedMeal = GymLog.Meal(at: gymTime("15:30"), note: "ful + bread", grams: nil)
        let expectedRapid = GymLog.Rapid(at: gymTime("15:35"), units: 6)
        XCTAssertEqual(row, GymLog.Line(at: gymTime("17:00"), session: "strength", minutes: 55,
                                       meal: expectedMeal, rapid: expectedRapid, before: 142, after: 118, twoHoursAfter: 96))
    }

    func testWorkoutRowWithMissingPiecesAndNoWorkout() {
        let time = gymTime("08:00")
        let training = LogEntry(at: time, kind: .activity, value: 30)
        XCTAssertEqual(GymLog.line([training], glucose: []),
                       GymLog.Line(at: time, session: nil, minutes: 30, meal: nil, rapid: nil, before: nil, after: nil, twoHoursAfter: nil))
        XCTAssertNil(GymLog.line([LogEntry(at: time, kind: .carb, value: 30)], glucose: []))
    }

    private var briefNow: Date { date("2026-10-04T14:00:00Z") }

    private func atHour(_ hour: Int) -> Date {
        date(String(format: "2026-10-04T%02d:00:00Z", hour))
    }

    private func series(_ values: [Int], end: Date? = nil, trend: TrendDirection = .steady) -> [Reading] {
        let end = end ?? briefNow
        return values.enumerated().map { i, value in
            let at = end.addingTimeInterval(-Double(values.count - 1 - i) * 60)
            return Reading(at: at, mgDl: value, trend: i == values.count - 1 ? trend.code : TrendDirection.steady.code)
        }
    }

    private func event(_ kind: LogEntry.Kind, _ value: Double, _ minutesAgo: Double) -> LogEntry {
        LogEntry(at: briefNow.addingTimeInterval(-minutesAgo * 60), kind: kind, value: value)
    }

    private func brief(_ readings: [Reading], _ events: [LogEntry] = [], at: Date? = nil, treatedAt: Date? = nil) -> Brief? {
        HomeBriefs.of(readings, events: events, now: at ?? briefNow, zone: utc, treatedAt: treatedAt)
    }

    func testFallingToward70ComesFirst() {
        let b = brief(series((0...15).map { 120 - $0 * 2 }, trend: .falling))
        XCTAssertEqual(b, .headingLow(minutes: 10, insulin: 0))
        XCTAssertEqual(b?.step, .carbsReady)
    }

    func testLowTreatmentAndThe15MinuteWait() {
        let low = series([80, 75, 68, 62], trend: .falling)
        XCTAssertEqual(brief(low), .low(insulin: 0))
        let pressed = briefNow.addingTimeInterval(-5 * 60)
        XCTAssertEqual(brief(low, treatedAt: pressed), .treated(at: pressed))
        XCTAssertEqual(brief(low, treatedAt: pressed)?.step, .recheck)
        XCTAssertEqual(brief(low, treatedAt: briefNow.addingTimeInterval(-20 * 60)), .low(insulin: 0, again: true))
        XCTAssertEqual(brief(low, treatedAt: briefNow.addingTimeInterval(-90 * 60)), .low(insulin: 0))
        XCTAssertEqual(brief(low, [event(.carb, 15, 3)]), .treated(at: briefNow.addingTimeInterval(-3 * 60)))
    }

    func testHighWithWorkingInsulinWarnsAgainstStacking() {
        let b = brief(series(Array(repeating: 220, count: 30)), [event(.insulin, 3, 30)])
        guard case .insulinWorking? = b else { return XCTFail("Expected working insulin") }
        XCTAssertEqual(b?.step, .dontStack)
    }

    func testSustainedAndBriefVeryHighReadings() {
        let long = brief(series(Array(repeating: 270, count: 131)))
        XCTAssertEqual(long, .veryHighFor(minutes: 130))
        XCTAssertEqual(long?.step, .ketones)
        XCTAssertEqual(brief(series(Array(repeating: 270, count: 31)))?.step, .water)
    }

    func testVeryHighForHoursIncludesWorkingInsulin() {
        let b = brief(series(Array(repeating: 270, count: 131)), [event(.insulin, 6, 60)])
        guard case .veryHighFor(_, let insulin)? = b else { return XCTFail("Expected sustained high") }
        XCTAssertGreaterThan(insulin, 3)
    }

    func testRisingAfterMealsAndAtDawn() {
        let up = series((0...20).map { 120 + $0 * 2 }, trend: .rising)
        let afterMeal = brief(up, [event(.carb, 45, 40)])
        XCTAssertEqual(afterMeal, .afterMeal(grams: 45, at: briefNow.addingTimeInterval(-40 * 60)))
        XCTAssertNil(afterMeal?.step)
        XCTAssertEqual(brief(up), .risingNoMeal)
        XCTAssertEqual(brief(up)?.step, .logMeal)
        let dawn = atHour(6)
        let dawnReadings = series((0...20).map { 100 + $0 * 2 }, end: dawn, trend: .rising)
        XCTAssertEqual(brief(dawnReadings, at: dawn), .dawnRise)
    }

    func testBackFromLowAndRebound() {
        let recovery = Array(repeating: 80, count: 10) + Array(repeating: 62, count: 20) + Array(repeating: 95, count: 30)
        XCTAssertEqual(brief(series(recovery)), .backFromLow(lowAt: briefNow.addingTimeInterval(-49 * 60)))
        let rebound = brief(series(Array(repeating: 60, count: 20) + Array(repeating: 210, count: 100)))
        guard case .rebound? = rebound else { return XCTFail("Expected rebound") }
        XCTAssertEqual(rebound?.step, .letItSettle)
    }

    func testSteadyAndLongStretchesInRange() {
        let calm = brief(series(Array(repeating: 110, count: 60)))
        guard case .steady? = calm else { return XCTFail("Expected steady") }
        XCTAssertNil(calm?.step)
        XCTAssertEqual(brief(series(Array(repeating: 110, count: 241))), .inRangeFor(minutes: 240))
        let morning = atHour(7), night = atHour(3)
        XCTAssertEqual(brief(series(Array(repeating: 110, count: 421), end: morning), at: morning), .goodNight)
        XCTAssertEqual(brief(series(Array(repeating: 110, count: 60), end: night), at: night), .quietNight)
    }

    func testBedtimeUnder110AndFalling() {
        let night = atHour(22)
        let readings = series((0...15).map { 106 - $0 / 3 }, end: night, trend: .falling)
        let b = brief(readings, at: night)
        XCTAssertEqual(b, .bedtime(mgDl: 101, insulin: false))
        XCTAssertEqual(b?.step, .bedtimeSnack)
    }

    func testMissingOrOldReadingHasNoBrief() {
        XCTAssertNil(brief(series(Array(repeating: 110, count: 10), end: briefNow.addingTimeInterval(-11 * 60))))
        XCTAssertNil(brief([]))
    }

    func testRichMealCanHaveALateRise() {
        var shake = event(.carb, 30, 180)
        shake.protein = 80
        let rising = series([150, 152, 155], trend: .rising)
        XCTAssertEqual(brief(rising, [shake]), .lateRise(at: briefNow.addingTimeInterval(-180 * 60), protein: 80, fat: nil))
        if case .lateRise? = brief(series([160, 150, 140], trend: .falling), [shake]) { XCTFail("Meal was followed by a fall") }
        var early = event(.carb, 30, 60)
        early.protein = 80
        if case .lateRise? = brief(rising, [early]) { XCTFail("Meal was too recent") }
        shake.protein = 30
        if case .lateRise? = brief(rising, [shake]) { XCTFail("Meal was below the threshold") }
    }

    private var mapperNow: Date { date("2026-07-16T10:00:00Z") }

    private func reading(_ mgDl: Int, ago minutes: Double = 0, trend: TrendDirection = .steady) -> Reading {
        Reading(at: mapperNow.addingTimeInterval(-minutes * 60), mgDl: mgDl, trend: trend.code)
    }

    private var recent: [Reading] {
        [100, 105, 110, 108, 112].enumerated().map { reading($0.element, ago: Double(4 - $0.offset)) }
    }

    private func map(_ status: SourceStatus, _ latest: Reading?, recent window: [Reading]? = nil,
                     life: SensorLife? = nil, pricks: [FingerPricks.Prick] = [], warmup: [Reading] = []) -> HomeUiState {
        HomeUiStateMapper.map(status, latest: latest, recent: window ?? recent, now: mapperNow,
                              life: life, pricks: pricks, zone: utc, warmupReadings: warmup)
    }

    func testSensorLifeWinsForWarmupAndEnded() {
        XCTAssertEqual(map(.connecting, nil, recent: [], life: .warmingUp(minutesLeft: 42)), .warmingUp(minutesRemaining: 42))
        let ended = map(.error, reading(140, ago: 60), life: .ended(endedAt: mapperNow))
        XCTAssertEqual(ended, .fingerPrick(why: .sensorEnded, last: nil, today: []))
    }

    func testWarmupOnlyShowsSettledFreshValues() {
        let steady = [reading(226, ago: 3), reading(228, ago: 2), reading(230, ago: 1)]
        let noise = [reading(528, ago: 3), reading(358, ago: 2), reading(378, ago: 1)]
        let old = [reading(226, ago: 63), reading(228, ago: 62), reading(230, ago: 61)]
        let life = SensorLife.warmingUp(minutesLeft: 30)
        XCTAssertEqual(map(.warmingUp, steady.last, recent: steady, life: life, warmup: steady),
                       .warmingUp(minutesRemaining: 30, provisionalMgDl: 230))
        XCTAssertEqual(map(.warmingUp, noise.last, recent: noise, life: life, warmup: noise), .warmingUp(minutesRemaining: 30))
        XCTAssertEqual(map(.warmingUp, old.last, recent: old, life: life, warmup: old), .warmingUp(minutesRemaining: 30))
    }

    func testDisconnectedMapsToNoSensor() {
        XCTAssertEqual(map(.disconnected, reading(110)), .noSensor)
    }

    func testErrorWithoutAReadingMapsToNoSensor() {
        XCTAssertEqual(map(.error, nil, recent: []), .noSensor)
    }

    func testErrorWithAFreshReadingStillShowsIt() {
        XCTAssertEqual(map(.error, reading(110, ago: 2)), .inRange(glucoseMgDl: 110, trend: .steady, recentReadings: recent))
    }

    func testReadingOlderThanTenMinutesIsStale() {
        XCTAssertEqual(map(.connected, reading(60, ago: 11)), .stale(lastGlucoseMgDl: 60, minutesAgo: 11, recentReadings: recent))
        XCTAssertEqual(map(.connected, reading(110, ago: 10)), .inRange(glucoseMgDl: 110, trend: .steady, recentReadings: recent))
    }

    func testConnectedWithoutAReadingMapsToNoSensor() {
        XCTAssertEqual(map(.connected, nil, recent: []), .noSensor)
    }

    func testVeryLowMapsToUrgent() {
        XCTAssertEqual(map(.connected, reading(47)), .urgent(glucoseMgDl: 47, trend: .steady))
    }

    func testLowBandMapsToLow() {
        XCTAssertEqual(map(.connected, reading(63)), .low(glucoseMgDl: 63, trend: .steady))
    }

    func testInRangeCarriesTheRecentWindow() {
        XCTAssertEqual(map(.connected, reading(112)), .inRange(glucoseMgDl: 112, trend: .steady, recentReadings: recent))
    }

    func testHighMapsToHigh() {
        XCTAssertEqual(map(.connected, reading(243)), .high(glucoseMgDl: 243, trend: .steady, recentReadings: recent))
    }

    func testVeryHighAlsoMapsToHigh() {
        XCTAssertEqual(map(.connected, reading(260)), .high(glucoseMgDl: 260, trend: .steady, recentReadings: recent))
    }

    func testBracketsAtTheirBoundaries() {
        XCTAssertEqual(map(.connected, reading(54)), .urgent(glucoseMgDl: 54, trend: .steady))
        XCTAssertEqual(map(.connected, reading(55)), .low(glucoseMgDl: 55, trend: .steady))
        XCTAssertEqual(map(.connected, reading(69)), .low(glucoseMgDl: 69, trend: .steady))
        XCTAssertEqual(map(.connected, reading(70)), .inRange(glucoseMgDl: 70, trend: .steady, recentReadings: recent))
        XCTAssertEqual(map(.connected, reading(180)), .inRange(glucoseMgDl: 180, trend: .steady, recentReadings: recent))
        XCTAssertEqual(map(.connected, reading(181)), .high(glucoseMgDl: 181, trend: .steady, recentReadings: recent))
    }

    func testStaleUsesTheLastReadingTimestamp() {
        XCTAssertEqual(map(.stale, reading(104, ago: 12)), .stale(lastGlucoseMgDl: 104, minutesAgo: 12, recentReadings: recent))
    }

    func testFirstHourReadingIsProvisionalEvenWhenRunning() {
        let warm = (1...3).reversed().map { reading(64 - $0, ago: Double($0), trend: .falling) }
        let life = SensorLife.running(startedAt: mapperNow.addingTimeInterval(-7200), endsAt: mapperNow.addingTimeInterval(86400))
        XCTAssertEqual(map(.connected, warm.last, recent: warm, life: life, warmup: warm),
                       .warmingUp(minutesRemaining: 0, provisionalMgDl: 63))
    }

    private func prick(_ minutesAgo: Double, _ mgDl: Int) -> FingerPricks.Prick {
        FingerPricks.Prick(at: mapperNow.addingTimeInterval(-minutesAgo * 60), mgDl: mgDl)
    }

    func testFingerPrickModeWhenSensorEnded() {
        let pricks = [prick(14 * 60, 90), prick(120, 171), prick(20, 142)]
        let state = map(.error, nil, recent: [], life: .ended(endedAt: mapperNow), pricks: pricks)
        XCTAssertEqual(state, .fingerPrick(why: .sensorEnded, last: pricks.last, today: Array(pricks.dropFirst())))
    }

    func testFingerPrickModeAfter30MinutesWithoutReadings() {
        XCTAssertEqual(map(.stale, reading(104, ago: 29)), .stale(lastGlucoseMgDl: 104, minutesAgo: 29, recentReadings: recent))
        XCTAssertEqual(map(.stale, reading(104, ago: 30)), .fingerPrick(why: .noReadings, last: nil, today: [], minutesSinceReading: 30))
    }

    func testFingerPrickModeWithNoSensorAndWhenReadingsReturn() {
        XCTAssertEqual(map(.disconnected, nil, recent: [], pricks: [prick(25 * 60, 120)]), .noSensor)
        let last = prick(60, 120)
        XCTAssertEqual(map(.disconnected, nil, recent: [], pricks: [last]), .fingerPrick(why: .noSensor, last: last, today: [last]))
        XCTAssertEqual(map(.connected, reading(120), pricks: [prick(5, 120)]),
                       .inRange(glucoseMgDl: 120, trend: .steady, recentReadings: recent))
    }

    func testTodayStatsOnlyUsesTodaysFoodInsulinAndReadings() {
        let now = date("2026-10-06T14:00:00Z")
        func at(_ hoursAgo: Double) -> Date { now.addingTimeInterval(-hoursAgo * 3600) }
        var yesterday = LogEntry(at: at(20), kind: .carb, value: 90)
        yesterday.kcal = 900
        var meal = LogEntry(at: at(6), kind: .carb, value: 45)
        meal.kcal = 380
        meal.protein = 12
        let events = [yesterday, meal, LogEntry(at: at(2), kind: .carb, value: 62),
                      LogEntry(at: at(2), kind: .insulin, value: 4), LogEntry(at: at(8), kind: .basal, value: 18)]
        let readings = (0...120).map { i in
            Reading(at: now.addingTimeInterval(-Double(120 - i) * 60), mgDl: i < 30 ? 60 : 120)
        }
        let stats = todayStats(events, readings: readings, now: now, zone: utc)
        XCTAssertEqual(stats[.kcal], 380)
        XCTAssertEqual(stats[.carbs], 107)
        XCTAssertEqual(stats[.protein], 12)
        XCTAssertNil(stats[.fat])
        XCTAssertEqual(stats[.rapid], 4)
        XCTAssertEqual(stats[.long], 18)
        XCTAssertEqual(stats[.tir], 75)
        XCTAssertEqual(stats[.lows], 1)
    }

    func testEmptyLayoutUsesTheDefaultOrder() {
        XCTAssertEqual(NowLayout.decode(nil), NowLayout())
        XCTAssertEqual(NowLayout.decode("").order, NowLayout.MOVABLE)
    }

    func testLayoutOrderAndVisibilityRoundTrip() {
        let layout = NowLayout(order: [.graph, .dose, .next, .stats], hidden: [.stats, .chips])
        let decoded = NowLayout.decode(layout.encode())
        XCTAssertEqual(decoded, layout)
        XCTAssertFalse(decoded.shows(.chips))
        XCTAssertTrue(decoded.shows(.sensorEnding))
    }

    func testOldLayoutAddsMissingPartsAndSkipsUnknownNames() {
        let layout = NowLayout.decode("GRAPH,-NEXT,OLD_THING;")
        XCTAssertEqual(layout.order, [.graph, .next, .stats, .dose])
        XCTAssertEqual(layout.hidden, [.next])
    }
}
