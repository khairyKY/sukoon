import XCTest
@testable import SukoonCore

/// The same cases as the Android app's AlarmEngineTest.kt and ReadingBatchTest.kt. Change them together.
final class AlarmEngineTests: XCTestCase {
    private let t0 = ISO8601DateFormatter().date(from: "2026-10-03T03:00:00Z")!
    private let utc = TimeZone(identifier: "UTC")!
    private let settings = AlarmSettings()

    private func at(_ minute: Int) -> Date { t0.addingTimeInterval(Double(minute * 60)) }
    private func r(_ minute: Int, _ mgDl: Int) -> Reading { Reading(at: at(minute), mgDl: mgDl) }
    private func with(_ change: (inout AlarmSettings) -> Void) -> AlarmSettings { var s = settings; change(&s); return s }

    private func evaluate(_ readings: [Reading], _ minute: Int, _ s: AlarmSettings? = nil, _ state: AlarmState = AlarmState(), pausedUntil: Date? = nil) -> Evaluation {
        AlarmEngine.evaluate(readings, now: at(minute), settings: s ?? settings, state: state, timeZone: utc, pausedUntil: pausedUntil)
    }

    /// One reading a minute; returns the minutes at which `type` fired.
    private func fired(_ type: AlarmType, _ values: [Int], _ s: AlarmSettings? = nil) -> [Int] {
        var state = AlarmState()
        var readings: [Reading] = []
        return values.indices.filter { i in
            readings.append(r(i, values[i]))
            let e = evaluate(Array(readings.suffix(30)), i, s, state)
            state = e.state
            return e.fire.contains { $0.type == type }
        }
    }

    func testFallingFast() {
        XCTAssertEqual(fired(.fallingFast, (0...12).map { 160 - 3 * $0 }).count, 1)
        let near = (0...8).map { 110 - 3 * $0 }
        XCTAssertEqual(fired(.fallingFast, near), [])
        XCTAssertFalse(fired(.goingLow, near).isEmpty)
        XCTAssertEqual(fired(.fallingFast, (0...12).map { 150 - $0 }), [])
        let rising = (0...12).map { 100 + 3 * $0 }
        XCTAssertEqual(fired(.risingFast, rising), [])
        XCTAssertEqual(fired(.risingFast, rising, with { $0.fastRiseEnabled = true }).count, 1)
    }

    func testAPauseHoldsBackEverythingButUrgentLow() {
        let until = at(60)
        XCTAssertTrue(evaluate([r(0, 250)], 0, pausedUntil: until).fire.isEmpty)
        XCTAssertTrue(evaluate([r(0, 65)], 0, pausedUntil: until).fire.isEmpty)
        XCTAssertEqual(evaluate([r(0, 50)], 0, pausedUntil: until).fire.map(\.type), [.urgentLow])
        let held = evaluate([r(30, 250)], 30, pausedUntil: until)
        XCTAssertEqual(Set(held.state.activeSince.keys), [.high])
        XCTAssertEqual(evaluate([r(61, 250)], 61, nil, held.state, pausedUntil: until).fire.map(\.type), [.high])
    }

    func testQuietHoursNeverHoldBackLows() {
        let quiet = with { $0.quietHighsFrom = 22; $0.quietHighsTo = 7 } // t0 is 03:00
        XCTAssertTrue(evaluate([r(0, 300)], 0, quiet).fire.isEmpty)
        XCTAssertEqual(evaluate([r(0, 50)], 0, quiet).fire.map(\.type), [.urgentLow])
        XCTAssertEqual(evaluate([r(240, 300)], 240, quiet).fire.map(\.type), [.high])
        XCTAssertTrue(quiet.quiet(atHour: 23) && quiet.quiet(atHour: 6) && !quiet.quiet(atHour: 7) && !quiet.quiet(atHour: 21))
    }

    func testUrgentLowRepeatsEveryFiveMinutes() {
        let values = Array(repeating: 50, count: 12)
        XCTAssertEqual(fired(.urgentLow, values), [0, 5, 10])
        XCTAssertEqual(fired(.low, values), [])
    }

    func testLowRepeatsAndClearsWithHysteresis() {
        let values = Array(repeating: 65, count: 20) + [72, 74] + Array(repeating: 76, count: 5)
        XCTAssertEqual(fired(.low, values), [0, 15])
        var state = AlarmState()
        var clearedAt: Int?
        for i in values.indices {
            let e = evaluate((0...i).suffix(30).map { r($0, values[$0]) }, i, nil, state)
            state = e.state
            if e.cleared.contains(.low), clearedAt == nil { clearedAt = i }
        }
        XCTAssertEqual(clearedAt, 22)
    }

