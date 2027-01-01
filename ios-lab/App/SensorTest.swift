import SukoonCore
import SwiftUI
import VisionKit

/// The supervised sensor test: scan the code, connect, read, let go. A practice with the fake sensor takes
/// exactly the same steps, and this build must have passed one before it will touch a real sensor.
/// The hand-over lives in memory only. No alarms here: during the test, no low alarm works.
final class SensorTest: ObservableObject {
    static let shared = SensorTest()
    static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"

    enum Ending { case stopped, noTries, timeUp }

    @Published private(set) var handover: Handover?
    @Published private(set) var refusal: String?
    @Published private(set) var connected = false // from the Connect tap until the sensor is let go
    @Published private(set) var ending: Ending?
    @Published private(set) var record = TestRecord()
    @Published private(set) var newest: Reading?
    @Published private(set) var wasReal = false
    @Published private(set) var passed = false
    @Published private(set) var practised = UserDefaults.standard.string(forKey: "practisedBuild") == SensorTest.build
    @Published private(set) var triesUsed = 0

    private let log = LabLog.shared
    private var code: String?
    private var link: SensorLink?
    private var monitor = Monitor()
    private var timer: Timer?
    private var budget: LoginBudget {
        get { (Keychain.read("realLogins") ?? UserDefaults.standard.data(forKey: "realLogins")).flatMap { try? JSONDecoder().decode(LoginBudget.self, from: $0) } ?? LoginBudget() }
    }

    func scanned(_ text: String) {
        handover = nil
        code = nil
        refusal = nil
        do {
            let h = try Handover.read(text, now: Date())
            if h.kind == .real {
                guard practised else { return refuse("Practise with the fake sensor first. This version of the app hasn't passed a practice on this iPhone.") }
                guard budget.used == 0 else { return refuse("The one sensor test has already been used. Another needs a new yes.") }
            }
            handover = h
            code = text
            log.add("code accepted", ["kind": h.kind.rawValue])
        } catch {
            refuse((error as? Handover.Refusal)?.rawValue ?? Handover.Refusal.unreadable.rawValue)
        }
    }

    /// Only for the practice sensor; KeptSensor refuses a real one.
    @MainActor func keep() {
        guard !connected, !Lab.shared.running, let text = code else { return }
        do {
            try OwnSensor.shared.keep(text)
            handover = nil
            code = nil
            AppModel.shared.use(.fakeSensor)
            AppModel.shared.open(.sensor)
        } catch { refuse((error as? Handover.Refusal)?.rawValue ?? Handover.Refusal.unreadable.rawValue) }
    }

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            if let self, self.connected, !self.passed { self.record.unlocked() }
        }
    }

    private func refuse(_ why: String) {
        refusal = why
        log.add("code refused")
    }

    @MainActor func connect() {
        guard !connected, !Lab.shared.running, let h = handover else { return }
        if OwnSensor.shared.source != nil { return refuse("Let go of the practice sensor under You, Sensor first.") }
        do { try h.check(now: Date()) } catch {
            handover = nil
            return refuse((error as? Handover.Refusal)?.rawValue ?? "")
        }
        (record, monitor, newest, ending, passed, triesUsed) = (TestRecord(), Monitor(), nil, nil, false, 0)
        wasReal = h.kind == .real
        connected = true
        log.add("sensor test started", ["kind": h.kind.rawValue])
        let target: Target = wasReal ? .real(h) { [weak self] in self?.realLogin(h) } : .fake(restoreID: nil) { [weak self] in self?.practiceLogin(h) }
        link = SensorLink(target, isOver: { [weak self] in self?.tick(); return self?.connected != true }, onNoTriesLeft: { [weak self] in self?.stop(.noTries) }) { [weak self] in self?.packet($0) }
        link?.start()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func realLogin(_ h: Handover) -> (count: Int, payload: [UInt8]?)? {
        var b = budget
        guard let count = b.next(after: h.count) else { return nil }
        guard let data = try? JSONEncoder().encode(b), Keychain.write("realLogins", data) else { return nil } // stored before it is sent, or not sent
        triesUsed = b.used
        return (count, h.login(count: count))
    }

    /// The same three tries, but a practice can be repeated.
    private func practiceLogin(_ h: Handover) -> (count: Int, payload: [UInt8]?)? {
        guard triesUsed < LoginBudget.most else { return nil }
        triesUsed += 1
        let count = max(h.count, UserDefaults.standard.integer(forKey: "loginCount")) + 1
        UserDefaults.standard.set(count, forKey: "loginCount")
        return (count, h.login(count: count))
    }

    private func packet(_ data: [UInt8]) {
        guard connected, let h = handover else { return }
        let now = Date()
        guard let read = h.open(data, now: now) else { return log.add("packet refused") }
        let locked = !UIApplication.shared.isProtectedDataAvailable
        // Only a minute with a glucose value counts.
        if monitor.add(age: read.age, points: read.points, lifetimeMinutes: h.lifetimeMinutes, now: now) {
            newest = monitor.newest
            record.add(at: now, age: read.age, locked: locked)
        }
        log.add("test packet", ["locked": locked])
        tick()
    }

    /// Runs with every packet too, because timers stand still while the phone is locked.
    private func tick() {
        guard connected, let h = handover else { return }
        if !passed, record.passed(now: Date()) {
            passed = true
            if !wasReal {
                practised = true
                UserDefaults.standard.set(Self.build, forKey: "practisedBuild")
            }
        }
        if Date() >= h.handBackAt { stop(.timeUp) } else { objectWillChange.send() }
    }

    func stop(_ why: Ending) {
        guard connected else { return }
        connected = false
        ending = why
        link?.stop()
        link = nil
        handover = nil
        timer?.invalidate()
        UIApplication.shared.isIdleTimerDisabled = false
        log.add("sensor test ended", ["why": "\(why)", "passed": passed, "minutes": record.received])
    }
}

