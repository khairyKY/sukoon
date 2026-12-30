import XCTest
@testable import SukoonCore

/// The first three use the Android app's own numbers (Libre2Test.kt); the rest come from the Python copy.
final class Libre2Tests: XCTestCase {
    private let uid = bytes(hex: "0E02AD49FE9307E0")
    private let patch = bytes(hex: "9D08300136C6")
    private let fakeMemory = bytes(hex: FakeSensor.memory)

    func testChecksumAndDecodingMatchAndroid() throws {
        XCTAssertEqual(Libre2.crc16(Array("123456789".utf8)), 0xF689)
        var packet = bytes(hex: "F3B2C2FD1B6F942EB1FB00FECE5045C2BECC49E99231BBB61D2C685703C09C91C491DAE1E0211CBB8A08558C49D9")
        XCTAssertEqual(try Libre2.decryptBle(uid: uid, data: packet), bytes(hex: "9B58DF805FA47991F89245DB09D24A0EEE40E9641769C0E8F0D6161A7A916AE8647CC88EFDD8DF7C34125694"))
        packet[10] ^= 1
        XCTAssertThrowsError(try Libre2.decryptBle(uid: uid, data: packet))
        XCTAssertThrowsError(try Libre2.decryptBle(uid: uid, data: [1, 2, 3]))
    }

    func testLoginMatchesAndroid() {
        XCTAssertEqual(Libre2.loginPayload(uid: uid, patchInfo: patch, count: 1), bytes(hex: "2B0000009A855339447B9B9B"))
        XCTAssertEqual(Libre2.loginPayload(uid: uid, patchInfo: patch, count: 300), bytes(hex: "560100001893CEC23C0D03D7"))
        XCTAssertNil(Libre2.loginPayload(uid: [], patchInfo: patch, count: 1))
    }

    func testCalibrationMatchesAndroid() {
        XCTAssertEqual(FactoryCalibration(i2: 500, i3: 20, i4: 9000, i6: 6000).calibrate(raw: 1800, temperature: 6500, adjustment: 0), 181)
        XCTAssertEqual(FactoryCalibration(i2: 200, i3: -5, i4: 8000, i6: 5800).calibrate(raw: 1200, temperature: 6600, adjustment: 40), 181)
        XCTAssertEqual(FactoryCalibration(i2: 900, i3: 0, i4: 10000, i6: 6200).calibrate(raw: 3000, temperature: 6400, adjustment: -40), 166)
        XCTAssertNil(FactoryCalibration(i2: 0, i3: 0, i4: 1, i6: 6000).calibrate(raw: 1500, temperature: 6500, adjustment: 0))
        XCTAssertEqual(calibrationT1.count, calibrationT2.count)
    }

    func testMemoryChecksum() {
        XCTAssertTrue(Libre2.framCrcValid(fakeMemory))
        var broken = fakeMemory
        broken[100] ^= 0x10
        XCTAssertFalse(Libre2.framCrcValid(broken))
        XCTAssertFalse(Libre2.framCrcValid([]))
        XCTAssertEqual(Libre2.lifetimeMinutes(fakeMemory), 15 * 1440)
        XCTAssertEqual(FactoryCalibration(fram: fakeMemory), FactoryCalibration(i2: 500, i3: 20, i4: 9000, i6: 6000))
    }

    func testAWholeFakePacketFromChunksToReadings() throws {
        let packet = bytes(hex: Vectors.packet)
        var assembler = PacketAssembler()
        XCTAssertNil(assembler.add(Array(packet[0..<20])))
        XCTAssertNil(assembler.add([1, 2, 3])) // not a size the sensor sends
        XCTAssertNil(assembler.add(Array(packet[20..<38])))
        let joined = try XCTUnwrap(assembler.add(Array(packet[38..<46])))
        XCTAssertEqual(joined, packet)
        let plain = try Libre2.decryptBle(uid: bytes(hex: FakeSensor.uid), data: joined)
        let (age, points) = Libre2.parseBle(FactoryCalibration(fram: fakeMemory), plain)
        XCTAssertEqual(age, Vectors.age)
        XCTAssertEqual(points, Vectors.points.map { Libre2.Point(minute: $0.minute, mgDl: $0.mgDl) })
        for login in Vectors.logins {
            XCTAssertEqual(Libre2.loginPayload(uid: bytes(hex: FakeSensor.uid), patchInfo: bytes(hex: FakeSensor.patchInfo), count: login.count), bytes(hex: login.payload))
        }
    }

    func testANewConnectionDropsAHalfPacket() {
        let packet = bytes(hex: Vectors.packet)
        var assembler = PacketAssembler()
        _ = assembler.add(Array(packet[0..<20]))
        assembler.reset()
        XCTAssertNil(assembler.add(Array(packet[20..<38])))
        XCTAssertNil(assembler.add(Array(packet[38..<46])))
    }
}
