import Compression
import Foundation
import SQLite3

/// A logbook snapshot, with the readings and rejected row count from an Android archive.
/// Android exports use the SQLite schema from an imported archive. Backup.kt supplies
/// the ZIP layout but omits the Room schema and identity hash needed to create a database.
public struct Backup: Sendable {
    /// Failures callers can present without exposing file contents.
    public enum Problem: Error { case notBackup, unsupportedDatabase, badRow }

    public let entries: [LogEntry]
    public let readings: [Reading]
    public let droppedRows: Int
    private let database: Data?

    public var hasAndroidTemplate: Bool { database != nil }

    /// Reads the Android ZIP or delegates a plain iPhone logbook to Logbook.
    public static func read(backup data: Data) throws -> Backup {
        guard data.starts(with: [0x50, 0x4B]) else {
            let entries = try Logbook.read(backup: data)
            var seen = Set<UUID>()
            let unique = entries.filter { seen.insert($0.id).inserted }
            return Backup(entries: unique.sorted { $0.at < $1.at }, readings: [],
                          droppedRows: entries.count - unique.count, database: nil)
        }
        let database = try BackupZip.database(data)
        return try withDatabase(database, writable: false) { db, _ in
            let log = try db.table(["events", "logbook", "logbook_events", "log_entries", "logbook_entries"], fields: eventFields, required: 3)
            let glucose = try db.table(["readings", "glucose_readings"], fields: readingFields, required: 2)
            guard log != nil || glucose != nil else { throw Problem.unsupportedDatabase }

            var entries: [LogEntry] = []
            var readings: [Reading] = []
            var seen = Set<UUID>()
            var dropped = 0
            if let log {
                try db.select(log) { row in
                    do {
                        let entry = try event(row)
                        if seen.insert(entry.id).inserted { entries.append(entry) }
                        else { dropped += 1 }
                    } catch Problem.badRow { dropped += 1 }
                }
            }
            if let glucose {
                try db.select(glucose) { row in
                    do { readings.append(try reading(row)) }
                    catch Problem.badRow { dropped += 1 }
                }
            }
            return Backup(entries: entries.sorted { $0.at < $1.at }, readings: readings.sorted { $0.at < $1.at },
                          droppedRows: dropped, database: database)
        }
    }

    /// Makes a plain iPhone logbook when an Android database is unavailable.
    public static func writeLogbook(_ entries: [LogEntry]) throws -> Data {
        guard !entries.isEmpty, entries.allSatisfy(\.isValid) else { throw Logbook.Problem.notValid }
        return try JSONEncoder().encode(entries)
    }

    /// Makes an Android archive using the imported database's schema and Room identity.
    /// It includes the supplied readings and logbook. Settings and photos stay on Android.
    public static func writeAndroid(entries: [LogEntry], readings: [Reading], using template: Backup) throws -> Data {
        guard let database = template.database else { throw Problem.unsupportedDatabase }
        guard entries.allSatisfy(\.isValid), Set(entries.map(\.id)).count == entries.count else { throw Problem.badRow }
        let ids = androidIDs(entries)
        let updated = try withDatabase(database, writable: true) { db, file in
            let log = try db.table(["events", "logbook", "logbook_events", "log_entries", "logbook_entries"], fields: eventFields, required: 3)
            let glucose = try db.table(["readings", "glucose_readings"], fields: readingFields, required: 2)
            guard log != nil || entries.isEmpty, glucose != nil || readings.isEmpty else {
                throw Problem.unsupportedDatabase
            }
            try db.clearData()
            if let log {
                try db.insert(log, rows: entries) { try eventValues($0, ids: ids) }
            }
            if let glucose {
                try db.insert(glucose, rows: readings) { point in
                    [try milliseconds(point.at), .integer(Int64(point.mgDl)), point.trend.map { .integer(Int64($0)) }]
                }
            }
            try db.run("VACUUM")
            return try Data(contentsOf: file)
        }
        return try androidArchive(database: updated)
    }

    /// Wraps an existing Sukoon SQLite database in the Android ZIP container.
    public static func androidArchive(database: Data) throws -> Data {
        try BackupZip.pack(database)
    }

    private static let eventFields = [
        ["id"], ["at", "ts", "timestamp", "time", "timestampMillis"], ["kind", "type", "eventType"],
        ["value", "amount"], ["note", "notes"], ["source", "sourceApp"], ["mealType"],
        ["fiber", "fiberG"], ["sugar", "sugarG"], ["protein", "proteinG"], ["fat", "fatG"], ["kcal", "calories"],
        ["site", "injectionSite"], ["mealId", "linkedMealId"], ["timeSet"], ["summary", "isSummary"],
        ["treatment", "isTreatment"]
    ]
    private static let readingFields = [
        ["at", "ts", "timestamp", "time", "timestampMillis"], ["mgDl", "glucose", "glucoseMgDl", "sgv"], ["trend"]
    ]