struct SensorTestView: View {
    @ObservedObject private var test = SensorTest.shared
    @State private var scanning = false
    @State private var asking = false

    var body: some View {
        List {
            if test.connected { running } else {
                if let ending = test.ending { result(ending) }
                start
            }
        }
        .navigationTitle("Sensor test")
        .navigationBarBackButtonHidden(test.connected)
        .sheet(isPresented: $scanning) { CodeScanner { scanning = false; test.scanned($0) } }
        .confirmationDialog("Ready?", isPresented: $asking, titleVisibility: .visible) {
            Button("Connect") { test.connect() }
        } message: {
            Text("The Android phone's Bluetooth is off. You are awake, steady and not low. Your meter and fast sugar are beside you.")
        }
    }

    @ViewBuilder private var start: some View {
        Section {
            LabeledContent("Practice passed", value: test.practised ? "Yes" : "Not yet")
            Button("Scan the code") { scanning = true }.disabled(!DataScannerViewController.isSupported)
            if let why = test.refusal { Text(why).bold().foregroundStyle(.red) }
        } footer: {
            Text("Version \(SensorTest.build). A real sensor needs a passed practice on this version first.")
        }
        if let h = test.handover {
            Section(h.kind == .real ? "Real sensor" : "Practice, fake sensor") {
                LabeledContent("Sensor day", value: "\(h.age(Date()) / 1440 + 1)")
                LabeledContent("Sensor ends", value: h.endsAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Hand back by", value: h.handBackAt.formatted(date: .omitted, time: .shortened))
                Button("Connect") { h.kind == .real ? (asking = true) : test.connect() }
                if h.kind == .fake { Button("Keep it connected, like a real one") { test.keep() } }
            }
        }
    }

    @ViewBuilder private var running: some View {
        Section {
            Text(test.wasReal ? "No low alarm is working now. Keep your meter beside you." : "Practice. Not your glucose.").bold().foregroundStyle(.red)
            if test.wasReal, let r = test.newest, r.mgDl < 80 {
                Text("Near low or low. Stop here, have fast sugar, and check with your meter.").font(.title3.bold()).foregroundStyle(.red)
            }
            LabeledContent(test.wasReal ? "Reading" : "Fake reading", value: reading)
            LabeledContent("Minutes received", value: "\(test.record.received)")
            LabeledContent("Locked minutes", value: locked)
            LabeledContent("Login tries", value: "\(test.triesUsed) of \(LoginBudget.most)")
            if let h = test.handover { LabeledContent("Hand back by", value: h.handBackAt.formatted(date: .omitted, time: .shortened)) }
        } footer: {
            Text("Compare the reading with the Android phone's last number and your meter. Then lock the phone for 11 minutes.")
        }
        Section { Button("Stop and let go of the sensor", role: .destructive) { test.stop(.stopped) } }
    }

    private func result(_ ending: SensorTest.Ending) -> some View {
        Section("Result") {
            switch ending {
            case .stopped: Text("Stopped.")
            case .noTries: Text("Three login tries used, so it stopped.")
            case .timeUp: Text("Time is up, so it let go of the sensor.")
            }
            LabeledContent("Locked test", value: test.passed ? "Passed" : "Not passed")
            LabeledContent("Minutes received", value: "\(test.record.received)")
            if test.wasReal {
                Text("Now give the sensor back: turn this iPhone's Bluetooth off, turn the Android phone's on, then You, Sensor, Connect sensor, and tap. It's done only when the Android phone shows a fresh reading.").bold()
            }
        }
    }

    private var reading: String {
        test.newest.map { "\($0.mgDl) at \($0.at.formatted(date: .omitted, time: .shortened))" } ?? "waiting"
    }

    private var locked: String {
        switch test.record.locked(now: Date()) {
        case .notYet: "not started"
        case .running(let n): "\(n) so far"
        case .done(let n): "\(n) of \(TestRecord.lockedMinutes)"
        }
    }
}

/// The camera, looking for one QR code. Nothing is kept.
private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .accurate, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) { try? scanner.startScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var found: ((String) -> Void)?
        init(_ found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                guard let text = code.payloadStringValue, let found else { continue }
                self.found = nil
                scanner.stopScanning()
                return found(text)
            }
        }
    }
}
