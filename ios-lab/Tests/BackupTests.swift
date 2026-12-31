import Foundation
import SQLite3
import SukoonCore
import XCTest

/// Interchange tests with made-up entries in the Android ZIP and SQLite layout.
/// The fixture supplies its own Room schema because Backup.kt does not define that schema.
final class BackupTests: XCTestCase {
    func testAndroidBackupKeepsFieldsAndMealLink() throws {
        let archive = try fixture()
        let backup = try Backup.read(backup: archive)
        XCTAssertTrue(backup.hasAndroidTemplate)
        XCTAssertEqual(backup.droppedRows, 2)
        XCTAssertEqual(backup.entries.count, 2)
        let meal = try XCTUnwrap(backup.entries.first)
        let dose = try XCTUnwrap(backup.entries.last)
        XCTAssertEqual(meal.id.uuidString, "53554B4F-4F4E-8000-8020-000000000001")
        XCTAssertEqual(meal.at.timeIntervalSince1970, 1_700_000_000.125, accuracy: 0.0001)
        XCTAssertEqual(meal.kind, .carb)
        XCTAssertEqual(meal.value, 37.5)
        XCTAssertEqual(meal.note, "عيش")
        XCTAssertEqual(meal.source, "fixture")
        XCTAssertEqual(meal.mealType, 2)
        XCTAssertEqual(meal.fiber, 8)
        XCTAssertEqual(meal.sugar, 3)
        XCTAssertEqual(meal.protein, 10)
        XCTAssertEqual(meal.fat, 4)
        XCTAssertEqual(meal.kcal, 230)
        XCTAssertTrue(meal.timeSet)
        XCTAssertTrue(meal.summary)
        XCTAssertFalse(meal.treatment)
        XCTAssertEqual(dose.kind, .insulin)
        XCTAssertEqual(dose.site, "ABDOMEN_LEFT")
        XCTAssertEqual(dose.mealId, meal.id)
        XCTAssertTrue(dose.treatment)
        XCTAssertEqual(backup.readings.map(\.mgDl), [123])
        XCTAssertEqual(backup.readings.first?.trend, -1)
        XCTAssertEqual(try Backup.read(backup: archive).entries, backup.entries)

        let exported = try Backup.writeAndroid(entries: backup.entries, readings: backup.readings, using: backup)
        let returned = try Backup.read(backup: exported)
        XCTAssertEqual(returned.entries, backup.entries)
        XCTAssertEqual(returned.readings.map(\.at), backup.readings.map(\.at))
        XCTAssertEqual(returned.readings.map(\.mgDl), [123])
        XCTAssertEqual(returned.readings.first?.trend, -1)
        XCTAssertEqual(returned.droppedRows, 0)
    }

    func testPlainLogbookAndDamagedArchive() throws {
        let entry = LogEntry(at: Date(timeIntervalSince1970: 1_700_000_000), kind: .note, note: "Lunch")
        let data = try Backup.writeLogbook([entry])
        let result = try Backup.read(backup: data)
        XCTAssertEqual(result.entries, [entry])
        XCTAssertFalse(result.hasAndroidTemplate)

        let archive = try fixture()
        XCTAssertThrowsError(try Backup.read(backup: Data(archive.dropLast())))
        XCTAssertThrowsError(try Backup.read(backup: Data("{}".utf8)))
    }

    private func fixture() throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sukoon.db")

        do {
            var connection: OpaquePointer?
            let result = sqlite3_open(file.path, &connection)
            defer { if let connection { sqlite3_close(connection) } }
            guard result == SQLITE_OK, let connection else { throw Backup.Problem.unsupportedDatabase }
            let sql = """
            PRAGMA user_version = 1;
            CREATE TABLE room_master_table (id INTEGER PRIMARY KEY, identity_hash TEXT);
            INSERT INTO room_master_table VALUES (42, '0123456789abcdef0123456789abcdef');
            CREATE TABLE events (
                id INTEGER PRIMARY KEY, at INTEGER NOT NULL, kind TEXT NOT NULL,
                value REAL, note TEXT, source TEXT, mealType INTEGER, fiber REAL, sugar REAL,
                protein REAL, fat REAL, kcal REAL, site TEXT, mealId INTEGER,
                timeSet INTEGER NOT NULL DEFAULT 0, summary INTEGER NOT NULL DEFAULT 0,
                treatment INTEGER NOT NULL DEFAULT 0, extra TEXT
            );
            INSERT INTO events VALUES
                (9007199254740993, 1700000000125, 'CARB', 37.5, 'عيش', 'fixture', 2, 8, 3,
                 10, 4, 230, NULL, NULL, 1, 1, 0, 'ignored');
            INSERT INTO events (id, at, kind, value, site, mealId, treatment)
                VALUES (9007199254740994, 1700000001000, 'INSULIN', 2.5, 'ABDOMEN_LEFT', 9007199254740993, 1);
            INSERT INTO events (id, at, kind, value) VALUES (7, 1700000005000, 'UNKNOWN', 4);
            CREATE TABLE readings (at INTEGER PRIMARY KEY, mgDl INTEGER NOT NULL, trend INTEGER);
            INSERT INTO readings VALUES (1700000000250, 123, -1), (1700000000251, -1, NULL);
            """
            guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
                throw Backup.Problem.unsupportedDatabase
            }
        }
        return try Backup.androidArchive(database: Data(contentsOf: file))
    }
}
