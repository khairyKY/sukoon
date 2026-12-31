import Foundation
import XCTest
@testable import SukoonCore

final class InsightsTests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: 0)!
    private let day0 = ISO8601DateFormatter().date(from: "2026-09-20T00:00:00Z")!
    private var now: Date { at(6, 0) }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func at(_ day: Int, _ minute: Int) -> Date { day0.addingTimeInterval(Double(day * 1440 + minute) * 60) }

    private func read(_ base: Date, _ minute: Int, _ mgDl: Int, trend: TrendDirection = .steady) -> Reading {
        Reading(at: base.addingTimeInterval(Double(minute) * 60), mgDl: mgDl, trend: trend.code)
    }

    private func series(_ days: Int, _ value: (Int, Int) -> Int) -> [Reading] {
        (0..<days).flatMap { day in
            stride(from: 0, to: 1440, by: 5).map { minute in read(at(day, 0), minute, value(day, minute)) }
        }
    }

    private func event(_ day: Int, _ minute: Int, _ kind: LogEntry.Kind, _ value: Double) -> LogEntry {
        LogEntry(at: at(day, minute), kind: kind, value: value)
    }

    private func analyze(_ readings: [Reading], _ events: [LogEntry] = [], endingAt: Date? = nil) -> [Insight] {
        InsightEngine.analyze(readings, allEvents: events, now: endingAt ?? now, timeZone: zone)
    }

    private func samples(_ values: Int..., everyMinutes: Int = 5) -> [GlucoseSample] {
        let base = date("2026-07-16T08:00:00Z")
        return values.enumerated().map { i, value in
            GlucoseSample(timestamp: base.addingTimeInterval(Double(i * everyMinutes * 60)), glucoseMgDl: value)
        }
    }

    func testMgDlToMmolL() {
        XCTAssertEqual(GlucoseMetrics.mgDlToMmolL(180), 10, accuracy: 0.0001)
    }

    func testMmolLToMgDl() { XCTAssertEqual(GlucoseMetrics.mmolLToMgDl(10), 180) }

    func testRangeBracketBoundaries() {
        let brackets = [53, 54, 69, 70, 180, 181, 250, 251].map { GlucoseMetrics.bracketFor($0) }
        XCTAssertEqual(brackets, [.veryLow, .low, .low, .inRange, .inRange, .high, .high, .veryHigh])
    }

    func testTimeInRangeSumsTo100() {
        let result = GlucoseMetrics.timeInRange(samples(40, 60, 65, 100, 150, 200, 260))
        XCTAssertEqual(result[.veryLow]!, 1 / 7.0 * 100, accuracy: 0.01)
        XCTAssertEqual(result[.low]!, 2 / 7.0 * 100, accuracy: 0.01)
        XCTAssertEqual(result[.inRange]!, 2 / 7.0 * 100, accuracy: 0.01)
        XCTAssertEqual(result[.high]!, 1 / 7.0 * 100, accuracy: 0.01)
        XCTAssertEqual(result[.veryHigh]!, 1 / 7.0 * 100, accuracy: 0.01)
        XCTAssertEqual(result.values.reduce(0, +), 100, accuracy: 0.01)
    }

    func testGmiFormula() { XCTAssertEqual(GlucoseMetrics.gmiPercent(154), 6.99368, accuracy: 0.0001) }

    func testStandardDeviationAndCoefficientOfVariation() {
        let readings = samples(90, 100, 110)
        XCTAssertEqual(GlucoseMetrics.standardDeviation(readings), 10, accuracy: 0.0001)
        XCTAssertEqual(GlucoseMetrics.coefficientOfVariationPercent(readings), 10, accuracy: 0.0001)
    }

    func testFlatTraceVariability() {
        let flat = samples(100, 100, 100, 100)
        XCTAssertEqual(GlucoseMetrics.glycemicVariabilityIndex(flat), 1, accuracy: 0.0001)
        XCTAssertEqual(GlucoseMetrics.glucoseVariabilityPercent(flat), 0, accuracy: 0.0001)
    }

    func testVariableTraceVariability() {
        XCTAssertGreaterThan(GlucoseMetrics.glycemicVariabilityIndex(samples(90, 150, 80, 160, 90)), 1)
    }

    func testPatientGlycemicStatus() {
        let stable = samples(95, 100, 105, 100, 95, 100, 105, 100)
        let unstable = samples(40, 180, 50, 220, 45, 240, 40, 230)
        let good = GlucoseMetrics.patientGlycemicStatus(stable, n54: 0, n70: 0)
        let bad = GlucoseMetrics.patientGlycemicStatus(unstable, n54: 3, n70: 2)
        XCTAssertGreaterThan(bad, good)
    }

    func testTrendDetectsFastFall() {
        XCTAssertEqual(GlucoseMetrics.trendFor(samples(150, 105, everyMinutes: 15)), .fallingFast)
    }

    func testTrendDetectsFastRise() {
        XCTAssertEqual(GlucoseMetrics.trendFor(samples(105, 150, everyMinutes: 15)), .risingFast)
    }

    func testTrendDetectsSteady() {
        XCTAssertEqual(GlucoseMetrics.trendFor(samples(100, 101, everyMinutes: 15)), .steady)
    }

    func testEmptyGlucoseMetrics() {
        XCTAssertEqual(GlucoseMetrics.mean([]), 0)
        XCTAssertEqual(GlucoseMetrics.standardDeviation([]), 0)
        XCTAssertEqual(GlucoseMetrics.coefficientOfVariationPercent([]), 0)
        XCTAssertEqual(GlucoseMetrics.glycemicVariabilityIndex([]), 1)
        XCTAssertEqual(GlucoseMetrics.trendFor([]), .steady)
    }

    private var prickNow: Date { date("2026-10-29T17:00:00Z") }
    private func prickAgo(_ minutes: Int) -> Date { prickNow.addingTimeInterval(-Double(minutes) * 60) }

    func testFreshSensorWinsOverPrick() throws {
        let fresh = read(prickNow, -3, 120, trend: .rising)
        let current = try XCTUnwrap(FingerPricks.current(fresh, pricks: [.init(at: prickAgo(1), mgDl: 200)], now: prickNow))
        XCTAssertEqual(current.mgDl, 120)
        XCTAssertEqual(current.trend, .rising)
    }

    func testFreshPrickHasNoArrow() throws {
        let pricks = [FingerPricks.Prick(at: prickAgo(20), mgDl: 90), .init(at: prickAgo(14), mgDl: 214)]
        let current = try XCTUnwrap(FingerPricks.current(read(prickNow, -40, 120, trend: .rising), pricks: pricks, now: prickNow))
        XCTAssertEqual(current.mgDl, 214)
        XCTAssertNil(current.trend)
        XCTAssertTrue(current.prick)
    }

    func testOldPrickWarmupAndNoReadingGiveNoCurrentValue() {
        XCTAssertNil(FingerPricks.current(nil, pricks: [.init(at: prickAgo(16), mgDl: 150)], now: prickNow))
        XCTAssertNil(FingerPricks.current(read(prickNow, -2, 120, trend: .rising), pricks: [], now: prickNow, warmup: true))
        XCTAssertNil(FingerPricks.current(nil, pricks: [], now: prickNow))
    }

    func testFingerPrickLogEntriesAreRoundedAndSorted() {
        let events = [
            LogEntry(at: prickAgo(5), kind: .fingerstick, value: 101.6, site: "LEFT_MIDDLE"),
            LogEntry(at: prickAgo(60), kind: .fingerstick, value: 88),
            LogEntry(at: prickAgo(10), kind: .carb, value: 40),
        ]
        XCTAssertEqual(FingerPricks.of(events), [.init(at: prickAgo(60), mgDl: 88), .init(at: prickAgo(5), mgDl: 102, finger: "LEFT_MIDDLE")])
    }

    func testNewestFillableGap() {
        let base = date("2026-10-13T03:00:00Z")
        let readings = [400, 380, 300, 120, 118, 2].map { read(base, -$0, 120) }
        let gap = MemoryGap.fillable(readings, now: base)
        XCTAssertEqual(gap?.start, read(base, -118, 120).at)
        XCTAssertEqual(gap?.end, read(base, -2, 120).at)
    }

    func testShortOldAndAbsentGapsAreIgnored() {
        let base = date("2026-10-13T03:00:00Z")
        XCTAssertNil(MemoryGap.fillable([30, 10, 0].map { read(base, -$0, 120) }, now: base))
        XCTAssertNil(MemoryGap.fillable([600, 540, 479].map { read(base, -$0, 120) }, now: base))
        XCTAssertNil(MemoryGap.fillable([], now: base))
    }

    func testSpikesLeaveRealMovementAndEndpoints() {
        let base = date("2026-10-12T12:00:00Z")
        let day = [120, 122, 64, 125, 128, 131].enumerated().map { read(base, $0.offset, $0.element) }
        XCTAssertEqual(Spikes.of(day).map(\.mgDl), [64])
        let fall = [200, 196, 192, 188].enumerated().map { read(base, $0.offset, $0.element) }
        XCTAssertTrue(Spikes.of(fall).isEmpty)
        XCTAssertTrue(Spikes.of([read(base, 0, 40), read(base, 1, 300)]).isEmpty)
    }

    func testRemovingSpikesKeepsOtherReadings() {
        let readings = [120, 122, 480, 125].enumerated().map { read(Date(timeIntervalSince1970: 0), 100 + $0.offset, $0.element) }
        XCTAssertEqual(Spikes.without(readings).map(\.mgDl), [120, 122, 125])
    }

    func testWarmupRequiresThreeStableRecentReadings() {
        let base = date("2026-10-03T12:00:00Z")
        let noisy = [1103, 528, 358].enumerated().map { read(base, $0.offset, $0.element) }
        let steady = [120, 124, 128].enumerated().map { read(base, 3 + $0.offset, $0.element) }
        let end = base.addingTimeInterval(5 * 60)
        XCTAssertNil(WarmupReadings.settled(noisy, now: end))
        XCTAssertEqual(WarmupReadings.settled(noisy + steady, now: end), steady.last)
        XCTAssertNil(WarmupReadings.settled(steady, now: end.addingTimeInterval(11 * 60)))
    }

    func testReadingDaysAndChanges() {
        let base = date("2026-10-03T00:00:00Z")
        let readings = [read(base, -2, 100), read(base, -1, 104), read(base, 1, 110), read(base, 40, 120)]
        let days = GraphMath.readingDays(readings, timeZone: zone)
        XCTAssertEqual(days.map(\.date), [base, date("2026-10-02T00:00:00Z")])
        guard days.count == 2 else { return }
        XCTAssertEqual(days[0].rows.map(\.time), [date("2026-10-03T00:40:00Z"), date("2026-10-03T00:01:00Z")])
        XCTAssertEqual(days[0].rows.map(\.delta), [nil, 6])
        XCTAssertEqual(days[1].rows.map(\.time), [date("2026-10-02T23:59:00Z"), date("2026-10-02T23:58:00Z")])
        XCTAssertEqual(days[1].rows.map(\.delta), [4, nil])
    }

    func testDownsampleAveragesAndStampsTheMiddle() {
        let base = date("2026-10-03T00:00:00Z")
        let readings = [read(base, 0, 100), read(base, 5, 110), read(base, 14, 120), read(base, 15, 200)]
        let out = GraphMath.downsample(readings, bucketMillis: 15 * 60_000)
        XCTAssertEqual(out.map(\.mgDl), [110, 200])
        XCTAssertEqual(out.map(\.at), [base.addingTimeInterval(450), base.addingTimeInterval(1350)])
    }

    func testYAxisFitsDataAndKeepsTargetBandReadable() {
        let base = date("2026-10-03T00:00:00Z")
        XCTAssertEqual(GraphMath.yMaxFor([read(base, 0, 142)]), 250)
        XCTAssertEqual(GraphMath.yMaxFor([read(base, 0, 260)]), 300)
        XCTAssertEqual(GraphMath.yMaxFor([read(base, 0, 395)]), 400)
        XCTAssertEqual(GraphMath.yMaxFor([]), 250)
    }

    func testTicksOnWholeHoursAndMidnight() {
        let base = epochMillis(date("2026-10-03T00:00:00Z"))
        let hour: Int64 = 3_600_000, day: Int64 = 24 * 3_600_000
        let start = base + 30 * 60_000
        XCTAssertEqual(GraphMath.timeTicks(startMillis: start, endMillis: start + day, stepHours: 6, timeZone: zone),
                       [6, 12, 18, 24].map { base + Int64($0) * hour })
        XCTAssertEqual(GraphMath.timeTicks(startMillis: start, endMillis: start + 3 * day, stepHours: 24, timeZone: zone).count, 3)
        XCTAssertEqual(GraphMath.timeTicks(startMillis: start, endMillis: start + 3 * hour, stepHours: 1, timeZone: zone),
                       [1, 2, 3].map { base + Int64($0) * hour })
    }

    func testAgpProfileFollowsTimeOfDay() throws {
        let readings = series(14) { _, minute in minute < 360 ? 100 : 150 }
        let report = try XCTUnwrap(Agp.build(readings, now: at(14, 0), timeZone: zone, days: 14))
        XCTAssertEqual(report.profile.count, 96)
        XCTAssertEqual(report.profile[3 * 4]?.p50, 100)
        XCTAssertEqual(report.profile[12 * 4]?.p50, 150)
        XCTAssertEqual(report.activePercent, 100)
        XCTAssertEqual(report.daysWithData, 14)
        XCTAssertEqual(report.summary.inRange, 100, accuracy: 1e-9)
    }

    func testAgpPercentilesInterpolate() {
        let values = [10, 20, 30, 40, 50]
        XCTAssertEqual(Agp.percentile(values, q: 0.05), 12)
        XCTAssertEqual(Agp.percentile(values, q: 0.25), 20)
        XCTAssertEqual(Agp.percentile(values, q: 0.5), 30)
        XCTAssertEqual(Agp.percentile(values, q: 0.95), 48)
    }

    func testNoReadingsNoAgpReport() {
        XCTAssertNil(Agp.build([], now: at(14, 0), timeZone: zone, days: 14))
    }

    private func sums(_ carbs: Double, _ kcal: Double) -> [Double] { [carbs, 0, 0, 0, 0, kcal] }

    func testDailyTotalsRiseIsAMeal() {
        let step = DayTotals.step(seen: sums(118, 900), now: sums(213, 1796))
        XCTAssertEqual(step.meal, sums(95, 896))
        XCTAssertEqual(step.seen, sums(213, 1796))
        XCTAssertNil(step.removed)
    }

    func testDailyTotalsSmallBiteWaits() {
        let step = DayTotals.step(seen: sums(100, 800), now: sums(100.5, 810))
        XCTAssertNil(step.meal)
        XCTAssertEqual(step.seen, sums(100, 800))
    }

    func testDailyTotalsRemoveNewestMealsFirst() throws {
        let step = DayTotals.step(seen: sums(150, 1200), now: sums(110, 900))
        XCTAssertNil(step.meal)
        let left = DayTotals.takeOff([sums(80, 600), sums(30, 200), sums(40, 400)], removed: try XCTUnwrap(step.removed))
        XCTAssertEqual(left, [sums(80, 600), sums(30, 200), sums(0, 100)])
        XCTAssertEqual(DayTotals.takeOff([sums(80, 600), sums(30, 200)], removed: sums(50, 300)), [sums(60, 500), nil])
    }

    func testMeterAgreementBand() {
        XCTAssertTrue(MeterCheck(meterMgDl: 80, sensorMgDl: 100).agrees)
        XCTAssertFalse(MeterCheck(meterMgDl: 80, sensorMgDl: 101).agrees)
        XCTAssertTrue(MeterCheck(meterMgDl: 200, sensorMgDl: 240).agrees)
        XCTAssertFalse(MeterCheck(meterMgDl: 200, sensorMgDl: 241).agrees)
        XCTAssertEqual(MeterCheck(meterMgDl: 200, sensorMgDl: 240).percentDiff, 20)
        XCTAssertEqual(MeterCheck(meterMgDl: 100, sensorMgDl: 90).percentDiff, -10)
    }

    func testMeterPairsWithNearestReadingWithinFiveMinutes() {
        let base = date("2026-10-03T10:00:00Z")
        let readings = [read(base, 0, 100), read(base, 9, 130)]
        func atMillis(_ minute: Int) -> Int64 { epochMillis(base.addingTimeInterval(Double(minute) * 60)) }
        XCTAssertEqual(MeterCheck.of(meterMgDl: 110, atMillis: atMillis(6), readings: readings),
                       MeterCheck(meterMgDl: 110, sensorMgDl: 130))
        XCTAssertNil(MeterCheck.of(meterMgDl: 110, atMillis: atMillis(20), readings: readings))
        XCTAssertNil(MeterCheck.of(meterMgDl: 0, atMillis: atMillis(0), readings: readings))
    }

    func testFingerPricksComparedWithSensor() {
        let events = [event(1, 600, .fingerstick, 100), event(2, 600, .fingerstick, 120), event(3, 600, .fingerstick, 60)]
        let meter = Insight.meterAgreement(checks: 3, agreeing: 2, meanDiffPercent: 40)
        XCTAssertTrue(analyze(series(6) { _, _ in 120 }, events).contains(meter))
        XCTAssertEqual(meter.level, .attention)
    }

    func testRangeSummarySplitsTimeIntoFiveBands() throws {
        let readings = series(6) { _, minute in
            switch minute {
            case ..<60: return 50
            case ..<120: return 60
            case ..<1200: return 120
            case ..<1380: return 200
            default: return 300
            }
        }
        let s = try XCTUnwrap(InsightEngine.summary(readings, now: now))
        XCTAssertEqual(s.veryLow + s.low + s.inRange + s.high + s.veryHigh, 100, accuracy: 1e-9)
        XCTAssertEqual(s.inRange, 75, accuracy: 1e-9)
        XCTAssertEqual(s.high, 12.5, accuracy: 1e-9)
        XCTAssertEqual(s.veryLow, 100 / 24.0, accuracy: 1e-9)
        XCTAssertNil(InsightEngine.summary([], now: now))
    }

    func testTooLittleDataGivesNoClaims() {
        let out = analyze(series(2) { _, _ in 120 }, endingAt: at(2, 0))
        XCTAssertEqual(out.count, 1)
        guard let first = out.first, case .notEnoughData = first else { return XCTFail("Expected insufficient data") }
    }

    func testSteadyDaysMeetConsensusTargets() throws {
        let out = analyze(series(6) { _, _ in 120 })
        let target = try XCTUnwrap(out.compactMap { insight -> Insight.Targets? in
            if case .targets(let target) = insight { return target }
            return nil
        }.first)
        XCTAssertEqual(target.inRange, 100)
        XCTAssertEqual(target.level, .good)
        XCTAssertEqual(target.gmiPercent, 6.2)
        XCTAssertTrue(out.contains(.variability(cvPercent: 0)))
        XCTAssertEqual(Insight.variability(cvPercent: 0).level, .good)
    }

    func testPercentagesAreTimeWeighted() {
        let readings = (0..<60).map { read(day0, $0, 100) } + [read(day0, 60, 300)]
        let weightedNow = day0.addingTimeInterval(3600 + 15 * 60)
        let out = analyze(readings, endingAt: weightedNow)
        XCTAssertEqual(out.count, 1)
        guard let first = out.first, case .notEnoughData = first else { return XCTFail("Expected insufficient data") }
        XCTAssertEqual(InsightEngine.cvPercent(readings, now: weightedNow), 57)
    }

    func testLowEpisodesRequire15Minutes() {
        let dip = [100, 65, 62, 60, 64, 75].enumerated().map { read(day0, $0.offset * 5, $0.element) }
        XCTAssertEqual(InsightEngine.lowEpisodes(dip).count, 1)
        let blip = [100, 65, 66, 80].enumerated().map { read(day0, $0.offset * 5, $0.element) }
        XCTAssertTrue(InsightEngine.lowEpisodes(blip).isEmpty)
    }

    private func recurringLowSeries() -> [Reading] {
        series(6) { day, minute in [1, 2, 4, 5].contains(day) && (180...210).contains(minute) ? 60 : 130 }
    }

    func testSameHourLowsRecurAcrossDays() throws {
        let lows = try XCTUnwrap(analyze(recurringLowSeries()).compactMap { insight -> Insight.RecurringLows? in
            if case .recurringLows(let lows) = insight { return lows }
            return nil
        }.first)
        XCTAssertEqual(lows.fromHour, 3)
        XCTAssertEqual(lows.toHour, 4)
        XCTAssertEqual(lows.days, 4)
        XCTAssertTrue(lows.overnight)
        XCTAssertEqual(Insight.recurringLows(lows).level, .urgent)
    }

    func testAfternoonHighsRecur() {
        let readings = series(6) { _, minute in (14 * 60..<17 * 60).contains(minute) ? 230 : 120 }
        XCTAssertTrue(analyze(readings).contains(.recurringHighs(fromHour: 14, toHour: 17, percentOfDays: 100)))
    }

    func testDawnRiseExcludesBreakfast() {
        let readings = series(6) { _, minute in
            if (3 * 60..<6 * 60).contains(minute) { return 100 }
            return (7 * 60..<8 * 60).contains(minute) ? 145 : 120
        }
        XCTAssertTrue(analyze(readings).contains(.dawnRise(nightsWithRise: 6, nights: 6, medianRise: 45)))
        let breakfasts = (0..<6).map { event($0, 6 * 60 + 30, .carb, 40) }
        XCTAssertFalse(analyze(readings, breakfasts).contains {
            if case .dawnRise = $0 { return true }
            return false
        })
    }

    func testMealOutcomesReportBreakfastHighs() throws {
        let readings = series(6) { _, minute in
            if (480...540).contains(minute) { return 120 + (minute - 480) * 140 / 60 }
            return (541...630).contains(minute) ? 230 : 120
        }
        let events = (0..<5).flatMap { [event($0, 8 * 60, .carb, 60), event($0, 8 * 60, .insulin, 5)] }
        let meals = analyze(readings, events).compactMap { insight -> Insight.MealOutcomes? in
            if case .mealOutcomes(let meal) = insight { return meal }
            return nil
        }
        XCTAssertEqual(meals.count, 1)
        let breakfast = try XCTUnwrap(meals.first)
        XCTAssertEqual(breakfast.slot, .breakfast)
        XCTAssertEqual(breakfast.meals, 5)
        XCTAssertEqual(breakfast.highAt2h, 5)
        XCTAssertEqual(breakfast.level, .attention)
    }

    func testEarlierBolusesRiseLess() {
        let readings = series(6) { day, minute in (810...900).contains(minute) ? 120 + (day < 3 ? 40 : 110) : 120 }
        let events = (0..<6).flatMap { day in
            [event(day, 13 * 60, .carb, 50), event(day, 13 * 60 - (day < 3 ? 15 : 0), .insulin, 5)]
        }
        let insight = Insight.preBolus(earlyMeals: 3, lateMeals: 3, earlyRise: 40, lateRise: 110)
        XCTAssertTrue(analyze(readings, events).contains(insight))
        XCTAssertEqual(insight.level, .good)
    }

    func testLowsAfterStackedRapidDoses() {
        let readings = series(6) { day, minute in [1, 3].contains(day) && (960...990).contains(minute) ? 60 : 130 }
        let events = [1, 3].flatMap { [event($0, 12 * 60, .insulin, 4), event($0, 14 * 60, .insulin, 3)] }
        XCTAssertTrue(analyze(readings, events).contains(.stacking(lowsAfterStacking: 2, totalLows: 2)))
    }

    func testCarbResponseComparesRisePerTenGrams() {
        let readings = series(6) { _, minute in
            if (480...540).contains(minute) { return 120 + (minute - 480) * 80 / 60 }
            if (1140...1200).contains(minute) { return 120 + (minute - 1140) * 40 / 60 }
            return 120
        }
        let events = (0..<5).flatMap { [event($0, 8 * 60, .carb, 40), event($0, 19 * 60, .carb, 40)] }
        let slots = [Insight.SlotRise(slot: .breakfast, per10g: 20, meals: 5), .init(slot: .dinner, per10g: 10, meals: 5)]
        XCTAssertTrue(analyze(readings, events).contains(.carbResponse(slots: slots, peakMinutes: 60)))
    }

    func testRichMealsAreStillUpAfterFourHours() {
        let readings = series(6) { day, minute in
            guard (810...1035).contains(minute) else { return 120 }
            if day < 3 { return 180 }
            return minute < 900 ? 170 : 120
        }
        let events = (0..<6).map { day in
            var meal = event(day, 13 * 60, .carb, 50)
            meal.fat = day < 3 ? 30 : 5
            return meal
        }
        let insight = Insight.richMeals(rich: 3, lean: 3, richPeak: 30, leanPeak: 30, richAt4h: 60, leanAt4h: 0)
        XCTAssertTrue(analyze(readings, events).contains(insight))
        XCTAssertEqual(insight.level, .attention)
        XCTAssertTrue(InsightEngine.richMeal(fat: nil, protein: 25))
    }

    func testLowsFollowedByHighsAreRebounds() {
        let readings = series(6) { day, minute in
            if (180...205).contains(minute) { return 60 }
            return day % 2 == 1 && (240...270).contains(minute) ? 220 : 130
        }
        XCTAssertTrue(analyze(readings).contains(.rebounds(rebounds: 3, lows: 6)))
    }

    func testLowsWithinADayOfWorkout() {
        let readings = series(6) { day, minute in [2, 4].contains(day) && (120...145).contains(minute) ? 62 : 130 }
        let events = [event(1, 18 * 60, .activity, 45), event(3, 18 * 60, .activity, 30), event(4, 18 * 60, .activity, 5)]
        XCTAssertTrue(analyze(readings, events).contains(.activityLows(followed: 2, workouts: 2, overnight: 2)))
    }

    func testNightsInRangeAndWithLows() {
        let readings = series(6) { day, minute in
            if day == 2 && (60...90).contains(minute) { return 60 }
            return day == 4 && (120...180).contains(minute) ? 200 : 120
        }
        XCTAssertTrue(analyze(readings).contains(.nights(inRange: 4, nights: 6, withLows: 1)))
    }

    func testThisWeekComparedWithLast() {
        let readings = series(14) { day, minute in day < 7 && (720...1080).contains(minute) ? 220 : 120 }
        let out = analyze(readings, endingAt: at(14, 0))
        let week = out.first {
            if case .weekOverWeek = $0 { return true }
            return false
        }
        guard let week, case .weekOverWeek(let inRange, let before, let mean, let meanBefore, _, _) = week else {
            return XCTFail("Expected week-over-week insight")
        }
        XCTAssertEqual(inRange, 100)
        XCTAssertLessThan(before, 80)
        XCTAssertLessThan(mean, meanBefore)
        XCTAssertEqual(week.level, .good)
    }

    func testMostSeriousObservationsComeFirst() {
        XCTAssertEqual(analyze(recurringLowSeries()).first?.level, .urgent)
    }

    private func treatment(_ hours: Double, _ grams: Double, treatment: Bool = true) -> LogEntry {
        let base = date("2026-10-10T12:00:00Z")
        return LogEntry(at: base.addingTimeInterval(hours * 3600), kind: .carb, value: grams, treatment: treatment)
    }

    func testLowTreatmentAmountsSecondRoundsAndRebounds() {
        let base = date("2026-10-10T12:00:00Z")
        let events = [treatment(0, 30), treatment(0.25, 15), treatment(24, 30), treatment(48, 15), treatment(60, 80, treatment: false)]
        let readings = [read(base, 60, 210), read(base, 25 * 60, 150), read(base, 49 * 60, 190)]
        XCTAssertEqual(InsightEngine.treatments(events, readings), .lowTreatments(lows: 3, medianGrams: 30, secondRounds: 1, rebounds: 2))
    }

    func testLessThanThreeTreatmentsGiveNoFinding() {
        XCTAssertNil(InsightEngine.treatments([treatment(0, 15), treatment(24, 15)], []))
    }

    func testCleanNightsWithARiseShowBasalDrift() throws {
        let start = date("2026-10-01T00:00:00Z")
        let readings = (0..<5).flatMap { day -> [Reading] in
            let midnight = start.addingTimeInterval(Double(day) * 86_400)
            return (-24...78).map { i in read(midnight, 5 * i, 110 + max(i, 0) * 50 / 72) }
        }
        let basal = (0..<6).map { day in LogEntry(at: start.addingTimeInterval(Double(day * 24 - 2) * 3600), kind: .basal, value: 20) }
        let insight = try XCTUnwrap(InsightEngine.basalDrift(readings, events: basal, timeZone: zone))
        guard case .basalDrift(let nights, let drifting, _) = insight else { return XCTFail("Expected basal drift") }
        XCTAssertEqual(nights, 5)
        XCTAssertEqual(drifting, 5)
        XCTAssertEqual(insight.level, .attention)
        let meals = (0..<5).map { day in LogEntry(at: start.addingTimeInterval(Double(day * 24 - 1) * 3600), kind: .carb, value: 40) }
        XCTAssertNil(InsightEngine.basalDrift(readings, events: basal + meals, timeZone: zone))
    }

    func testActivityKindNeedsThreeEntriesAndReportsChange() {
        let start = date("2026-10-01T17:00:00Z")
        let acts = (0..<3).map { day in
            LogEntry(at: start.addingTimeInterval(Double(day) * 86_400), kind: .activity, value: 60, note: "Strength training · Hard")
        }
        let readings = acts.flatMap { [read($0.at, 0, 100), read($0.at, 120, 140)] }
        let kind = KindEffect(kind: "Strength training", count: 3, change: 40, nightLowest: nil, otherNightsLowest: nil)
        XCTAssertEqual(InsightEngine.activityEffects(readings, events: acts, timeZone: zone), .activityEffects(kinds: [kind]))
        XCTAssertNil(InsightEngine.activityEffects(readings, events: Array(acts.prefix(2)), timeZone: zone))
    }

    private func targets(below70: Int = 5) -> Insight {
        .targets(.init(days: 14, coveragePercent: 90, inRange: 72, below70: below70, below54: 1,
                       above180: 22, above250: 3, meanMgDl: 150, gmiPercent: 6.9))
    }

    private var nightLows: Insight {
        .recurringLows(.init(fromHour: 2, toHour: 5, days: 4, episodes: 4, totalEpisodes: 6))
    }

    private func digest(_ insights: Insight...) -> InsightDigest {
        InsightDigestBuilder.build(insights, events: [], now: date("2026-10-12T12:00:00Z"), timeZone: zone)
    }

    func testDigestTellsLowsOnceAndPicksApplicableAction() throws {
        let d = digest(targets(), nightLows, .nights(inRange: 8, nights: 14, withLows: 4),
                       .stacking(lowsAfterStacking: 1, totalLows: 6), .variability(cvPercent: 40))
        let one = try XCTUnwrap(d.oneThing)
        guard case .lowsStory = one.insight else { return XCTFail("Expected lows story") }
        XCTAssertEqual(one.action(on: InEffect(goingLow: false)), .turnOnGoingLow)
        XCTAssertEqual(one.action(on: InEffect(goingLow: true)), .lookAt)
        XCTAssertFalse((d.alsoWorth + d.more).contains { finding in
            switch finding.insight {
            case .nights, .stacking: return true
            default: return false
            }
        })
    }

    func testDigestOffersWorkoutCheckFirst() throws {
        let one = try XCTUnwrap(digest(targets(), nightLows, .activityLows(followed: 3, workouts: 5, overnight: 1)).oneThing)
        guard case .lowsStory(let story) = one.insight else { return XCTFail("Expected lows story") }
        XCTAssertEqual(story.cause, .workouts)
        XCTAssertEqual(one.action(on: InEffect()), .turnOnWorkoutCheck)
        XCTAssertEqual(one.action(on: InEffect(workoutCheck: true)), .turnOnGoingLow)
    }

    func testDigestFoldsFindingsAfterThreeMore() {
        let highs = Insight.recurringHighs(fromHour: 13, toHour: 16, percentOfDays: 60)
        let nights = Insight.nights(inRange: 12, nights: 14, withLows: 0)
        let d = digest(targets(below70: 2), highs, .dawnRise(nightsWithRise: 10, nights: 14, medianRise: 40),
                       .variability(cvPercent: 41), .rotation(site: .abdomenLeft, count: 8, total: 10, longActing: false), nights)
        XCTAssertEqual(d.oneThing?.insight, highs)
        XCTAssertEqual(d.alsoWorth.count, 3)
        XCTAssertTrue(d.more.contains { $0.insight == nights })
    }

    func testDigestSaysWhatToLog() {
        XCTAssertEqual(digest(.notEnoughData(daysWithData: 2, coveragePercent: 60)).notEnough, .readings(days: 2))
        let calm = digest(targets(below70: 2), .variability(cvPercent: 30))
        XCTAssertNil(calm.oneThing)
        XCTAssertEqual(calm.notEnough, .meals(days: 0))
    }
}