    private static func event(_ row: BackupRow) throws -> LogEntry {
        guard let id = try row.integer(0), let millis = try row.integer(1),
              let name = try row.text(2), let kind = LogEntry.Kind(rawValue: name) else { throw Problem.badRow }
        var entry = LogEntry(id: uuid(id), at: date(millis), kind: kind)
        entry.value = try row.number(3)
        entry.note = try row.text(4)
        entry.source = try row.text(5)
        entry.mealType = try row.integer(6).map(Int.init)
        entry.fiber = try row.number(7)
        entry.sugar = try row.number(8)
        entry.protein = try row.number(9)
        entry.fat = try row.number(10)
        entry.kcal = try row.number(11)
        entry.site = try row.text(12)
        entry.mealId = try row.integer(13).map(uuid)
        entry.timeSet = try row.flag(14)
        entry.summary = try row.flag(15)
        entry.treatment = try row.flag(16)
        guard entry.isValid else { throw Problem.badRow }
        return entry
    }

    private static func reading(_ row: BackupRow) throws -> Reading {
        guard let millis = try row.integer(0), let value = try row.integer(1),
              value > 0, value <= Int64(Int32.max) else { throw Problem.badRow }
        let trend = try row.integer(2)
        if let trend, !(-2...2).contains(trend) { throw Problem.badRow }
        return Reading(at: date(millis), mgDl: Int(value), trend: trend.map(Int.init))
    }

    private static func eventValues(_ entry: LogEntry, ids: [UUID: Int64]) throws -> [BackupValue?] {
        var row: [BackupValue?] = [ids[entry.id].map(BackupValue.integer), try milliseconds(entry.at), .text(entry.kind.rawValue)]
        row.append(entry.value.map(BackupValue.real))
        row.append(entry.note.map(BackupValue.text))
        row.append(entry.source.map(BackupValue.text))
        row.append(entry.mealType.map { .integer(Int64($0)) })
        for value in [entry.fiber, entry.sugar, entry.protein, entry.fat, entry.kcal] {
            row.append(value.map(BackupValue.real))
        }
        row.append(entry.site.map(BackupValue.text))
        row.append(entry.mealId.flatMap { ids[$0] }.map(BackupValue.integer))
        for flag in [entry.timeSet, entry.summary, entry.treatment] { row.append(.flag(flag)) }
        return row
    }

    private static func date(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis / 1000)).addingTimeInterval(Double(millis % 1000) / 1000)
    }

    private static func milliseconds(_ date: Date) throws -> BackupValue {
        guard let value = Int64(exactly: (date.timeIntervalSince1970 * 1000).rounded()) else { throw Problem.badRow }
        return .integer(value)
    }

    /// Places all 64 bits of the Android ID in a UUID with a Sukoon prefix.
    private static func uuid(_ id: Int64) -> UUID {
        let value = UInt64(bitPattern: id)
        func byte(_ shift: Int) -> UInt8 { UInt8(truncatingIfNeeded: value >> shift) }
        return UUID(uuid: (0x53, 0x55, 0x4B, 0x4F, 0x4F, 0x4E, 0x80, byte(56),
                           0x80, byte(48), byte(40), byte(32), byte(24), byte(16), byte(8), byte(0)))
    }

    private static func androidID(_ id: UUID) -> Int64? {
        let b = id.uuid
        let bytes = [b.7, b.9, b.10, b.11, b.12, b.13, b.14, b.15]
        let value = bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let number = Int64(bitPattern: value)
        return uuid(number) == id ? number : nil
    }

    private static func androidIDs(_ entries: [LogEntry]) -> [UUID: Int64] {
        var keys = Set(entries.map(\.id))
        keys.formUnion(entries.compactMap(\.mealId))
        var ids: [UUID: Int64] = [:]
        for key in keys { ids[key] = androidID(key) }
        var used = Set(ids.values)
        var next: Int64 = 1
        for key in keys.sorted(by: { $0.uuidString < $1.uuidString }) where ids[key] == nil {
            while used.contains(next) { next += 1 }
            ids[key] = next
            used.insert(next)
        }
        return ids
    }

    private static func withDatabase<T>(_ data: Data, writable: Bool, _ work: (BackupDB, URL) throws -> T) throws -> T {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sukoon.db")
        try data.write(to: file)
        var connection: OpaquePointer?
        let flags = writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        let code = sqlite3_open_v2(file.path, &connection, flags, nil)
        defer { if let connection { sqlite3_close(connection) } }
        guard code == SQLITE_OK, let connection else { throw Problem.unsupportedDatabase }
        let db = BackupDB(connection: connection)
        try db.run("PRAGMA trusted_schema = OFF")
        if writable { try db.run("PRAGMA journal_mode = DELETE") }
        return try work(db, file)
    }
}

