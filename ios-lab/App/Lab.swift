import SukoonCore
import SwiftUI

/// Ties the link, the rules and the alarms together. Everything runs on the main queue.
final class Lab: ObservableObject {
    static let shared = Lab()
    @Published private(set) var running = UserDefaults.standard.bool(forKey: "running")
    @Published private(set) var newest: Reading?

    /// The AlarmKit alarm waiting for an answer. Kept, because the app may be closed when it rings.
    @Published private(set) var trying: Try? = UserDefaults.standard.data(forKey: "alarmTry").flatMap { try? JSONDecoder().decode(Try.self, from: $0) } {
        didSet { UserDefaults.standard.set(trying.flatMap { try? JSONEncoder().encode($0) }, forKey: "alarmTry") }
    }
    @Published private(set) var tryFailed: String?

    struct Try: Codable {
        let tone: Alarms.Tone, setting: Setting, at: Date
        var key: String { Lab.key(tone, setting) }
    }
    /// The hardest first: silent in either Focus, and this iPhone can't be the alarm at night.
    enum Setting: String, Codable, CaseIterable {
        case dnd = "Do Not Disturb on", sleep = "Sleep Focus on", plain = "No Focus", silent = "Silent mode on", closed = "Sukoon swiped away"
        var focus: Bool { self == .dnd || self == .sleep }
    }
    static func key(_ tone: Alarms.Tone, _ setting: Setting) -> String { "alarmTry-\(tone.rawValue)-\(setting.rawValue)" }
    /// What was answered last time, or nil if it was never tried.
    static func result(_ tone: Alarms.Tone, _ setting: Setting) -> String? { UserDefaults.standard.string(forKey: key(tone, setting)) }
    static var silentInFocus: Bool {
        Setting.allCases.contains { $0.focus && result(.sukoon, $0).map { !$0.hasPrefix(Heard.yes.rawValue) } ?? false }
    }
    enum Heard: String, CaseIterable {
        case yes = "I heard it", silent = "It showed, but no sound", nothing = "Nothing happened"
    }

    private let log = LabLog.shared
    private let alarms = Alarms()
    private let memory = bytes(hex: FakeSensor.memory)
    private var link: SensorLink!
    private var monitor: Monitor
    private let settings: AlarmSettings = {
        var s = AlarmSettings()
        s.signalLossMinutes = 10
        return s
    }()

    private static let file = URL.applicationSupportDirectory.appending(path: "monitor.json")