    func testRecoveringFromUrgentLowIsTheSameEpisode() {
        let values = [50, 50, 52, 61, 63, 64]
        XCTAssertEqual(fired(.urgentLow, values), [0])
        XCTAssertEqual(fired(.low, values), [])
    }

    func testSnoozeAndItsCapForUrgentLow() {
        let low = AlarmEngine.snooze(evaluate([r(0, 65)], 0).state, .low, minutes: 30, now: at(0))
        XCTAssertTrue(evaluate([r(20, 65)], 20, nil, low).fire.isEmpty)
        XCTAssertEqual(evaluate([r(31, 65)], 31, nil, low).fire.map(\.type), [.low])
        let urgent = AlarmEngine.snooze(evaluate([r(0, 48)], 0).state, .urgentLow, minutes: 60, now: at(0))
        XCTAssertEqual(evaluate([r(5, 48)], 5, nil, urgent).fire.map(\.type), [.urgentLow])
    }

    func testHigh() {
        XCTAssertEqual(fired(.high, Array(repeating: 260, count: 70)), [0, 60])
        XCTAssertEqual(fired(.high, Array(repeating: 260, count: 10), with { $0.highEnabled = false }), [])
    }

    func testGoingLowFiresOnceBeforeTheLowLine() {
        let minutes = fired(.goingLow, (0..<10).map { 120 - $0 * 3 })
        XCTAssertEqual(minutes.count, 1)
        XCTAssertGreaterThanOrEqual(minutes.first ?? 0, 5)
    }

    func testOldReadingsNeverSoundButSilenceDoes() {
        XCTAssertFalse(evaluate([r(0, 45)], 15).fire.contains { $0.type == .urgentLow })
        XCTAssertEqual(evaluate([r(0, 45)], 20).fire.map(\.type), [.signalLoss])
        XCTAssertTrue(evaluate([], 60).fire.isEmpty)
        let first = evaluate([r(0, 120)], 20)
        let later = evaluate([r(0, 120)], 50, nil, first.state)
        XCTAssertEqual(later.fire.map(\.type), [.signalLoss])
        XCTAssertTrue(later.cleared.isEmpty)
    }

    func testSettingsAreClamped() {
        let s = with { $0.low = 40; $0.high = 1000; $0.signalLossMinutes = 1 }.sanitized()
        XCTAssertEqual([s.low, s.high, s.signalLossMinutes], [60, 400, 10])
    }

    // MARK: Monitor

    private func add(_ m: inout Monitor, _ points: [(Int, Int)], age: Int) -> Bool {
        m.add(age: age, points: points.map { Libre2.Point(minute: $0.0, mgDl: $0.1) }, lifetimeMinutes: 21600, now: at(age - 1500))
    }

    func testALowThatEndedDuringAGapDoesNotSound() {
        XCTAssertEqual(evaluate([r(-9, 50)], 0).fire.map(\.type), [.urgentLow]) // judged alone it would
        var m = Monitor()
        XCTAssertTrue(add(&m, [(1491, 50), (1494, 62), (1500, 95)], age: 1500))
        XCTAssertTrue(m.evaluate(now: at(0), settings: settings).fire.isEmpty)
        XCTAssertTrue(add(&m, [(1500, 95), (1501, 52)], age: 1501))
        XCTAssertEqual(m.evaluate(now: at(1), settings: settings).fire.map(\.type), [.urgentLow])
    }

    func testFirstHourAndEndedSensorsAreIgnored() {
        var m = Monitor()
        XCTAssertFalse(add(&m, [(30, 50)], age: 30))
        XCTAssertFalse(add(&m, [(21600, 50)], age: 21600))
        XCTAssertFalse(add(&m, [(1500, 5)], age: 1500))
        XCTAssertNil(m.newest)
    }

    func testSilenceStillSoundsAfterHoursAndAfterARestart() throws {
        var m = Monitor()
        XCTAssertTrue(add(&m, [(1500, 120)], age: 1500))
        XCTAssertEqual(m.evaluate(now: at(20), settings: settings).fire.map(\.type), [.signalLoss])
        var back = try JSONDecoder().decode(Monitor.self, from: JSONEncoder().encode(m))
        XCTAssertTrue(back.evaluate(now: at(25), settings: settings).fire.isEmpty) // remembers it already sounded
        XCTAssertEqual(back.evaluate(now: at(180), settings: settings).fire.map(\.type), [.signalLoss])
    }

