import Foundation

/// Libre 2 (EU) decoding and Bluetooth login: the same rules as the Android app's Libre2.kt.
///
/// From GlucoseDirect (MIT, (c) 2023 Reimar Metzen), whose Libre 2 code descends from DiaBLE (MIT,
/// Guido Soranzio) and LibreTools (MIT, Ivan Valkou); see THIRD_PARTY_NOTICES.md.
///
/// `uid` is the 8-byte sensor UID as Android's NFC gives it, ending 07 E0. Every packet must pass its
/// own checksum: wrong keys throw, they never become a plausible number.
public enum Libre2 {
    /// The fixed code Sukoon's Android app pairs with.
    public static let unlockCode: UInt32 = 42

    private static let keys = [0xA0C5, 0x6860, 0x0000, 0x14C6]
    private static let subActivate = 0x1B
    private static let subEnableStreaming = 0x1E
    private static let secret = 0x1B6A

    private static func word(_ high: UInt8, _ low: UInt8) -> Int { Int(high) << 8 | Int(low) }
    private static func swapped(_ v: Int) -> Int { (v & 0xFF) << 8 | (v >> 8) & 0xFF }
    private static func littleEndian(_ words: [Int]) -> [UInt8] {
        words.flatMap { [UInt8($0 & 0xFF), UInt8(($0 >> 8) & 0xFF)] }
    }

    // MARK: cipher

    private static func processCrypto(_ input: [Int]) -> [Int] {
        func op(_ value: Int) -> Int {
            var res = value >> 2
            if value & 1 != 0 { res ^= keys[1] }
            if value & 2 != 0 { res ^= keys[0] }
            return res & 0xFFFF
        }
        let r0 = op(input[0]) ^ input[3]
        let r1 = op(r0) ^ input[2]
        let r2 = op(r1) ^ input[1]
        let r3 = op(r2) ^ input[0]
        let r4 = op(r3)
        let r5 = op(r4 ^ r0)
        let r6 = op(r5 ^ r1)
        let r7 = op(r6 ^ r2)
        return [r3 ^ r7, r2 ^ r6, r1 ^ r5, r0 ^ r4].map { $0 & 0xFFFF }
    }

    private static func prepare(_ uid: [UInt8], _ x: Int, _ y: Int) -> [Int] {
        [
            (word(uid[5], uid[4]) + x + y) & 0xFFFF,
            (word(uid[3], uid[2]) + keys[2]) & 0xFFFF,
            (word(uid[1], uid[0]) + x * 2) & 0xFFFF,
            0x241A ^ keys[3],
        ]
    }

    private static func prepare(_ uid: [UInt8], _ i1: Int, _ i2: Int, _ i3: Int, _ i4: Int) -> [Int] {
        [
            (word(uid[5], uid[4]) + i1) & 0xFFFF,
            (word(uid[3], uid[2]) + i2) & 0xFFFF,
            (word(uid[1], uid[0]) + i3 + keys[2]) & 0xFFFF,
            (i4 + keys[3]) & 0xFFFF,
        ]
    }

    private static func usefulFunction(_ uid: [UInt8], _ x: Int, _ y: Int) -> [UInt8] {
        let key = processCrypto(prepare(uid, x, y))
        return littleEndian([key[0] ^ 0x4163, key[1] ^ 0x4344])
    }

    // MARK: checksum

