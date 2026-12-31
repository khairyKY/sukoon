import Compression
import Foundation
import SQLite3

/// A logbook to bring in: this app's own file, or the backup the Android app makes (a zip with its database inside).
/// Only the logbook is taken. An Android backup also holds readings (those come from your account), settings and the
/// sensor's pairing, which don't fit this phone. Sukoon never writes one: without the sensor's part, restoring it on Android would lose the sensor.
public struct Backup: Sendable {
    public enum Problem: Error { case notBackup, unsupportedDatabase, badRow }

    public let entries: [LogEntry]
    /// Rows that made no sense and were left out.
    public let droppedRows: Int

    public static func read(backup data: Data) throws -> Backup {
        guard data.starts(with: [0x50, 0x4B]) else {
            let entries = try Logbook.read(backup: data)
            var seen = Set<UUID>()
            let unique = entries.filter { seen.insert($0.id).inserted }
            return Backup(entries: unique.sorted { $0.at < $1.at }, droppedRows: entries.count - unique.count)
        }
        return try logbook(database: try BackupZip.database(data))
    }

    public static func write(_ entries: [LogEntry]) throws -> Data {
        guard !entries.isEmpty, entries.allSatisfy(\.isValid) else { throw Logbook.Problem.notValid }
        return try JSONEncoder().encode(entries)
    }

    /// What isn't in the logbook yet, and how many look like the same thing logged on both phones:
    /// the same kind and amount within two minutes. A dose must never count twice.
    public func new(to logbook: [LogEntry]) -> (add: [LogEntry], twins: Int) {
        let known = Set(logbook.map(\.id))
        let unknown = entries.filter { !known.contains($0.id) }
        let add = unknown.filter { entry in
            !logbook.contains { $0.kind == entry.kind && $0.value == entry.value && (entry.value != nil || $0.note == entry.note) && abs($0.at.timeIntervalSince(entry.at)) <= 120 }
        }
        return (add, unknown.count - add.count)
    }

    // MARK: Android's database

    private static let columns = ["id", "timestampMillis", "type", "value", "note", "source", "mealType", "fiber", "sugar", "protein", "fat", "kcal", "site", "mealId", "timeSet", "summary", "treatment"]

    private static func logbook(database: Data) throws -> Backup {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sukoon.db")
        try database.write(to: file)
        var opened: OpaquePointer?
        // Read and write, on this throwaway copy: Android leaves the file in write-ahead mode, which SQLite may refuse to open read-only.
        let code = sqlite3_open_v2(file.path, &opened, SQLITE_OPEN_READWRITE, nil)
        defer { sqlite3_close(opened) }
        guard code == SQLITE_OK, let db = opened else { throw Problem.unsupportedDatabase }

        var there = Set<String>()
        try rows(db, "PRAGMA table_info(events)") { if let name = text($0, 1) { there.insert(name) } }
        guard Set(columns.prefix(4)).isSubset(of: there) else { throw Problem.unsupportedDatabase }
        var entries: [LogEntry] = [], dropped = 0
        // An older Android version has fewer columns.
        try rows(db, "SELECT \(columns.map { there.contains($0) ? $0 : "NULL" }.joined(separator: ",")) FROM events ORDER BY timestampMillis, id") {
            if let entry = entry($0) { entries.append(entry) } else { dropped += 1 }
        }
        return Backup(entries: entries, droppedRows: dropped)
    }

    private static func rows(_ db: OpaquePointer, _ sql: String, _ each: (OpaquePointer) -> Void) throws {
        var made: OpaquePointer?
        defer { sqlite3_finalize(made) }
        guard sqlite3_prepare_v2(db, sql, -1, &made, nil) == SQLITE_OK, let row = made else { throw Problem.unsupportedDatabase }
        while true {
            switch sqlite3_step(row) {
            case SQLITE_ROW: each(row)
            case SQLITE_DONE: return
            default: throw Problem.unsupportedDatabase
            }
        }
    }

    private static func text(_ row: OpaquePointer, _ i: Int32) -> String? { sqlite3_column_text(row, i).map { String(cString: $0) } }
    private static func whole(_ row: OpaquePointer, _ i: Int32) -> Int64? { sqlite3_column_type(row, i) == SQLITE_INTEGER ? sqlite3_column_int64(row, i) : nil }
    private static func number(_ row: OpaquePointer, _ i: Int32) -> Double? {
        [SQLITE_FLOAT, SQLITE_INTEGER].contains(sqlite3_column_type(row, i)) ? sqlite3_column_double(row, i) : nil
    }

