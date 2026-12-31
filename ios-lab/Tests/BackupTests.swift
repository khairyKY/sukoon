import Foundation
import SukoonCore
import XCTest

final class BackupTests: XCTestCase {
    func testAndroidBackupBringsTheLogbook() throws {
        let backup = try Backup.read(backup: android)
        XCTAssertEqual(backup.droppedRows, 1) // a type this app doesn't know
        XCTAssertEqual(backup.entries.count, 2)
        let meal = backup.entries[0], dose = backup.entries[1]
        XCTAssertEqual(meal.at.timeIntervalSince1970, 1_700_000_000.125, accuracy: 0.001)
        XCTAssertEqual(meal.kind, .carb)
        XCTAssertEqual(meal.note, "عيش")
        XCTAssertEqual(meal.source, "fixture")
        XCTAssertEqual(meal.mealType, 2)
        XCTAssertEqual([meal.value, meal.fiber, meal.sugar, meal.protein, meal.fat, meal.kcal], [37.5, 8, 3, 10, 4, 230])
        XCTAssertTrue(meal.timeSet && meal.summary && !meal.treatment)
        XCTAssertEqual(dose.kind, .insulin)
        XCTAssertEqual(dose.value, 2.5)
        XCTAssertEqual(dose.site, "ABDOMEN_LEFT")
        XCTAssertEqual(dose.mealId, meal.id)
    }

    func testNothingIsAddedTwice() throws {
        let backup = try Backup.read(backup: android), dose = backup.entries[1]
        XCTAssertEqual(backup.new(to: []).add, backup.entries)
        XCTAssertTrue(backup.new(to: backup.entries).add.isEmpty) // the same backup again
        let typedHere = LogEntry(at: dose.at.addingTimeInterval(60), kind: .insulin, value: 2.5)
        XCTAssertEqual(backup.new(to: [typedHere]).add.map(\.kind), [.carb]) // the same dose, logged on both phones
        XCTAssertEqual(backup.new(to: [typedHere]).twins, 1)
        XCTAssertEqual(backup.new(to: [LogEntry(at: dose.at.addingTimeInterval(600), kind: .insulin, value: 2.5)]).add.count, 2)
    }

    func testOurOwnFileAndDamagedOnes() throws {
        let entry = LogEntry(at: Date(timeIntervalSince1970: 1_700_000_000), kind: .note, note: "Lunch")
        XCTAssertEqual(try Backup.read(backup: try Backup.write([entry])).entries, [entry])
        XCTAssertThrowsError(try Backup.read(backup: Data(android.dropLast())))
        XCTAssertThrowsError(try Backup.read(backup: Data("{}".utf8)))
    }

    /// Made-up entries, laid out as the Android app leaves them: its own tables, write-ahead mode, deflated.
    private let android = Data(base64Encoded: """
        UEsDBBQACAAIAAAAIQAAAAAAAAAAAAAAAAARAAAAc3Vrb29uLWJhY2t1cC50eHQLLs3Oz89TSEpMzi4tUDDkAgBQSwcIVWLfNxIAAAAQAAAAUEsDBBQACAAIAAAAIQAAAAAAAAAAAAAAAAATAAAAZG
        F0YWJhc2VzL3N1a29vbi5kYu2YvW/TQBTA7yNpkgILEoqiKvQWpERNEVIXxjqNW1l1nJI4Kp2qa3xJrfojtc+FqmJAFRKiE38F/wALC2JiZS0DEgsfOxsT5zimTorKVIbin3L2vbv33t3l3dPl0nmg
        mpyRvuvZlJMlkAEIgWVCAABIlCw4A4uSScgQ/B0E7h6c3BgZfgL4FXqLLFH5Vxxfz+SKpRJ85nO6YzF2wBzuR8/sSluWdJnoUl2VSdRGKqZBFE2X1+Q22WgrTam9RdblLSJ19ZaiCYumrOlEa4nSVd
        Ua4abNhGt72DQty/R/2yY0DoeM6PLDpNUBtQJGxPCi7rg86q8R3w28XizYjFp6aDt2WSN9c4d5Yys/GNC4PvSEC9MZS30RxKi216NWrG7ypF/FOPMarqDD+LmZk4a8KnVVndwLR7Nt6h1eqMM9Rrkt
        vsQLtKobeKa4sAC3RsHw9y0xrW2f7QfM6U2LmYnwTHVWHGqzmpCqT/soVyyX4fH8yKeYhGE6Az9+4wkvceslhHlgBT3XZ81Bw/rTJvCYY0zvgkS4E62PqGcHw3M+qptwpri4CHujZVLH8FzT2LYZpw
        bldFpGE8ue7iUVyxV7Ixq6GubmRFanpKT8N4T5D/FnID4pKSlXjNswB7Jwbj4PTz582f15tCqpqqKtdZRmVxW/ERph/iP8DeAf4pGSknIVmUW4BKNbLr4GcbkQX4bC/MfYBfg9fileKSkplwfBN0F2
        LvHPWT4/OpmPnne1da21qWWWUKiRi/vvFMYae98VrdMVZ/fy+LYu1Rutpqxtq/Kqfh8Ko1u50hwMQQAUCtGB/2RFateX6+9GFqdvPr44fd03H/PAYyiPZzPg6y9QSwcIVHvEXn0CAAAAFAAAUEsDBB
        QACAAIAAAAIQAAAAAAAAAAAAAAAAASAAAAc2hhcmVkX3ByZWZzL3gueG1ss8lNLNC3AwBQSwcIeQjOpwgAAAAGAAAAUEsBAhQAFAAIAAgAAAAhAFVi3zcSAAAAEAAAABEAAAAAAAAAAAAAAIABAAAA
        AHN1a29vbi1iYWNrdXAudHh0UEsBAhQAFAAIAAgAAAAhAFR7xF59AgAAABQAABMAAAAAAAAAAAAAAIABUQAAAGRhdGFiYXNlcy9zdWtvb24uZGJQSwECFAAUAAgACAAAACEAeQjOpwgAAAAGAAAAEg
        AAAAAAAAAAAAAAgAEPAwAAc2hhcmVkX3ByZWZzL3gueG1sUEsFBgAAAAADAAMAwAAAAFcDAAAAAA==
        """, options: .ignoreUnknownCharacters)!
}
