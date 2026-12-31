import CryptoKit
import Foundation

/// What Apple Health's loose numbers become in the logbook.
public enum HealthImport {
    /// One nutrient of one food or meal, as an app wrote it.
    public struct Nutrient {
        let source: String, from: Date, to: Date, path: WritableKeyPath<LogEntry, Double?>, amount: Double, name: String?
        public init(source: String, from: Date, to: Date, path: WritableKeyPath<LogEntry, Double?>, amount: Double, name: String?) {
            self.source = source; self.from = from; self.to = to; self.path = path; self.amount = amount; self.name = name
        }
    }

    /// Everything one app wrote at one moment is one meal. The ID comes from the app and the moment, so a changed meal updates its own entry.
    // ponytail: a meal with no carbs is left out, as the logbook can't hold a zero; allow zero there if its calories are missed
    public static func meals(_ rows: [Nutrient]) -> [LogEntry] {
        // Six hours or longer is a day's total or a summary, not a meal.
        let groups = Dictionary(grouping: rows.filter { $0.amount > 0 && $0.to.timeIntervalSince($0.from) < 6 * 3600 }) { "\($0.source)|\(Int($0.from.timeIntervalSince1970))" }
        let all = groups.compactMap { key, rows -> LogEntry? in
            var meal = LogEntry(id: id(key), at: rows[0].from, kind: .carb)
            for row in rows { meal[keyPath: row.path] = (meal[keyPath: row.path] ?? 0) + row.amount }
            for path in [\LogEntry.value, \.fiber, \.sugar, \.protein, \.fat, \.kcal] { meal[keyPath: path] = meal[keyPath: path].map { ($0 * 10).rounded() / 10 } }
            var names: [String] = []
            for name in rows.compactMap(\.name) where !names.contains(name) { names.append(name) }
            meal.note = names.isEmpty ? nil : names.joined(separator: ", ")
            meal.source = rows[0].source
            return meal.isValid ? meal : nil
        }
        // The same meal passed on by another app: MyFitnessPal's own is kept.
        let own = all.filter { fromMfp($0) }
        return all.filter { meal in
            fromMfp(meal) || !own.contains { abs($0.at.timeIntervalSince(meal.at)) <= 600 && abs(($0.value ?? 0) - (meal.value ?? 0)) <= 1 }
        }.sorted { $0.at < $1.at }
    }

    private static func fromMfp(_ entry: LogEntry) -> Bool { entry.source?.hasPrefix("com.myfitnesspal") == true }

    /// `gone`: removed in the other app. Only when that app still shows something else, as Apple Health looks just as empty when reading isn't allowed.
    public static func changes(found: [LogEntry], log: [LogEntry], seen: Set<UUID>, since: Date) -> (save: [LogEntry], gone: [LogEntry], added: Int, seen: Set<UUID>) {
        let mine = Dictionary(log.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var save: [LogEntry] = [], added = 0
        for var entry in found {
            if let old = mine[entry.id] {
                // Your own time, name and meal beat the other app's.
                if old.timeSet { entry.at = old.at; entry.timeSet = true }
                entry.note = old.note ?? entry.note
                entry.mealType = old.mealType
                if entry != old { save.append(entry) }
            } else if !seen.contains(entry.id) {
                save.append(entry)
                added += 1
            }
        }
        let ids = Set(found.map(\.id)), live = Set(found.map { "\($0.kind)\($0.source ?? "")" })
        let gone = log.filter { seen.contains($0.id) && !ids.contains($0.id) && !$0.timeSet && $0.at > since.addingTimeInterval(3600) && live.contains("\($0.kind)\($0.source ?? "")") }
        return (save, gone, added, seen.union(ids))
    }

    static func id(_ key: String) -> UUID {
        let b = Array(SHA256.hash(data: Data("health/\(key)".utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], (b[6] & 0x0F) | 0x80, b[7], (b[8] & 0x3F) | 0x80, b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
