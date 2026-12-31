import SukoonCore
import SwiftUI

/// What the screens show, and the alarm that sounds while the app is open. The A23 stays the real alarm.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var signedIn: Bool?            // nil until the Keychain was read
    @Published private(set) var people: [Person] = []
    @Published private(set) var person: Person?
    @Published private(set) var feed = Feed(source: .cloud, readings: [])
    @Published private(set) var onIt: [OnIt] = []
    @Published private(set) var offline = false
    @Published private(set) var loaded = false
    @Published private(set) var now = Date()
    @Published private(set) var alarmState = AlarmState()
    @Published private(set) var treatedAt: Date?
    @Published var urgentOnScreen = false
    @Published private(set) var entries: [LogEntry] = []
    @Published private(set) var logbookBroken = false
    @Published var settings = AppModel.savedSettings() { didSet { save(settings) } }

    private(set) var me: UUID?
    let alarms = Alarms(logs: false)
    private var logbook: Logbook?
    private var history: [UUID: (since: Date, asked: Date, readings: [Reading])] = [:]
    private var ticker: Timer?
    private let defaults = UserDefaults.standard

    var source: Source { feed.source }
    var own: Bool { person?.own ?? true }

    private init() {
        #if DEBUG
        if Demo.on { startDemo(); return }
        #endif
        let source: Source = defaults.string(forKey: "source") == Source.sample.rawValue ? .sample : .cloud
        feed = source == .sample ? SampleData.day(endingAt: now) : Feed(source: .cloud, readings: [])
        openLogbook()
        ticker = .scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    // MARK: loading

    /// Runs while the app is on screen: everything at once, then every minute.
    func watch() async {
        #if DEBUG
        if Demo.on { return }
        #endif
        await reload()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { await refresh() }
        }
    }

    func reload() async {
        me = await Cloud.shared.user
        signedIn = me != nil
        guard me != nil, source == .cloud else { return }
        do {
            people = try await Cloud.shared.people()
            let chosen = defaults.string(forKey: "person").flatMap(UUID.init)
            let next = people.first { $0.id == chosen } ?? people.first
            if next?.id != person?.id { clearReadings() }
            person = next
            offline = false
            await refresh(all: true)
        } catch { failed(error) }
        loaded = true
    }

    func refresh(all: Bool = false) async {
        guard source == .cloud, let person else { return }
        let day = Date().addingTimeInterval(-86_400)
        // Three hours back each time: the Android sends what it caught up on after a gap.
        let since = all ? day : max(day, feed.readings.last?.at.addingTimeInterval(-3 * 3600) ?? day)
        do {
            async let answers = Cloud.shared.onIt(person.id)
            let new = try await Cloud.shared.readings(person.id, since: since)
            let said = await answers
            guard self.person?.id == person.id, source == .cloud else { return } // switched meanwhile
            let merged = Dictionary((feed.readings + new).map { ($0.at, $0) }, uniquingKeysWith: { $1 }).values.filter { $0.at >= day }
            feed = Feed(source: .cloud, readings: Array(merged))
            onIt = said
            offline = false
        } catch { failed(error) }
        tick()
    }

    private func failed(_ error: Error) {
        if case Cloud.Problem.signedOut = error { forgetAccount() } else if !(error is CancellationError) { offline = true }
    }

    func choose(_ next: Person) {
        guard next.id != person?.id else { return }
        defaults.set(next.id.uuidString, forKey: "person")
        clearReadings()
        person = next
        Task { await refresh(all: true) }
    }

    func use(_ source: Source) {
        guard source != self.source else { return }
        defaults.set(source.rawValue, forKey: "source")
        clearReadings()
        if source == .sample { person = nil } // the sample day is nobody's, not a follower's view
        feed = source == .sample ? SampleData.day(endingAt: Date()) : Feed(source: source, readings: [])
        openLogbook()
        Task { await reload() }
    }

    private func clearReadings() {
        feed = Feed(source: source, readings: [])
        onIt = []
        alarmState = AlarmState()
        treatedAt = nil
        urgentOnScreen = false
        alarms.silence()
    }

    /// Longer stretches, for Trends. Kept ten minutes.
    func readings(days: Int) async throws -> [Reading] {
        guard days > 1, source == .cloud, let person else { return feed.readings }
        let since = Date().addingTimeInterval(-Double(days) * 86_400)
        if let kept = history[person.id], kept.since <= since.addingTimeInterval(600), kept.asked.timeIntervalSinceNow > -600 { return kept.readings.filter { $0.at >= since } }
        let new = try await Cloud.shared.readings(person.id, since: since)
        history[person.id] = (since, Date(), new)
        return new
    }

    // MARK: account

    func signedInNow() async { loaded = false; await reload() }

    func signOut() async {
        await Cloud.shared.signOut()
        forgetAccount()
    }

    private func forgetAccount() {
        clearReadings()
        people = []
        person = nil
        me = nil
        history = [:]
        loaded = false
        signedIn = false
        defaults.removeObject(forKey: "person")
    }

    // MARK: alarms, only while the app is open

    private var rules: AlarmSettings {
        var s = settings
        s.fastFallEnabled = false // not on the Alarms screen yet
        s.fastRiseEnabled = false
        guard let person, !person.own else { return s }
        func shares(_ alarm: String) -> Bool { person.alarms?.contains(alarm) ?? true }
        s = AlarmSettings()
        s.lowEnabled = shares("LOW")
        s.goingLowEnabled = shares("GOING_LOW")
        s.highEnabled = false
        s.signalLossEnabled = false
        s.fastFallEnabled = false
        return s
    }

    private func tick() {
        now = Date()
        if source == .sample, now.timeIntervalSince(feed.readings.last?.at ?? .distantPast) >= 60 { feed = SampleData.day(endingAt: now) }
        // Made-up readings never sound, and a closed app can't.
        guard !source.isMadeUp, UIApplication.shared.applicationState == .active else { return }
        let recent = feed.readings.suffix(60).filter { now.timeIntervalSince($0.at) <= 30 * 60 || $0 == feed.readings.last }
        let result = AlarmEngine.evaluate(Array(recent), now: now, settings: rules, state: alarmState)
        alarmState = result.state
        if !result.cleared.isEmpty { alarms.silence() }
        if alarmState.activeSince[.urgentLow] == nil { urgentOnScreen = false }
        if let worst = result.fire.max(by: { $0.type.soundRank < $1.type.soundRank }) {
            alarms.ring(worst.type)
            if worst.type.loud { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
            if worst.type == .urgentLow, own { urgentOnScreen = true }
        }
    }

    func snooze() {
        for type in alarmState.activeSince.keys where [.urgentLow, .low, .goingLow].contains(type) {
            alarmState = AlarmEngine.snooze(alarmState, type, minutes: 15, now: Date()) // the engine keeps urgent low at 5
        }
        alarms.silence()
        urgentOnScreen = false
    }

    func treated() {
        treatedAt = Date()
        snooze()
    }

    func answerOnIt(urgent: Bool) async -> Bool {
        guard let person else { return false }
        do { try await Cloud.shared.sayOnIt(person.id, urgent: urgent) } catch { return false }
        alarms.silence()
        return true
    }

    // MARK: logbook, on this iPhone only

    private func openLogbook() {
        let folder = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        logbook = try? Logbook(file: folder.appending(path: source.logbookName))
        logbookBroken = logbook == nil
        entries = logbook?.entries ?? []
    }

    var logbookFile: URL? { logbookBroken || entries.isEmpty ? nil : URL.applicationSupportDirectory.appending(path: source.logbookName) }

    /// All of them or none: a meal is never saved without the insulin typed with it.
    func log(_ new: [LogEntry]) -> Bool {
        guard new.allSatisfy(\.isValid), logbook != nil else { return false }
        for (i, entry) in new.enumerated() {
            do { try logbook!.save(entry) } catch {
                new.prefix(i).forEach { try? logbook!.delete($0.id) }
                entries = logbook!.entries
                return false
            }
        }
        entries = logbook!.entries
        return true
    }

    func delete(_ entry: LogEntry) -> Bool {
        guard logbook != nil, (try? logbook!.delete(entry.id)) != nil else { return false }
        entries = logbook!.entries
        return true
    }

    var insulinWorking: Double { InsulinOnBoard.total(entries, now: now, action: InsulinAction()) }

    // MARK: settings

    private static func savedSettings() -> AlarmSettings {
        let d = UserDefaults.standard
        func on(_ key: String, _ normally: Bool) -> Bool { d.object(forKey: key) as? Bool ?? normally }
        var s = AlarmSettings()
        s.lowEnabled = on("alarmLow", true)
        s.goingLowEnabled = on("alarmGoingLow", true)
        s.signalLossEnabled = on("alarmNoReadings", true)
        s.highEnabled = on("alarmHigh", false)
        return s
    }

    private func save(_ s: AlarmSettings) {
        defaults.set(s.lowEnabled, forKey: "alarmLow")
        defaults.set(s.goingLowEnabled, forKey: "alarmGoingLow")
        defaults.set(s.signalLossEnabled, forKey: "alarmNoReadings")
        defaults.set(s.highEnabled, forKey: "alarmHigh")
    }

    #if DEBUG
    /// Pictures on GitHub: every screen with made-up numbers. Not in the app you install.
    private func startDemo() {
        signedIn = Demo.screen != "signin"
        loaded = true
        me = UUID()
        people = [Person(id: me!, name: "Sukoon", own: true)] + (Demo.kind == "follow" ? [Person(id: UUID(), name: "Mum")] : [])
        person = people.last
        feed = Feed(source: Demo.kind == "sample" ? .sample : .cloud, readings: Demo.readings(now))
        entries = Demo.entries(now)
        let level = feed.readings.last?.mgDl ?? 0
        if level < 70 { alarmState.activeSince[level < 55 ? .urgentLow : .low] = now }
        urgentOnScreen = Demo.kind == "urgent"
    }
    #endif
}