    private init() {
        monitor = (try? JSONDecoder().decode(Monitor.self, from: Data(contentsOf: Self.file))) ?? Monitor()
        newest = monitor.newest
        alarms.answered = { [weak self] what in
            guard let self else { return }
            let type = what.type
            monitor.snooze(type, now: Date(), settings: settings)
            save()
            log.add("silenced", ["alarm": type.rawValue])
        }
        link = SensorLink(.fake(restoreID: "sukoon-lab", nextLogin: Self.fakeLogin)) { [weak self] in self?.packet($0) }
        log.add("app started", ["running": running, "signatureEnds": signatureEnds()?.formatted(.iso8601) ?? "unknown"])
        // Also when iOS starts the app in the background: this is what hands the connection back.
        if running { link.start() }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.check() }
    }

    /// Saved before it is sent: a number used twice is refused.
    private static func fakeLogin() -> (count: Int, payload: [UInt8]?)? {
        let count = UserDefaults.standard.integer(forKey: "loginCount") + 1
        UserDefaults.standard.set(count, forKey: "loginCount")
        return (count, Libre2.loginPayload(uid: bytes(hex: FakeSensor.uid), patchInfo: bytes(hex: FakeSensor.patchInfo), count: UInt32(count)))
    }

    func start() {
        guard !SensorTest.shared.connected else { return }
        Task { @MainActor in
            guard OwnSensor.shared.source == nil else { tryFailed = "Let go of the practice sensor under You, Sensor first."; return }
            await alarms.askPermission()
            running = true
            UserDefaults.standard.set(true, forKey: "running")
            log.add("test started", Dictionary(uniqueKeysWithValues: Alarms.Way.allCases.map { ($0.rawValue, $0.on) }))
            link.start()
        }
    }

    func stop() {
        running = false
        UserDefaults.standard.set(false, forKey: "running")
        link.stop()
        alarms.cancelAll()
        monitor = Monitor()
        newest = nil
        save()
        log.add("test stopped")
    }

    func tryAlarm(_ tone: Alarms.Tone, _ setting: Setting, as type: AlarmType) {
        Task { @MainActor in
            let at = Date().addingTimeInterval(30)
            tryFailed = nil
            do {
                try await alarms.tryAlarmKit(tone, setting.rawValue, as: type, at: at)
                trying = Try(tone: tone, setting: setting, at: at)
            } catch {
                tryFailed = "Not booked: \(error.localizedDescription)"
                log.add("alarmKit try failed", ["tone": tone.rawValue, "why": String(describing: error)])
            }
        }
    }

    /// The only thing that counts as an alarm that works: someone says they heard it.
    func answer(_ heard: Heard) {
        guard let trying else { return }
        log.add("alarmKit answer", ["tone": trying.tone.rawValue, "with": trying.setting.rawValue, "answer": heard.rawValue, "due": trying.at.formatted(date: .omitted, time: .standard)])
        UserDefaults.standard.set("\(heard.rawValue), \(Date().formatted(date: .abbreviated, time: .shortened))", forKey: trying.key)
        self.trying = nil
    }

    func silence() {
        alarms.silence()
        monitor.state.activeSince.keys.forEach { monitor.snooze($0, now: Date(), settings: settings) }
        save()
        log.add("silenced")
    }

    private func packet(_ data: [UInt8]) {
        let now = Date()
        guard running, let plain = try? Libre2.decryptBle(uid: bytes(hex: FakeSensor.uid), data: data) else { return log.add("bad packet") }
        let (age, points) = Libre2.parseBle(FactoryCalibration(fram: memory), plain)
        guard monitor.add(age: age, points: points, lifetimeMinutes: Libre2.lifetimeMinutes(memory), now: now), let last = monitor.newest else {
            return log.add("nothing usable", ["age": age])
        }
        newest = last
        log.add("packet", ["age": age, "mgdl": last.mgDl])
        alarms.bookNoReadings(at: last.at.addingTimeInterval(Double(settings.signalLossMinutes * 60)))
        check()
    }

    private func check() {
        guard running else { return }
        monitor.evaluate(now: Date(), settings: settings).fire.forEach(alarms.sound)
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(monitor).write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

struct LabView: View {
    let close: () -> Void
    @ObservedObject private var lab = Lab.shared
    @ObservedObject private var log = LabLog.shared
    @AppStorage(Alarms.Way.sound.rawValue) private var sound = true
    @AppStorage(Alarms.Way.notification.rawValue) private var notification = true
    @AppStorage(Alarms.Way.alarmKit.rawValue) private var alarmKit = true
    @State private var setting = Lab.Setting.dnd
    @State private var high = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Fake sensor. Not your glucose, and not an alarm to rely on.").bold().foregroundStyle(.red)
                    LabeledContent("Fake reading", value: lab.newest.map { "\($0.mgDl) at \($0.at.formatted(date: .omitted, time: .shortened))" } ?? "none")
                    LabeledContent("Signature ends", value: signatureEnds()?.formatted(date: .abbreviated, time: .shortened) ?? "unknown")
                    Button(lab.running ? "Stop the test" : "Start the test", role: lab.running ? .destructive : nil) {
                        lab.running ? lab.stop() : lab.start()
                    }
                    if lab.running { Button("Silence", action: lab.silence) }
                }
                Section("What makes noise (set before starting)") {
                    Toggle("Sound from the app", isOn: $sound)
                    Toggle("Notification", isOn: $notification)
                    Toggle("AlarmKit alarm", isOn: $alarmKit)
                }
                .disabled(lab.running)
                Section {
                    NavigationLink("Sensor test") { SensorTestView() }.disabled(lab.running)
                } footer: {
                    Text(lab.running ? "Stop the alarm test first." : "One supervised test: the hand-over code, then 25 minutes of reading.")
                }
                Section {
                    if let trying = lab.trying {
                        TimelineView(.periodic(from: .now, by: 1)) { now in
                            Text("\(trying.setting.rawValue). " + (now.date < trying.at ? "Due at \(trying.at.formatted(date: .omitted, time: .standard)). Lock the iPhone now." : "Did the \(trying.at.formatted(date: .omitted, time: .standard)) alarm ring?")).bold()
                        }
                        ForEach(Lab.Heard.allCases, id: \.self) { heard in Button(heard.rawValue) { lab.answer(heard) } }
                    } else {
                        Picker("Set the iPhone to", selection: $setting) { ForEach(Lab.Setting.allCases, id: \.self) { Text($0.rawValue) } }
                        Picker("Looks like", selection: $high) { Text("▼ Low").tag(false); Text("▲ High").tag(true) }
                        Button("Sukoon's sound, in 30 seconds") { lab.tryAlarm(.sukoon, setting, as: high ? .high : .low) }
                        Button("Apple's sound, in 30 seconds") { lab.tryAlarm(.apple, setting, as: high ? .high : .low) }
                    }
                    if let failed = lab.tryFailed { Text(failed).foregroundStyle(.red) }
                    if Lab.silentInFocus { Text("Silent in a Focus: this iPhone can't be your alarm at night. Keep the A23 on.").bold().foregroundStyle(.red) }
                    ForEach(Lab.Setting.allCases, id: \.self) { setting in
                        LabeledContent(setting.rawValue, value: Lab.result(.sukoon, setting) ?? "Not proven")
                        if let apple = Lab.result(.apple, setting) { LabeledContent("Same, Apple's sound", value: apple) }
                    }
                } header: {
                    Text("Does the iPhone's own alarm ring?")
                } footer: {
                    Text("First check Settings → Sounds & Haptics: Ringtones, and on iOS 27 also Alarms and Timers. Then set the iPhone as it says, and lock it. Sukoon can't read those volumes, or see a Focus. Only your answer counts: a booked alarm isn't proof.")
                }
                .disabled(lab.running)
                Section("Log") {
                    ShareLink("Share the log", item: log.file)
                    Button("Clear the log", role: .destructive, action: log.clear).disabled(lab.running)
                    ForEach(Array(log.lines.enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }
                }
            }
            .navigationTitle("For testing")
            .toolbar { Button("Done", action: close) }
        }
    }
}
