import SukoonCore
import SwiftUI

/// Ties the link, the rules and the alarms together. Everything runs on the main queue.
final class Lab: ObservableObject {
    static let shared = Lab()
    @Published private(set) var running = UserDefaults.standard.bool(forKey: "running")
    @Published private(set) var newest: Reading?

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

    func silence() {
        alarms.silence()
        monitor.snoozeActive(now: Date(), settings: settings)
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

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        _ = Lab.shared
        return true
    }
}

@main
struct LabApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    var body: some Scene { WindowGroup { LabView() } }
}

struct LabView: View {
    @ObservedObject private var lab = Lab.shared
    @ObservedObject private var log = LabLog.shared
    @AppStorage(Alarms.Way.sound.rawValue) private var sound = true
    @AppStorage(Alarms.Way.notification.rawValue) private var notification = true
    @AppStorage(Alarms.Way.alarmKit.rawValue) private var alarmKit = true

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
                Section("Log") {
                    ShareLink("Share the log", item: log.file)
                    Button("Clear the log", role: .destructive, action: log.clear).disabled(lab.running)
                    ForEach(Array(log.lines.enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }
                }
            }
            .navigationTitle("Sukoon alarm lab")
        }
    }
}
