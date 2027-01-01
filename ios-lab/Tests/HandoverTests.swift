import XCTest
@testable import SukoonCore

/// Made-up values only: the fake sensor's, with a changed ID where a "real" one is needed.
final class HandoverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let other = "0f02ad49fe9307e0"

    /// `left`: minutes until the sensor ends.
    private func code(kind: String = "real", uid: String? = nil, left: Int = 600, old: Double = 60, patch: String = FakeSensor.patchInfo, memory: [UInt8]? = nil, count: Int = 41) -> String {
        let memory = memory ?? bytes(hex: FakeSensor.memory)
        let age = Libre2.lifetimeMinutes(bytes(hex: FakeSensor.memory)) - left
        let start = Int((now.timeIntervalSince1970 - Double(age * 60)) * 1000)
        return """
        {"v":1,"kind":"\(kind)","uid":"\(uid ?? (kind == "fake" ? FakeSensor.uid : other))","patch":"\(patch)","fram":"\(Data(memory).base64EncodedString())",\
        "start":\(start),"count":\(count),"mac":"AA:BB:CC:DD:EE:FF","at":\(Int(now.timeIntervalSince1970 - old))}
        """
    }

    private func refusal(_ text: String) -> Handover.Refusal? {
        do { _ = try Handover.read(text, now: now); return nil } catch { return error as? Handover.Refusal }
    }

    func testAGoodCodeInTheLastDayIsAccepted() throws {
        let h = try Handover.read(code(), now: now)
        XCTAssertEqual(h.count, 41)
        XCTAssertEqual(h.endsAt.timeIntervalSince(now), 600 * 60, accuracy: 1)
        XCTAssertEqual(h.handBackAt.timeIntervalSince(now), 23 * 60, accuracy: 1)
    }

    func testEverythingElseIsRefused() {
        XCTAssertEqual(refusal("https://example.invalid"), .unreadable)
        XCTAssertEqual(refusal(code(old: 601)), .tooOld)
        XCTAssertEqual(refusal(code(old: -300)), .tooOld)
        XCTAssertEqual(refusal(code(left: 24 * 60 + 1)), .notLastDay)
        XCTAssertEqual(refusal(code(left: 60)), .nearlyOver)
        XCTAssertEqual(refusal(code(left: 0)), .age)
        XCTAssertEqual(refusal(code(patch: "E50003000000")), .values)
        XCTAssertEqual(refusal(code(count: -1)), .values)
        XCTAssertEqual(refusal(code().replacingOccurrences(of: "\"start\":", with: "\"start\":9e99,\"was\":")), .unreadable, "must not crash")
        var broken = bytes(hex: FakeSensor.memory)
        broken[330] ^= 1
        XCTAssertEqual(refusal(code(memory: broken)), .values)
        XCTAssertEqual(refusal(code(memory: Array(broken.prefix(100)))), .values)
        XCTAssertEqual(refusal(code(uid: FakeSensor.uid)), .values, "the fake sensor can't pose as a real one")
        XCTAssertEqual(refusal(code(kind: "fake", uid: other)), .values, "a real sensor can't pose as the fake one")
    }

    func testAPracticeNeedsNoLastDay() {
        XCTAssertNil(refusal(code(kind: "fake", left: 5000)))
    }

    func testOnlyAnExactMatchIsTheSensor() throws {
        let h = try Handover.read(code(), now: now)
        let id = Array(bytes(hex: other).prefix(6))
        XCTAssertTrue(h.isSensor(name: nil, manufacturerData: [0x90, 0x05] + id))
        XCTAssertTrue(h.isSensor(name: "AABBCCDDEEFF", manufacturerData: nil))
        XCTAssertTrue(h.isSensor(name: "aa:bb:cc:dd:ee:ff", manufacturerData: nil))
        XCTAssertFalse(h.isSensor(name: "AABBCCDDEEFE", manufacturerData: nil))
        XCTAssertFalse(h.isSensor(name: nil, manufacturerData: id))
        XCTAssertFalse(h.isSensor(name: "ABBOTT", manufacturerData: [0x90, 0x05] + id.reversed()))
        XCTAssertFalse(h.isSensor(name: nil, manufacturerData: nil))
    }

    func testAPacketMustBeThisSensorsAndThisMinutes() throws {
        let packet = bytes(hex: Vectors.packet)
        func fake(age: Int) throws -> Handover {
            try Handover.read(code(kind: "fake", left: Libre2.lifetimeMinutes(bytes(hex: FakeSensor.memory)) - age), now: now)
        }
        XCTAssertEqual(try fake(age: Vectors.age).open(packet, now: now)?.age, Vectors.age)
        XCTAssertNil(try fake(age: Vectors.age + 60).open(packet, now: now), "an hour out isn't this sensor's minute")
        XCTAssertNil(try Handover.read(code(), now: now).open(packet, now: now), "another sensor's packet")
    }

    func testThreeLoginsAndNumbersOnlyGoUp() throws {
        var budget = LoginBudget()
        XCTAssertEqual(budget.next(after: 41), 42)
        budget = try JSONDecoder().decode(LoginBudget.self, from: JSONEncoder().encode(budget)) // the app was closed
        XCTAssertEqual(budget.next(after: 41), 43)
        XCTAssertEqual(budget.next(after: 60), 61)
        XCTAssertNil(budget.next(after: 60))
    }

    func testTheLockedTenMinutes() {
        func run(_ minutes: [Int], unlockedFrom: Int = 99) -> TestRecord {
            var r = TestRecord()
            for m in 0..<3 { r.add(at: now.addingTimeInterval(Double(m - 3) * 60), age: 97 + m, locked: false) }
            for m in minutes { r.add(at: now.addingTimeInterval(Double(m * 60)), age: 100 + m, locked: m < unlockedFrom) }
            return r
        }
        let end = now.addingTimeInterval(601)
        XCTAssertEqual(TestRecord().locked(now: end), .notYet)
        XCTAssertEqual(run([0, 1]).locked(now: now.addingTimeInterval(90)), .running(2))
        XCTAssertFalse(run(Array(0..<9)).passed(now: now.addingTimeInterval(540)), "not over yet")
        XCTAssertTrue(run([0, 1, 2, 4, 5, 6, 8, 9]).passed(now: end))
        XCTAssertFalse(run([0, 1, 2, 4, 5, 6, 8]).passed(now: end))
        XCTAssertFalse(run(Array(0..<10), unlockedFrom: 5).passed(now: end), "unlocked half-way")
        var again = run(Array(0..<10))
        again.unlocked()
        XCTAssertEqual(again.locked(now: end), .notYet, "picked up in between: the ten minutes start over")
        XCTAssertFalse(run([0, 0, 1, 2, 3, 4, 5, 6]).passed(now: end), "the same minute twice counts once")
    }
}