/// A column value written with a SQLite binding.
private enum BackupValue {
    case integer(Int64), real(Double), text(String), flag(Bool)

    var mayOmit: Bool {
        if case .flag(false) = self { return true }
        return false
    }

    func bind(_ column: Int32, to statement: OpaquePointer) throws {
        let result: Int32
        switch self {
        case .integer(let value): result = sqlite3_bind_int64(statement, column, value)
        case .flag(let value): result = sqlite3_bind_int(statement, column, value ? 1 : 0)
        case .real(let value):
            guard value.isFinite else { throw Backup.Problem.badRow }
            result = sqlite3_bind_double(statement, column, value)
        case .text(let value):
            guard let size = Int32(exactly: value.utf8.count) else { throw Backup.Problem.badRow }
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            result = value.withCString { sqlite3_bind_text(statement, column, $0, size, copy) }
        }
        guard result == SQLITE_OK else { throw Backup.Problem.unsupportedDatabase }
    }
}

/// A SQLite row projected into the order used by the backup codec.
private struct BackupRow {
    let statement: OpaquePointer

    func text(_ index: Int32) throws -> String? {
        let type = sqlite3_column_type(statement, index)
        if type == SQLITE_NULL { return nil }
        guard type == SQLITE_TEXT, let bytes = sqlite3_column_text(statement, index) else { throw Backup.Problem.badRow }
        let count = Int(sqlite3_column_bytes(statement, index))
        guard let text = String(bytes: UnsafeBufferPointer(start: bytes, count: count), encoding: .utf8) else {
            throw Backup.Problem.badRow
        }
        return text
    }

    func integer(_ index: Int32) throws -> Int64? {
        let type = sqlite3_column_type(statement, index)
        if type == SQLITE_NULL { return nil }
        guard type == SQLITE_INTEGER else { throw Backup.Problem.badRow }
        return sqlite3_column_int64(statement, index)
    }

    func number(_ index: Int32) throws -> Double? {
        let type = sqlite3_column_type(statement, index)
        if type == SQLITE_NULL { return nil }
        guard type == SQLITE_FLOAT || type == SQLITE_INTEGER else { throw Backup.Problem.badRow }
        let value = sqlite3_column_double(statement, index)
        guard value.isFinite else { throw Backup.Problem.badRow }
        return value
    }

    func flag(_ index: Int32) throws -> Bool {
        let value = try integer(index) ?? 0
        guard value == 0 || value == 1 else { throw Backup.Problem.badRow }
        return value == 1
    }
}

/// The actual SQLite names corresponding to a set of backup fields.
private struct BackupTable {
    let name: String
    let columns: [String?]
}

/// SQLite access confined to a disposable copy of the database.
private struct BackupDB {
    let connection: OpaquePointer

    func table(_ names: [String], fields: [[String]], required: Int) throws -> BackupTable? {
        let all = try tables().map(\.name)
        for name in all where names.contains(where: { Self.normal($0) == Self.normal(name) }) {
            var columns: [String] = []
            try each("PRAGMA table_info(\(Self.quote(name)))") { row in
                if let column = try row.text(1) { columns.append(column) }
            }
            let mapped = fields.map { names in
                names.lazy.compactMap { alias in columns.first { Self.normal($0) == Self.normal(alias) } }.first
            }
            guard mapped.prefix(required).allSatisfy({ $0 != nil }) else { throw Backup.Problem.unsupportedDatabase }
            return BackupTable(name: name, columns: mapped)
        }
        return nil
    }

    func select(_ table: BackupTable, visit: (BackupRow) throws -> Void) throws {
        let fields = table.columns.map { $0.map(Self.quote) ?? "NULL" }.joined(separator: ",")
        try each("SELECT \(fields) FROM \(Self.quote(table.name))", visit)
    }