    func testTheSameMinuteIsKeptOnce() {
        var m = Monitor()
        XCTAssertTrue(add(&m, [(1499, 100), (1500, 101)], age: 1500))
        XCTAssertTrue(add(&m, [(1499, 100), (1500, 101), (1501, 102)], age: 1501))
        XCTAssertEqual(m.readings.map(\.mgDl), [100, 101, 102])
        XCTAssertTrue(add(&m, [(1502, 90), (1502, 91)], age: 1502)) // twice in one packet
        XCTAssertEqual(m.readings.map(\.mgDl), [100, 101, 102, 91])
    }

    // MARK: answering an alarm that sounds

    /// Android's AlarmType.defaultSnooze, for the same settings.
    func testEveryAlarmHasItsOwnSnooze() {
        var s = AlarmSettings(); s.lowSnoozeMinutes = 20; s.highSnoozeMinutes = 90
        XCTAssertEqual(AlarmType.allCases.map { $0.snoozeMinutes(s) }, [5, 20, 30, 90, 30, 30, 30])
        XCTAssertEqual(AlarmType.allCases.filter(\.once), [.goingLow, .fallingFast, .risingFast])
    }

    func testAnsweringOneAlarmNeverQuietsAnother() {
        for type in AlarmType.allCases {
            let after = AlarmEngine.snooze(AlarmState(), type, minutes: type.snoozeMinutes(settings), now: at(0))
            XCTAssertEqual(Set(after.snoozedUntil.keys), [type])
        }
    }

    func testAWorseAlarmStillSoundsRightAfterAnAnswer() {
        var state = AlarmEngine.evaluate([r(0, 200)], now: at(0), settings: settings, state: AlarmState(), timeZone: utc).state
        state = AlarmEngine.snooze(state, .high, minutes: AlarmType.high.snoozeMinutes(settings), now: at(0))
        let low = AlarmEngine.evaluate([r(0, 200), r(1, 65)], now: at(1), settings: settings, state: state, timeZone: utc)
        XCTAssertEqual(low.fire.map(\.type), [.low])
        state = AlarmEngine.snooze(low.state, .low, minutes: AlarmType.low.snoozeMinutes(settings), now: at(1))
        XCTAssertEqual(AlarmEngine.evaluate([r(1, 65), r(2, 50)], now: at(2), settings: settings, state: state, timeZone: utc).fire.map(\.type), [.urgentLow])
    }

    func testAnAnsweredAlarmComesBackWhenTheBarSays() {
        for (type, mgDl) in [(AlarmType.urgentLow, 50), (.low, 65), (.high, 220)] {
            let minutes = type.snoozeMinutes(settings)
            var state = AlarmEngine.evaluate([r(0, mgDl)], now: at(0), settings: settings, state: AlarmState(), timeZone: utc).state
            state = AlarmEngine.snooze(state, type, minutes: minutes, now: at(0))
            XCTAssertEqual(AlarmEngine.evaluate([r(minutes - 1, mgDl)], now: at(minutes - 1), settings: settings, state: state, timeZone: utc).fire, [])
            XCTAssertEqual(AlarmEngine.evaluate([r(minutes, mgDl)], now: at(minutes), settings: settings, state: state, timeZone: utc).fire.map(\.type), [type])
        }
    }

    /// Opened by a "going low" alarm, answered before the first reading came in: the same fall doesn't ring again.
    func testAnAnsweredOneTimeAlarmStaysAnsweredInItsEpisode() {
        var state = AlarmEngine.snooze(AlarmState(), .goingLow, minutes: 30, now: at(0))
        for minute in stride(from: 0, through: 40, by: 1) {
            let v = 110 - (minute % 5)
            let fall = [r(minute - 10, v + 30), r(minute - 5, v + 15), r(minute, v)]
            let result = AlarmEngine.evaluate(fall, now: at(minute), settings: settings, state: state, timeZone: utc)
            XCTAssertNotNil(result.state.activeSince[.goingLow], "\(minute)")
            XCTAssertFalse(result.fire.contains { $0.type == .goingLow }, "\(minute)")
            state = result.state
        }
    }
}