/// A sensor this iPhone keeps.
extension HandoverTests {
    func testOnlyTheLockLetsARealSensorStay() throws {
        XCTAssertFalse(RealSensor.mayStay, "opens only after the supervised test and a new yes")
        let text = code(left: 600)
        XCTAssertThrowsError(try KeptSensor(code: text, now: now)) { XCTAssertEqual($0 as? Handover.Refusal, .locked) }
        // And one saved by a version where it was open is left alone by one where it isn't.
        let open = try KeptSensor(code: text, now: now, realMayStay: true)
        XCTAssertNil(open.handover())
        XCTAssertNotNil(open.handover(realMayStay: true))
    }

    func testLoginNumbersNeverRepeatAndStopAfterThree() throws {
        var kept = try KeptSensor(code: code(kind: "fake", left: 600), now: now)
        let first = try XCTUnwrap(kept.nextLogin())
        kept = try JSONDecoder().decode(KeptSensor.self, from: JSONEncoder().encode(kept)) // the app was closed in between
        XCTAssertEqual([kept.nextLogin(), kept.nextLogin(), kept.nextLogin()], [first + 1, first + 2, nil])
        kept.heard()
        XCTAssertEqual(kept.nextLogin(), first + 3)
        var later = try KeptSensor(code: code(kind: "fake", left: 600), now: now, after: first + 3) // the same code scanned again
        XCTAssertEqual(later.nextLogin(), first + 4)
    }

    func testReadingsComeBackFromTheirLines() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let text = ReadingLog.line(Reading(at: t, mgDl: 100)) + ReadingLog.line(Reading(at: t.addingTimeInterval(60), mgDl: 101)) + ReadingLog.line(Reading(at: t, mgDl: 102)) + "1800000120 9\nbroken\n18000001"
        XCTAssertEqual(ReadingLog.read(text, since: t), [Reading(at: t, mgDl: 102), Reading(at: t.addingTimeInterval(60), mgDl: 101)])
        XCTAssertTrue(ReadingLog.read(text, since: t.addingTimeInterval(61)).isEmpty)
    }

    func testTheArrowIsWorkedOutForThisPhonesOwnSensor() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let falling = (0...20).map { Reading(at: t.addingTimeInterval(Double($0 - 20) * 60), mgDl: 125 - Int(Double($0) * 1.5)) }
        XCTAssertEqual(DoseGate.current(falling, [], now: t)?.trend, .falling)
        XCTAssertEqual(Calibrator.pairs([LogEntry(at: t, kind: .fingerstick, value: 99)], raw: falling).first?.trend, .falling)
    }
}