    func insert<T>(_ table: BackupTable, rows: [T], values: (T) throws -> [BackupValue?]) throws {
        let columns = table.columns.compactMap { $0 }.map(Self.quote).joined(separator: ",")
        let marks = Array(repeating: "?", count: table.columns.compactMap { $0 }.count).joined(separator: ",")
        let sql = "INSERT INTO \(Self.quote(table.name)) (\(columns)) VALUES (\(marks))"
        try statement(sql) { statement in
            for item in rows {
                let row = try values(item)
                var position: Int32 = 1
                for (column, value) in zip(table.columns, row) {
                    guard column != nil else {
                        if let value, !value.mayOmit { throw Backup.Problem.unsupportedDatabase }
                        continue
                    }
                    if let value { try value.bind(position, to: statement) }
                    else if sqlite3_bind_null(statement, position) != SQLITE_OK { throw Backup.Problem.unsupportedDatabase }
                    position += 1
                }
                guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_reset(statement) == SQLITE_OK else {
                    throw Backup.Problem.unsupportedDatabase
                }
            }
        }
    }

    func clearData() throws {
        let tables = try tables()
        var hasTriggers = false
        try each("SELECT 1 FROM sqlite_master WHERE type = 'trigger' LIMIT 1") { _ in hasTriggers = true }
        guard !hasTriggers, tables.allSatisfy({ !$0.definition.uppercased().contains("CREATE VIRTUAL TABLE") }) else {
            throw Backup.Problem.unsupportedDatabase
        }
        try run("PRAGMA foreign_keys = OFF")
        try run("PRAGMA secure_delete = ON")
        for table in tables where table.name != "room_master_table" && table.name != "android_metadata" {
            try run("DELETE FROM \(Self.quote(table.name))")
        }
    }

    func run(_ sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw Backup.Problem.unsupportedDatabase }
    }

    private func tables() throws -> [(name: String, definition: String)] {
        var tables: [(String, String)] = []
        try each("SELECT name, sql FROM sqlite_master WHERE type = 'table' ORDER BY name") { row in
            if let name = try row.text(0), !name.hasPrefix("sqlite_"), let sql = try row.text(1) {
                tables.append((name, sql))
            }
        }
        return tables
    }

    private func each(_ sql: String, _ visit: (BackupRow) throws -> Void) throws {
        try statement(sql) { statement in
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                try visit(BackupRow(statement: statement))
                status = sqlite3_step(statement)
            }
            guard status == SQLITE_DONE else { throw Backup.Problem.unsupportedDatabase }
        }
    }

    private func statement(_ sql: String, _ work: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(connection, sql, -1, &statement, nil)
        defer { if let statement { sqlite3_finalize(statement) } }
        guard result == SQLITE_OK, let statement else { throw Backup.Problem.unsupportedDatabase }
        try work(statement)
    }

    private static func quote(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func normal(_ name: String) -> String {
        name.lowercased().filter { $0 != "_" }
    }
}

/// Reads the two backup members and writes a standard ZIP with stored members.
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

    static func pack(_ database: Data) throws -> Data {
        guard !database.isEmpty, database.count <= limit - 1024 else { throw Backup.Problem.unsupportedDatabase }
        var file = Data()
        var directory = Data()
        for (name, contents) in [(marker, version), (path, database)] {
            let filename = Data(name.utf8)
            let offset = UInt32(file.count)
            let count = UInt32(contents.count)
            let checksum = crc(contents)
            put(UInt32(0x04034B50), in: &file)
            put(UInt16(20), in: &file)
            fields(checksum, count, UInt16(filename.count), in: &file)
            file.append(filename)
            file.append(contents)

            put(UInt32(0x02014B50), in: &directory)
            put(UInt16(20), in: &directory)
            put(UInt16(20), in: &directory)
            fields(checksum, count, UInt16(filename.count), in: &directory)
            for _ in 0..<5 { put(UInt16(0), in: &directory) }
            put(offset, in: &directory)
            directory.append(filename)
        }
        let start = UInt32(file.count)
        file.append(directory)
        put(UInt32(0x06054B50), in: &file)
        for value: UInt16 in [0, 0, 2, 2] { put(value, in: &file) }
        put(UInt32(directory.count), in: &file)
        put(start, in: &file)
        put(UInt16(0), in: &file)
        return file
    }

    private static func fields(_ checksum: UInt32, _ size: UInt32, _ name: UInt16, in data: inout Data) {
        for value: UInt16 in [0, 0, 0, 33] { put(value, in: &data) }
        put(checksum, in: &data)
        put(size, in: &data)
        put(size, in: &data)
        put(name, in: &data)
        put(UInt16(0), in: &data)
    }

    private static func put<T: FixedWidthInteger>(_ value: T, in data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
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