    private static func entry(_ row: OpaquePointer) -> LogEntry? {
        guard let id = whole(row, 0), let millis = whole(row, 1), let kind = text(row, 2).flatMap(LogEntry.Kind.init) else { return nil }
        var entry = LogEntry(id: uuid(id), at: Date(timeIntervalSince1970: Double(millis) / 1000), kind: kind)
        entry.value = number(row, 3)
        entry.note = text(row, 4)
        entry.source = text(row, 5)
        entry.mealType = whole(row, 6).flatMap(Int.init(exactly:))
        entry.fiber = number(row, 7)
        entry.sugar = number(row, 8)
        entry.protein = number(row, 9)
        entry.fat = number(row, 10)
        entry.kcal = number(row, 11)
        entry.site = text(row, 12)
        entry.mealId = whole(row, 13).map(uuid)
        entry.timeSet = whole(row, 14) == 1
        entry.summary = whole(row, 15) == 1
        entry.treatment = whole(row, 16) == 1
        return entry.isValid ? entry : nil
    }

    /// Android's number inside an id of ours, so the same backup twice brings nothing twice.
    private static func uuid(_ id: Int64) -> UUID {
        let value = UInt64(bitPattern: id)
        func byte(_ shift: Int) -> UInt8 { UInt8(truncatingIfNeeded: value >> shift) }
        return UUID(uuid: (0x53, 0x55, 0x4B, 0x4F, 0x4F, 0x4E, 0x80, byte(56),
                           0x80, byte(48), byte(40), byte(32), byte(24), byte(16), byte(8), byte(0)))
    }
}

/// Finds the database in the zip. Anything odd means it isn't a backup.
private enum BackupZip {
    private static let marker = "sukoon-backup.txt"
    private static let path = "databases/sukoon.db"
    private static let version = Data("Sukoon backup 1\n".utf8)
    private static let limit = 128 * 1024 * 1024

    static func database(_ data: Data) throws -> Data {
        guard (22...limit).contains(data.count) else { throw Backup.Problem.notBackup }
        let bytes = Array(data)
        func short(_ offset: Int) -> Int { Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8) }
        func word(_ offset: Int) -> Int { short(offset) | (short(offset + 2) << 16) }
        let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1).first {
            word($0) == 0x06054B50 && $0 + 22 + short($0 + 20) == bytes.count
        }
        guard let end, short(end + 4) == 0, short(end + 6) == 0,
              short(end + 8) == short(end + 10) else { throw Backup.Problem.notBackup }
        var cursor = word(end + 16)
        let start = cursor
        guard start + word(end + 12) == end else { throw Backup.Problem.notBackup }
        var members: [String: Data] = [:]
        for _ in 0..<short(end + 10) {
            guard cursor + 46 <= end, word(cursor) == 0x02014B50 else { throw Backup.Problem.notBackup }
            let nameEnd = cursor + 46 + short(cursor + 28)
            let next = nameEnd + short(cursor + 30) + short(cursor + 32)
            guard next <= end else { throw Backup.Problem.notBackup }
            let name = String(decoding: bytes[(cursor + 46)..<nameEnd], as: UTF8.self)
            if name == marker || name == path {
                let method = short(cursor + 10)
                let packed = word(cursor + 20)
                let size = word(cursor + 24)
                let local = word(cursor + 42)
                guard members[name] == nil, local + 30 <= start, word(local) == 0x04034B50,
                      short(cursor + 8) & 1 == 0, short(local + 6) & 1 == 0,
                      short(local + 8) == method else { throw Backup.Problem.notBackup }
                let localNameEnd = local + 30 + short(local + 26)
                let content = localNameEnd + short(local + 28)
                guard content + packed <= start, size > 0, size <= limit,
                      bytes[(local + 30)..<localNameEnd].elementsEqual(name.utf8) else {
                    throw Backup.Problem.notBackup
                }
                let member = try unpack(bytes[content..<(content + packed)], method: method, size: size)
                guard crc(member) == UInt32(word(cursor + 16)) else { throw Backup.Problem.notBackup }
                members[name] = member
            }
            cursor = next
        }
        guard cursor == end, members[marker] == version, let database = members[path] else {
            throw Backup.Problem.notBackup
        }
        return database
    }

    private static func unpack(_ input: ArraySlice<UInt8>, method: Int, size: Int) throws -> Data {
        if method == 0, input.count == size { return Data(input) }
        guard method == 8, !input.isEmpty else { throw Backup.Problem.notBackup }
        var output = [UInt8](repeating: 0, count: size + 1)
        let count = output.withUnsafeMutableBufferPointer { target in
            input.withUnsafeBufferPointer { source in
                compression_decode_buffer(target.baseAddress!, target.count, source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard count == size else { throw Backup.Problem.notBackup }
        return Data(output.prefix(count))
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var word = UInt32(index)
        for _ in 0..<8 { word = (word >> 1) ^ (word & 1 == 0 ? 0 : 0xEDB88320) }
        return word
    }

    private static func crc(_ bytes: Data) -> UInt32 {
        ~bytes.reduce(UInt32.max) { crc, byte in crcTable[Int((crc ^ UInt32(byte)) & 255)] ^ (crc >> 8) }
    }
}
