import Foundation

/// One thing logged: a meal, insulin, a finger-prick, a workout. Same names as Android's events, so a backup can move between them.
public struct LogEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case carb = "CARB", insulin = "INSULIN", basal = "BASAL", fingerstick = "FINGERSTICK"
        case activity = "ACTIVITY", note = "NOTE", ketone = "KETONE", weight = "WEIGHT"

        /// What a typed value may be. Outside it is a slip of the finger, never saved.
        var allowed: ClosedRange<Double> {
            switch self {
            case .carb: 0...500
            case .insulin, .basal: 0...100
            case .fingerstick: 20...600
            case .activity: 0...1440
            case .ketone: 0...20
            case .weight: 1...400
            case .note: 0...0
            }
        }
    }

    public var id: UUID
    public var at: Date
    public var kind: Kind
    /// Grams of carbs, units, meter mg/dL, minutes, mmol/L or kg, by kind.
    public var value: Double?
    public var note: String?

    public init(id: UUID = UUID(), at: Date, kind: Kind, value: Double? = nil, note: String? = nil) {
        self.id = id; self.at = at; self.kind = kind; self.value = value; self.note = note
    }

    public var isValid: Bool {
        if kind == .note { return !(note ?? "").isEmpty }
        guard let value, value.isFinite, value > 0 else { return false }
        return kind.allowed.contains(value)
    }
}

/// The logbook, kept in one file. Every change is on disk before it counts.
// ponytail: one JSON file rewritten per change; SQLite if years of entries make saving slow
public struct Logbook: Sendable {
    public enum Problem: Error { case notValid }

    public private(set) var entries: [LogEntry]
    private let file: URL

    /// Throws on a file it can't read, so a damaged logbook is never quietly replaced by an empty one.
    public init(file: URL) throws {
        self.file = file
        entries = FileManager.default.fileExists(atPath: file.path)
            ? try JSONDecoder().decode([LogEntry].self, from: Data(contentsOf: file)) : []
    }

    /// A backup made by this app. Throws unless every entry in it makes sense.
    public static func read(backup: Data) throws -> [LogEntry] {
        let entries = try JSONDecoder().decode([LogEntry].self, from: backup)
        guard !entries.isEmpty, entries.allSatisfy(\.isValid) else { throw Problem.notValid }
        return entries
    }

    /// Adds an entry, or replaces the one with the same id.
    public mutating func save(_ entry: LogEntry) throws { try save([entry]) }

    /// All of them or none, in one write: a meal is never kept without the insulin typed with it.
    public mutating func save(_ new: [LogEntry]) throws {
        guard !new.isEmpty, new.allSatisfy(\.isValid) else { throw Problem.notValid }
        try write(entries.filter { old in !new.contains { $0.id == old.id } } + new)
    }

    public mutating func delete(_ id: UUID) throws { try write(entries.filter { $0.id != id }) }

    private mutating func write(_ new: [LogEntry]) throws {
        let sorted = new.sorted { $0.at < $1.at }
        try JSONEncoder().encode(sorted).write(to: file, options: .atomic)
        entries = sorted
    }
}

/// How rapid insulin works over time: when its effect peaks and when it is done.
public struct InsulinAction: Codable, Equatable, Sendable {
    public var peakMinutes: Int
    public var durationMinutes: Int

    public init(peakMinutes: Int = 75, durationMinutes: Int = 300) {
        self.peakMinutes = peakMinutes; self.durationMinutes = durationMinutes
    }

    /// The curve needs the peak well before half the duration.
    public func sanitized() -> InsulinAction {
        let duration = min(max(durationMinutes, 180), 480)
        return InsulinAction(peakMinutes: min(max(peakMinutes, 35), min(120, duration / 2 - 15)), durationMinutes: duration)
    }
}

/// Rapid insulin that hasn't acted yet. Long-acting is not counted. The same curve as Android's InsulinOnBoard.kt.
public enum InsulinOnBoard {
    /// Share of a dose still to act this many minutes after it was taken.
    public static func remaining(minutes: Double, _ action: InsulinAction) -> Double {
        let td = Double(action.durationMinutes), tp = Double(action.peakMinutes)
        if minutes <= 0 { return 1 }
        if minutes >= td { return 0 }
        let tau = tp * (1 - tp / td) / (1 - 2 * tp / td)
        let a = 2 * tau / td
        let s = 1 / (1 - a + (1 + a) * exp(-td / tau))
        let shape = (minutes * minutes / (tau * td * (1 - a)) - minutes / tau - 1) * exp(-minutes / tau) + 1
        return min(max(1 - s * (1 - a) * shape, 0), 1)
    }

    public static func total(_ entries: [LogEntry], now: Date, action: InsulinAction) -> Double {
        let action = action.sanitized()
        return entries.filter { $0.kind == .insulin }
            .reduce(0) { $0 + ($1.value ?? 0) * remaining(minutes: now.timeIntervalSince($1.at) / 60, action) }
    }
}