#if DEBUG
enum Demo {
    static let kind = UserDefaults.standard.string(forKey: "demo") ?? ""
    static let screen = UserDefaults.standard.string(forKey: "screen") ?? ""
    static let on = !kind.isEmpty

    static func readings(_ now: Date) -> [Reading] {
        let end: [Int]
        switch kind {
        case "low", "follow": end = [128, 126, 123, 121, 118, 114, 110, 107, 103, 99, 94, 90, 86, 81, 77, 72, 67, 62]
        case "urgent": end = [128, 126, 120, 112, 104, 96, 88, 80, 74, 69, 66, 63, 61, 59, 57, 55, 54, 52]
        case "sample": end = [110, 108, 107, 109, 113, 120, 128, 135, 143, 150, 156, 161, 166, 170, 174, 177, 180, 182]
        case "old": end = [96, 99, 104, 112, 124, 139]
        default: end = [96, 99, 104, 112, 124, 139, 152, 160, 163, 161, 155, 148, 141, 136, 131, 128, 126, 124]
        }
        let last = now.addingTimeInterval(kind == "old" ? -2 * 3600 : 0)
        let start = last.addingTimeInterval(-Double(end.count - 1) * 600)
        let recent = end.enumerated().map { Reading(at: start.addingTimeInterval(Double($0.offset) * 600), mgDl: $0.element, trend: $0.offset == end.count - 1 ? (kind == "sample" ? 1 : end.last! < 70 ? -1 : 0) : 0) }
        return SampleData.day(endingAt: now).readings.filter { $0.at < start } + recent
    }

    static func entries(_ now: Date) -> [LogEntry] {
        guard screen != "empty" else { return [] }
        func at(_ hoursAgo: Double) -> Date { now.addingTimeInterval(-hoursAgo * 3600) }
        return [
            LogEntry(at: at(17), kind: .basal, value: 20), LogEntry(at: at(6.8), kind: .insulin, value: 4.5), LogEntry(at: at(6.5), kind: .carb, value: 44),
            LogEntry(at: at(4), kind: .fingerstick, value: 131), LogEntry(at: at(3.2), kind: .insulin, value: 6.5), LogEntry(at: at(3), kind: .carb, value: 64),
        ]
    }
}
#endif