    /// CRC-16/MCRF4XX, bit-reversed, then byte-swapped: equals `stored[0] << 8 | stored[1]`.
    public static func crc16(_ data: some Sequence<UInt8>) -> Int {
        var crc = 0xFFFF
        for byte in data {
            crc ^= Int(byte)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0x8408 : crc >> 1 }
        }
        var reversed = 0
        for bit in 0..<16 where crc & (1 << bit) != 0 { reversed |= 1 << (15 - bit) }
        return swapped(reversed)
    }

    private static func crcMatches(_ data: [UInt8], _ range: Range<Int>, storedAt: Int) -> Bool {
        crc16(data[range]) == word(data[storedAt], data[storedAt + 1])
    }

    /// The sensor memory's three sections each carry a checksum over the rest of the section.
    public static func framCrcValid(_ fram: [UInt8]) -> Bool {
        fram.count >= 344 && crcMatches(fram, 2..<24, storedAt: 0)
            && crcMatches(fram, 26..<320, storedAt: 24) && crcMatches(fram, 322..<344, storedAt: 320)
    }

    // MARK: Bluetooth

    public enum DecodeError: Error { case wrongSize, checksum }

    /// One 46-byte packet (the 20 + 18 + 8 byte notifications joined) into its 44 plain bytes.
    public static func decryptBle(uid: [UInt8], data: [UInt8]) throws -> [UInt8] {
        guard uid.count == 8, data.count == 46 else { throw DecodeError.wrongSize }
        let d = usefulFunction(uid, subActivate, secret)
        let x = (word(d[1], d[0]) ^ word(d[3], d[2])) | 0x63
        let y = word(data[1], data[0]) ^ 0x63

        var key: [UInt8] = []
        var block = processCrypto(prepare(uid, x, y))
        for _ in 0..<8 {
            key += littleEndian(block)
            block = processCrypto(block)
        }
        let plain = (0..<44).map { data[$0 + 2] ^ key[$0] }
        guard crcMatches(plain, 0..<42, storedAt: 42) else { throw DecodeError.checksum }
        return plain
    }

    /// The 12-byte login written on every connection. `count` must go up every time. nil if the values are the wrong size.
    public static func loginPayload(uid: [UInt8], patchInfo: [UInt8], count: UInt32, code: UInt32 = unlockCode) -> [UInt8]? {
        guard uid.count == 8, patchInfo.count >= 6 else { return nil }
        let time = code &+ count
        let b = (0..<4).map { UInt8((time >> (8 * UInt32($0))) & 0xFF) }

        let ad = usefulFunction(uid, subActivate, secret)
        let ed = usefulFunction(uid, subEnableStreaming, Int(code & 0xFFFF) ^ word(patchInfo[5], patchInfo[4]))

        let t2 = littleEndian(processCrypto(prepare(
            uid,
            word(ed[1], ed[0]) ^ word(b[3], b[2]),
            word(ad[1], ad[0]),
            word(ed[3], ed[2]) ^ word(b[1], b[0]),
            word(ad[3], ad[2])
        )))

        func crc(_ bytes: [UInt8]) -> Int { swapped(crc16(bytes)) }
        let salt: [UInt8] = [0xC1, 0xC4, 0xC3, 0xC0, 0xD4, 0xE1, 0xE7, 0xBA]
        let t4 = littleEndian(processCrypto(prepare(
            uid,
            crc(salt + t2[0..<2]),
            crc(Array(t2[2..<8])),
            crc(ad + ed[0..<2]),
            crc(ed[2..<4] + b)
        )))
        return b + t4
    }

    // MARK: readings

    static func readBits(_ buffer: [UInt8], _ byteOffset: Int, _ bitOffset: Int, _ count: Int) -> Int {
        var res = 0
        for i in 0..<count {
            let total = byteOffset * 8 + bitOffset + i
            if buffer.indices.contains(total / 8), (buffer[total / 8] >> UInt8(total % 8)) & 1 == 1 { res |= 1 << i }
        }
        return res
    }

    /// Minutes since the sensor started, and mg/dL.
    public struct Point: Equatable, Sendable {
        public let minute: Int
        public let mgDl: Int
        public init(minute: Int, mgDl: Int) { self.minute = minute; self.mgDl = mgDl }
    }

    private static let trendOffsets = [0, 2, 4, 6, 7, 12, 15]

    /// A decrypted packet into the sensor's age in minutes and up to 10 readings, oldest first.
    public static func parseBle(_ calibration: FactoryCalibration, _ data: [UInt8]) -> (age: Int, points: [Point]) {
        let age = word(data[41], data[40])
        let points: [Point] = (0..<10).compactMap { i in
            let raw = readBits(data, i * 4, 0, 14)
            guard raw != 0 else { return nil } // an error code, not a reading
            let temperature = readBits(data, i * 4, 14, 12) << 2
            var adjustment = readBits(data, i * 4, 26, 5) << 2
            if readBits(data, i * 4, 31, 1) != 0 { adjustment = -adjustment }
            let minute = i < 7 ? age - trendOffsets[i] : ((age - 2) / 15) * 15 - 15 * (i - 7)
            guard minute >= 0, let mgDl = calibration.calibrate(raw: Double(raw), temperature: Double(temperature), adjustment: Double(adjustment)) else { return nil }
            return Point(minute: minute, mgDl: mgDl)
        }
        return (age, points.sorted { $0.minute < $1.minute })
    }

    /// How long the sensor lasts, in minutes, from its decrypted memory (less GlucoseDirect's 60-minute margin).
    public static func lifetimeMinutes(_ fram: [UInt8]) -> Int { word(fram[327], fram[326]) - 60 }
}

/// The sensor's own factory calibration, read from its decrypted memory.
public struct FactoryCalibration: Equatable, Sendable {
    public let i2: Int
    public let i3, i4, i6: Double

    public init(i2: Int, i3: Double, i4: Double, i6: Double) {
        self.i2 = i2
        self.i3 = i3
        self.i4 = i4
        self.i6 = i6
    }

    public init(fram: [UInt8]) {
        let sign: Double = Libre2.readBits(fram, 0x150, 0x21, 1) != 0 ? -1 : 1
        self.init(
            i2: Libre2.readBits(fram, 2, 3, 10),
            i3: sign * Double(Libre2.readBits(fram, 0x150, 0, 8)),
            i4: Double(Libre2.readBits(fram, 0x150, 8, 14)),
            i6: Double(Libre2.readBits(fram, 0x150, 0x34, 12) << 2)
        )
    }

    public var valid: Bool { (1...calibrationT1.count).contains(i2) && i4 != i3 && i6 > 0 }

    public func calibrate(raw: Double, temperature: Double, adjustment: Double) -> Int? {
        guard valid else { return nil }
        let r = temperature * 72_500 / (adjustment + i6) - 1000
        guard r > 0 else { return nil }
        let l = log(r)
        let d = l * l * l * 0.00000005283566 + l * l * 0.0000007061775 + l * 0.0001964561 + 0.0009180023
        let celsius = 1 / d - 273.15
        let g = 65 * (raw - i3) / (i4 - i3) * pow(1.045, 32.5 - celsius)
        let mgDl = (g - calibrationT1[i2 - 1]) / calibrationT2[i2 - 1]
        guard mgDl.isFinite, abs(mgDl) < 1_000_000 else { return nil }
        return Int((mgDl + 0.5).rounded(.down)) // Kotlin's Math.round
    }
}

/// Joins the three notifications (20, 18 and 8 bytes) that make one packet.
public struct PacketAssembler {
    private static let sizes = [20, 18, 8]
    private var chunks: [Int: [UInt8]] = [:]
    public init() {}

    public mutating func add(_ chunk: [UInt8]) -> [UInt8]? {
        guard Self.sizes.contains(chunk.count) else { return nil }
        chunks[chunk.count] = chunk
        guard chunks.count == Self.sizes.count else { return nil }
        defer { chunks = [:] }
        return Self.sizes.flatMap { chunks[$0]! }
    }

    /// A new connection never continues an old packet.
    public mutating func reset() { chunks = [:] }
}
