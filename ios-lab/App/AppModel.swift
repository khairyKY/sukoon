import CryptoKit
import SukoonCore
import SwiftUI
import WidgetKit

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
    /// Every setting. Saved as it changes.
    @Published var prefs = Prefs.load() {
        didSet {
            guard prefs != oldValue else { return }
            TargetRange.high = prefs.targetHigh
            #if DEBUG
            if Demo.on { return }
            #endif
            prefs.save()
            plan()
        }
    }
    /// Books the quiet reminders again; cheap to call often.
    private func plan() { Task { await Reminders.refresh(self) } }
    var settings: AlarmSettings { get { prefs.alarms } set { prefs.alarms = newValue.sanitized() } }

    // Where the app is: the tab, the page under You, and the sheet on top.
    @Published var tab = AppTab.now
    @Published var trends = TrendsPart.graph
    @Published var path: [Place] = []
    @Published var sheet: AppSheet?
    @Published var undo: Undo?

    private(set) var me: UUID?
    let alarms = Alarms(logs: false)
    private var logbook: Logbook?
    private var history: [UUID: (since: Date, asked: Date, readings: [Reading])] = [:]
    private var ticker: Timer?
    private let defaults = UserDefaults.standard

    var source: Source { feed.source }
    var own: Bool { person?.own ?? true }

    private init() {
        alarms.answered = { [weak self] in self?.answer($0.type, own: $0.who == nil) }
        TargetRange.high = prefs.targetHigh
        #if DEBUG
        if Demo.on { startDemo(); return }
        #endif
        let chosen = defaults.string(forKey: "source").flatMap(Source.init(rawValue:))
        let source: Source = chosen == .sample ? .sample : .cloud // a kept sensor is picked up below: it starts after this
        feed = source == .sample ? SampleData.day(endingAt: now) : Feed(source: .cloud, readings: [])
        openLogbook()
        if let chosen, chosen == .fakeSensor || chosen == .sensor { Task { @MainActor in if OwnSensor.shared.source == chosen { use(chosen) } } }
        ticker = .scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    // MARK: loading

    /// Runs while the app is on screen: everything at once, then every minute.
    func watch() async {
        #if DEBUG
        if Demo.on { return }
        #endif
        ClosedLook.plan(prefs.closedAlarms)
        await reload()
        plan()
        MeterLink.shared.start(self)
        await Health.shared.sync(self)
        if signedIn == true, !Reminders.welcoming, let ends = signatureEnds() { await Reminders.renewal(ends) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            if Task.isCancelled { return }
            if person == nil { await reload() } else { await refresh() }
            await Health.shared.sync(self)
        }
    }

    func reload() async {
        let user = await Cloud.shared.user
        if user != me { me = user; openLogbook() }
        signedIn = user != nil
        guard user != nil, source == .cloud else { return }
        do {
            let found = try await Cloud.shared.people()
            guard user == me, source == .cloud else { return } // signed out or switched meanwhile
            people = found + others
            let chosen = defaults.string(forKey: "person").flatMap(UUID.init)
            let next = people.first { $0.id == chosen } ?? people.first
            if person != nil, next?.id != person?.id { clearReadings() } // at the start there is nothing to clear, and an alarm may be ringing
            person = next
            offline = false
            await refresh(all: true)
            findOthers()
            await shareWithWidgets()
        } catch { if user == me { failed(error) } }
        loaded = true
    }

    /// People from LibreLinkUp and Dexcom. On the side: a slow answer there must not hold up a Sukoon reading.
    private var others: [Person] = []
    private func findOthers() {
        Task {
            let found = await Feeds.shared.people().map { Person(id: Self.id($0.key), name: $0.name, feed: $0.key) }
            guard found != others, signedIn == true, source == .cloud else { return }
            others = found
            people = people.filter { $0.feed == nil } + found
            if let person, person.feed != nil, !found.contains(where: { $0.id == person.id }), let first = people.first { choose(first) }
            else if let chosen = found.first(where: { $0.id.uuidString == defaults.string(forKey: "person") }) { choose(chosen) }
        }
    }
    /// The same ID each time for the same person on another service.
    private static func id(_ key: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(key.utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
    private func fetch(_ person: Person, since: Date) async throws -> [Reading] {
        if let feed = person.feed { return try await Feeds.shared.readings(feed, since: since) }
        return try await Cloud.shared.readings(person.id, since: since)
    }

    func refresh(all: Bool = false) async {
        guard source == .cloud, let person else { return }
        let day = Date().addingTimeInterval(-86_400)
        // Three hours back each time: the Android sends what it caught up on after a gap.
        let since = all ? day : max(day, feed.readings.last?.at.addingTimeInterval(-3 * 3600) ?? day)
        do {
            let new = try await fetch(person, since: since)
            guard self.person?.id == person.id, source == .cloud else { return } // switched meanwhile
            let merged = Dictionary((feed.readings + new).map { ($0.at, $0) }, uniquingKeysWith: { $1 }).values.filter { $0.at >= day }
            feed = Feed(source: .cloud, readings: Array(merged))
            offline = false
        } catch { if self.person?.id == person.id { failed(error) } }
        tick() // the alarm first: nothing below may hold it up
        guard person.feed == nil else { return }
        let said = await Cloud.shared.onIt(person.id)
        if self.person?.id == person.id { onIt = said }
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
        if source != .cloud { person = nil } // the sample day is nobody's, not a follower's view
        feed = source == .sample ? SampleData.day(endingAt: Date()) : Feed(source: source, readings: [])
        openLogbook()
        sensorRead()
        Task { await reload() }
    }

    /// The sensor on this iPhone has something new, or its calibration changed. Also while closed: Bluetooth woke Sukoon.
    func sensorRead() {
        guard source == .sensor || source == .fakeSensor else { return }
        feed = Feed(source: source, readings: sensorReadings(since: Date().addingTimeInterval(-86_400)))
        loaded = true
        let was = looking
        looking = true
        tick()
        looking = was
    }

    private var clockOffset: Double?

    private func clearReadings() {
        feed = Feed(source: source, readings: [])
        onIt = []
        alarmState = AlarmState()
        treatedAt = nil
        allLogged = nil
        learned = nil
        urgentOnScreen = false
        alarms.silence()
        Reminders.forgetCheck()
    }

    /// Longer stretches, for Trends. Kept ten minutes.
    func readings(days: Int) async throws -> [Reading] {
        #if DEBUG
        if Demo.on { return (0..<days).reversed().flatMap { back in Demo.readings(now).map { Reading(at: $0.at.addingTimeInterval(-86_400 * Double(back)), mgDl: $0.mgDl + (back * 7) % 23, trend: $0.trend) } } }
        #endif
        if source == .sensor || source == .fakeSensor { return sensorReadings(since: Date().addingTimeInterval(-Double(days) * 86_400)) }
        guard days > 1, source == .cloud, let person else { return feed.readings }
        let since = Date().addingTimeInterval(-Double(days) * 86_400)
        if let kept = history[person.id], kept.since <= since.addingTimeInterval(600), kept.asked.timeIntervalSinceNow > -600 { return kept.readings.filter { $0.at >= since } }
        let new = try await fetch(person, since: since)
        history[person.id] = (since, Date(), new)
        return new
    }

    /// The widgets show your own readings, never someone else's. This also redraws them.
    func shareWithWidgets() async {
        guard let user = me, people.contains(where: \.own), let link = try? await Cloud.shared.widgetLink(lang: arabic ? "ar" : "en"), user == me else { return }
        try? Store.save(link)
        WidgetCenter.shared.reloadAllTimelines()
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
        others = []
        person = nil
        me = nil
        openLogbook()
        history = [:]
        loaded = false
        signedIn = false
        defaults.removeObject(forKey: "person")
        try? Store.save(nil)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: alarms, only while the app is open

    private var rules: AlarmSettings {
        var s = settings
        // A workout, the night after it or a smaller meal lifts your low line. Worked out anew each time, never saved over yours: it goes back by itself.
        guard let person, !person.own else { return Modes.alarmSettings(s, modes) }
        func shares(_ alarm: String) -> Bool { person.alarms?.contains(alarm) ?? true }
        s = AlarmSettings()
        s.lowEnabled = shares("LOW")
        s.goingLowEnabled = shares("GOING_LOW")
        s.highEnabled = false
        s.signalLossEnabled = false
        s.fastFallEnabled = false
        return s
    }

    /// You said all the rapid insulin still working is in this logbook. In memory only: a restart asks again.
    @Published var allLogged: InsulinConfirmed?
    @Published var learned: RatioLearner.Report?

    /// Right before something is worked out or used: a screen can be as old as the last time Sukoon was open.
    func look() {
        now = Date()
        // The clock was moved: nothing timed by it still holds. This count goes on while the iPhone sleeps, and no setting changes it.
        let offset = now.timeIntervalSince1970 - Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        let before = clockOffset
        clockOffset = offset
        guard let before, abs(offset - before) > 30 else { return }
        clearReadings()
        sensorRead()
        Task { await refresh(all: true) }
    }

    func tick() {
        look()
        if source == .sample, now.timeIntervalSince(feed.readings.last?.at ?? .distantPast) >= 60 { feed = SampleData.day(endingAt: now) }
        let open = UIApplication.shared.applicationState == .active
        if !source.isMadeUp, open || looking { LiveReading.show(prefs.liveActivity && own ? feed.readings.last : nil, now: now) }
        // Made-up readings never sound. A closed app looks only when iOS lets it, and you asked for it.
        guard !source.isMadeUp, open || (looking && prefs.closedAlarms) else { return }
        // A time ahead of this phone's clock proves nothing, so it can't raise or end an alarm.
        let past = feed.readings.suffix(120).filter { now.timeIntervalSince($0.at) >= -120 }
        let recent = past.filter { now.timeIntervalSince($0.at) <= 30 * 60 || $0 == past.last }
        guard !recent.isEmpty else { urgentOnScreen = false; return } // just opened: no reading yet, so nothing starts, ends or forgets a snooze
        let before = alarmState
        let result = AlarmEngine.evaluate(Array(recent), now: now, settings: rules, state: alarmState, pausedUntil: own ? prefs.pausedUntil : nil)
        alarmState = result.state
        if !result.cleared.isEmpty { alarms.silence(only: result.cleared) }
        if alarmState.activeSince[.urgentLow] == nil || !feed.isFresh(now: now) { urgentOnScreen = false } // an old number is nothing to act on
        if let worst = result.fire.max(by: { $0.type.soundRank < $1.type.soundRank }) {
            func wait(_ alert: SukoonCore.Alert) { alarmState.lastAlertAt[alert.type] = before.lastAlertAt[alert.type] } // again in 15 seconds
            guard !open || !alarms.busy(for: worst.type) else { return result.fire.forEach(wait) }
            let rang = open ? alarms.ring(worst, who: own ? nil : person?.name, prefs) : alarms.ringClosed(worst, who: own ? nil : person?.name)
            if own { remember(worst, rang: open && rang, handed: !open) }
            result.fire.filter { !rang || (open && $0.type != worst.type) }.forEach(wait) // no sound, or only the worst had its turn
            if worst.type.loud { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
            if worst.type == .urgentLow, own { urgentOnScreen = true }
        }
    }

    /// While `tick` runs for a look iOS allowed.
    private var looking = false

    /// iOS woke Sukoon for a few seconds: the same reading, the same rules, a notification and an iPhone alarm instead of the app's own sound.
    func lookWhileClosed() async {
        ClosedLook.plan(prefs.closedAlarms)
        guard prefs.closedAlarms, source == .cloud else { return }
        looking = true
        if person == nil { await reload() } else { await refresh() }
        looking = false
        await alarms.booked()
    }

    /// What rang here, for the list under Alarms. Playing a sound is all this knows: not whether you heard it.
    private func remember(_ alert: SukoonCore.Alert, rang: Bool, handed: Bool) {
        let entry = AlarmLog.Entry(at: now, type: alert.type, kind: .fired, mgDl: alert.mgDl, sounded: rang, screen: !handed && alert.type == .urgentLow, posted: handed)
        defaults.set(AlarmLog.add(entry, to: alarmLog).map(AlarmLog.encode), forKey: "alarmLog")
    }
    var alarmLog: [AlarmLog.Entry] { (defaults.stringArray(forKey: "alarmLog") ?? []).compactMap(AlarmLog.decode) }

    /// The bar's button. That alarm alone is snoozed, by its own rule; none is switched off, and a worse one still sounds at once.
    private func answer(_ type: AlarmType, own: Bool) {
        alarmState = AlarmEngine.snooze(alarmState, type, minutes: snoozeMinutes(type, own: own), now: Date())
        if type == .urgentLow { urgentOnScreen = false }
    }
    /// A followed person's alarm has the standard times, also right after opening, when Sukoon doesn't know yet whom you were looking at.
    func snoozeMinutes(_ type: AlarmType, own: Bool) -> Int { type.snoozeMinutes(own ? Modes.alarmSettings(settings, modes) : AlarmSettings()) }

    func snooze() {
        for type in alarmState.activeSince.keys where [.urgentLow, .low, .goingLow].contains(type) {
            alarmState = AlarmEngine.snooze(alarmState, type, minutes: snoozeMinutes(type, own: own), now: Date())
        }
        alarms.silence(only: [.urgentLow, .low, .goingLow])
        urgentOnScreen = false
    }

    func treated() {
        treatedAt = Date()
        snooze()
        Reminders.checkAgain()
    }

    func answerOnIt(urgent: Bool) async -> Bool {
        guard let person else { return false }
        do { try await Cloud.shared.sayOnIt(person.id, urgent: urgent) } catch { return false }
        if self.person?.id == person.id { alarms.silence() }
        return true
    }

    // MARK: logbook, on this iPhone only

    private func openLogbook() {
        let folder = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = source.logbookName(user: me)
        logbook = name.flatMap { try? Logbook(file: folder.appending(path: $0)) }
        logbookBroken = name != nil && logbook == nil
        entries = logbook?.entries ?? []
    }

    var logbookFile: URL? { entries.isEmpty ? nil : source.logbookName(user: me).map { URL.applicationSupportDirectory.appending(path: $0) } }

    func log(_ new: [LogEntry]) -> Bool { change { try $0.save(new) } }
    func delete(_ entry: LogEntry) -> Bool { change { try $0.delete(entry.id) } }

    /// Saves, and offers it back for a few seconds.
    func logged(_ new: [LogEntry], _ text: String) -> Bool {
        guard log(new) else { return false }
        undo = Undo(text: S("entry_saved", text), entries: new.map(\.id))
        return true
    }
    func takeBack(_ undo: Undo) {
        _ = change { book in for id in undo.entries { try book.delete(id) } }
        self.undo = nil
    }

    private func change(_ how: (inout Logbook) throws -> Void) -> Bool {
        guard var book = logbook, (try? how(&book)) != nil else { return false }
        logbook = book
        let gone = Set(entries.map(\.id)).subtracting(book.entries.map(\.id))
        gone.forEach(MealPhotos.remove) // a meal's photo goes with it
        entries = book.entries
        plan()
        if prefs.calibrate, source != .cloud { sensorRead() } // a finger-prick may change the calibration
        return true
    }

    /// Finger-pricks to draw on your own graph.
    var pricks: [LogEntry] { own ? entries.filter { $0.kind == .fingerstick } : [] }

    var insulinWorking: Double { InsulinOnBoard.total(entries, now: now, action: prefs.insulin) }

    // MARK: Today, and what Now says

    /// Your own logbook next to your own readings; nobody else's glucose is ever explained by your meals.
    var mine: [LogEntry] { own ? entries : [] }

    var modes: ActiveModes {
        var fasting = prefs.fasting
        if let place = prefs.place, let day = PrayerTimes.of(Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now), lat: place.lat, lng: place.lng, method: place.method) {
            fasting.suhoorEnds = Modes.secondOfDay(day.fajr)
            fasting.iftar = Modes.secondOfDay(day.maghrib)
        }
        var m = Modes.active(now: now, manualWorkoutUntil: prefs.workoutUntil, manualWorkoutStart: prefs.workoutStart, events: mine, fasting: fasting, sickSince: prefs.sickSince)
        m.mealWatchUntil = Modes.mealWatch(until: prefs.mealWatchUntil, start: prefs.mealWatchStart, events: mine, now: now)
        return m
    }

    /// Where your low alarm is right now, and why it isn't where you set it.
    var lowNow: (line: Int, why: String?) {
        let m = modes, line = Modes.alarmSettings(settings, m).low
        guard line != settings.low || !settings.lowEnabled && (m.workingOut || m.mealWatchUntil != nil || m.nightWatch) else { return (line, nil) }
        if m.workingOut { return (line, t("\(line) for your workout", "\(line) عشان التمرين", "\(line) أثناء التمرين")) }
        if let until = m.mealWatchUntil { return (line, t("\(line) until \(time(until)), after your smaller meal", "\(line) لحد \(time(until))، بعد الوجبة الأصغر", "\(line) حتى \(time(until))، بعد الوجبة الأصغر")) }
        return (line, t("\(line) tonight, after your workout", "\(line) الليلة دي، بعد التمرين", "\(line) هذه الليلة، بعد التمرين"))
    }

    var brief: Brief? {
        guard own else { return nil }
        return HomeBriefs.of(feed.readings, events: mine, now: now, action: prefs.insulin, treatedAt: treatedAt, modes: modes)
    }

    /// One of your gym days, or a workout today.
    var gymToday: Bool {
        let days: [DayOfWeek] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        let m = modes
        return prefs.goal.gymDays.contains(days[Calendar.current.component(.weekday, from: now) - 1]) || m.workingOut || m.lastWorkoutEnd.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false
    }

    /// Opens a page under You from anywhere.
    func open(_ place: Place) {
        sheet = nil
        tab = .you
        path = [place]
    }

    var pausedUntil: Date? { prefs.pausedUntil.flatMap { $0 > now ? $0 : nil } }

    func pause(_ minutes: Int?) {
        prefs.pausedUntil = minutes.map { Date().addingTimeInterval(Double($0 * 60)) }
        if minutes != nil { alarms.silence(only: Set(AlarmType.allCases).subtracting([.urgentLow])) }
        tick()
    }

    func startWorkout(_ minutes: Int) {
        prefs.workoutStart = Date()
        prefs.workoutUntil = Date().addingTimeInterval(Double(minutes * 60))
        tick() // the new line counts from now, not from the next look
    }
    func endWorkout() { prefs.workoutUntil = Date(); tick() }

    #if DEBUG
    /// Pictures on GitHub: every screen with made-up numbers. Not in the app you install.
    private func startDemo() {
        signedIn = Demo.screen != "signin" && !Demo.screen.hasPrefix("first")
        loaded = true
        me = UUID()
        people = [Person(id: me!, name: "Sukoon", own: true)] + (Demo.kind == "follow" ? [Person(id: UUID(), name: "Mum")] : [])
        person = people.last
        feed = Feed(source: Demo.kind == "sample" ? .sample : .cloud, readings: Demo.readings(now))
        entries = Demo.entries(now)
        prefs = Prefs()
        prefs.onboarded = !Demo.screen.hasPrefix("first")
        prefs.goal.kind = .bulk
        prefs.insightsAcknowledged = true
        prefs.profile = Profile(weightKg: 80, heightCm: 180, ageYears: 29, sex: .male)
        if Demo.screen == "workout" { prefs.workoutStart = now.addingTimeInterval(-900); prefs.workoutUntil = now.addingTimeInterval(2700) }
        if Demo.screen.hasPrefix("dose") || ["mealless", "learning"].contains(Demo.screen) {
            prefs.dose.enabled = true
            for slot in MealSlot.allCases { prefs.dose[slot] = 12 }
            prefs.dose.correctionFactor = 50
            prefs.learnFrom = now.addingTimeInterval(-30 * 86_400)
            if Demo.screen != "doseask" { allLogged = InsulinConfirmed(at: now, entries: entries, action: prefs.insulin) }
        }
        if Demo.screen == "today" { prefs.fasting.on = true; prefs.sickSince = now.addingTimeInterval(-3600) }
        let level = feed.readings.last?.mgDl ?? 0
        if level < 70 { alarmState.activeSince[level < 55 ? .urgentLow : .low] = now }
        urgentOnScreen = Demo.kind == "urgent"
        Demo.open(self)
        if let type = defaults.string(forKey: "alarm").flatMap(AlarmType.init) { // -alarm high: one that is sounding, for the tap test
            alarmState.activeSince[type] = now
            _ = alarms.ring(SukoonCore.Alert(type: type, mgDl: type == .urgentLow ? 52 : type == .low ? 64 : type.soundRank > 0 ? 82 : 212, minutesSinceReading: 0), who: own ? nil : person?.name, prefs)
        }
    }
    #endif
}

#if DEBUG
enum Demo {
    static let kind = UserDefaults.standard.string(forKey: "demo") ?? ""
    static let screen = UserDefaults.standard.string(forKey: "screen") ?? ""
    static let on = !kind.isEmpty
    static let estimate = Estimate(foods: [
        EstimatedFood(item: portion(t("Koshari", "كشري"), carbs: 60, protein: 14, fat: 9, kcal: 410), portion: t("A small plate, about 200 g", "طبق صغير، حوالي 200 جم"), range: 50...75),
        EstimatedFood(item: portion(t("Tomato salad", "سلطة طماطم"), carbs: 5), portion: t("A small bowl", "طبق صغير"), range: 3...8),
    ], doubt: t("A photo can't show oil, sugar or what's underneath.", "الصورة مش بتبيّن الزيت ولا السكر ولا اللي تحت."))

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

    /// Any tab, page or sheet by its name, for the pictures.
    @MainActor static func open(_ app: AppModel) {
        if let tab = AppTab(rawValue: screen) { app.tab = tab }
        if let part = TrendsPart(rawValue: screen) { app.tab = .trends; app.trends = part }
        if let place = Place.named(screen) { app.tab = .you; app.path = [place] }
        app.sheet = switch screen {
        case "add": .choose
        case "say", "estimate", "photo": .say
        case "meal": .add(.carb)
        case "dosemeal", "doseask": app.entries.last { $0.kind == .carb }.map(AppSheet.insulinFor)
        case "mealless": app.entries.last { $0.kind == .carb }.map { AppSheet.mealChanged($0, planned: 64) }
        case "insulindose": .add(.insulin)
        case "prick": .add(.fingerstick)
        case "ketone": .add(.ketone)
        case "today", "workout": .today
        case "arrange": .arrange
        case "stats": .stats
        case "change": app.entries.first { $0.kind == .insulin }.map(AppSheet.change)
        case "detail": app.entries.last { $0.kind == .carb }.map(AppSheet.meal)
        default: nil
        }
    }

    static func entries(_ now: Date) -> [LogEntry] {
        guard screen != "empty" else { return [] }
        func at(_ hoursAgo: Double) -> Date { now.addingTimeInterval(-hoursAgo * 3600) }
        var breakfast = LogEntry(at: at(6.5), kind: .carb, value: 44, note: arabic ? "فول وعيش" : "Foul and bread")
        (breakfast.fiber, breakfast.protein, breakfast.fat, breakfast.kcal, breakfast.mealType) = (12, 18, 9, 390, 1)
        var lunch = LogEntry(at: at(3), kind: .carb, value: 64, note: arabic ? "كشري" : "Koshari")
        (lunch.fiber, lunch.protein, lunch.fat, lunch.kcal, lunch.mealType) = (8, 15, 11, 480, 2)
        if ["dosemeal", "doseask", "dosenow"].contains(screen) { // eaten 20 minutes ago, its insulin not logged
            lunch.at = at(0.33)
            return [LogEntry(at: at(4.5), kind: .insulin, value: 4, mealId: breakfast.id), breakfast, lunch]
        }
        if screen == "mealless" { // ate 24 g of 64 g, an hour ago
            lunch.at = at(1); lunch.value = 24
            return [lunch, LogEntry(at: at(1), kind: .insulin, value: 5.5, mealId: lunch.id)]
        }
        return [
            LogEntry(at: at(30), kind: .carb, value: 52, note: arabic ? "مكرونة" : "Pasta", site: nil), LogEntry(at: at(30.1), kind: .insulin, value: 5),
            LogEntry(at: at(17), kind: .basal, value: 20, site: "THIGH_LEFT"), LogEntry(at: at(6.8), kind: .insulin, value: 4.5, site: "ABDOMEN_LEFT", mealId: breakfast.id), breakfast,
            LogEntry(at: at(4), kind: .fingerstick, value: 131), LogEntry(at: at(3.2), kind: .insulin, value: 6.5, site: "ABDOMEN_RIGHT", mealId: lunch.id), lunch,
            LogEntry(at: at(1.5), kind: .activity, value: 25, note: arabic ? "مشي" : "Walk"),
        ]
    }
}
#endif
