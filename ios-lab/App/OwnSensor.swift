import SukoonCore
import SwiftUI

/// The sensor this iPhone keeps by itself: connects, reads every minute, also while closed, and comes back after a restart.
/// For now only the practice sensor gets here (RealSensor.mayStay), and its numbers never sound an alarm or feed a dose.
@MainActor
final class OwnSensor: ObservableObject {
    static let shared = OwnSensor()

    enum State: Equatable { case none, looking, warming(minutes: Int), reading, ended, stuck }

    @Published private(set) var state = State.none
    /// As the sensor gave them, before any calibration.
    @Published private(set) var raw: [Reading] = []
    private var kept: KeptSensor?
    private var handover: Handover?
    private var link: SensorLink?
    private var monitor = Monitor()
    private let log = LabLog.shared
    private let defaults = UserDefaults.standard
    private let file = URL.applicationSupportDirectory.appending(path: "own-readings.txt")

    var source: Source? { handover.map { $0.kind == .real ? .sensor : .fakeSensor } }
    var endsAt: Date? { handover?.endsAt }

    private init() {
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.link?.restartIfSilent() } }
        guard let data = Keychain.read("ownSensor") else { return }
        guard let k = try? JSONDecoder().decode(KeptSensor.self, from: data), let h = k.handover() else { forget(); return }
        (kept, handover) = (k, h)
        monitor = defaults.data(forKey: "ownMonitor").flatMap { try? JSONDecoder().decode(Monitor.self, from: $0) } ?? Monitor()
        raw = (try? String(contentsOf: file, encoding: .utf8)).map { ReadingLog.read($0, since: Date().addingTimeInterval(-ReadingLog.keeps)) } ?? []
        try? raw.map(ReadingLog.line).joined().write(to: file, atomically: true, encoding: .utf8) // once a start: what's over a month old goes
        connect()
    }

    /// Takes a scanned code. Everything from a sensor before goes first.
    func keep(_ code: String) throws {
        let new = try KeptSensor(code: code, now: Date(), after: defaults.integer(forKey: "loginCount"))
        guard let h = new.handover() else { throw Handover.Refusal.values }
        forget()
        (kept, handover) = (new, h)
        save()
        log.add("sensor kept", ["kind": h.kind.rawValue])
        connect()
    }

    func tryAgain() {
        kept?.tryAgain()
        save()
        connect()
    }

    /// Lets go of the sensor and removes its values and readings from this iPhone.
    func forget() {
        link?.stop()
        link = nil
        (kept, handover, monitor, raw, state) = (nil, nil, Monitor(), [], .none)
        Keychain.write("ownSensor", nil)
        defaults.removeObject(forKey: "ownMonitor")
        for id in Self.restoreIDs.values { Keychain.write(SensorLink.knownKey(id), nil) }
        try? FileManager.default.removeItem(at: file)
    }

    /// One each, so what iOS kept for a real sensor is never picked up as the practice one.
    private static let restoreIDs: [Handover.Kind: String] = [.fake: "sukoon-own-practice", .real: "sukoon-own"]
    @discardableResult private func save() -> Bool { Keychain.write("ownSensor", kept.flatMap { try? JSONEncoder().encode($0) }) }

    private func connect() {
        guard let h = handover else { return }
        guard h.age(Date()) < h.lifetimeMinutes else { state = .ended; return }
        link?.stop()
        state = .looking
        let login: () -> (count: Int, payload: [UInt8]?)? = { [weak self] in
            guard let self, let count = self.kept?.nextLogin() else { return nil }
            guard self.save() else { return nil } // stored before it is sent, or not sent: a number used twice is refused
            if h.kind == .fake { self.defaults.set(count, forKey: "loginCount") }
            return (count, h.login(count: count))
        }
        let target: Target = h.kind == .real ? .real(h, restoreID: Self.restoreIDs[.real], nextLogin: login) : .fake(restoreID: Self.restoreIDs[.fake], nextLogin: login)
        link = SensorLink(target, onNoTriesLeft: { [weak self] in self?.state = .stuck }) { [weak self] in self?.packet($0) }
        link?.start()
    }

    private func packet(_ data: [UInt8]) {
        guard let h = handover else { return }
        let now = Date()
        guard let read = h.open(data, now: now) else { return log.add("packet refused") }
        if let k = kept, k.failed > 0 { kept?.heard(); save() }
        guard read.age < h.lifetimeMinutes else {
            link?.stop()
            state = .ended
            return
        }
        guard read.age >= 60 else { state = .warming(minutes: 60 - read.age); return }
        state = .reading
        guard monitor.add(age: read.age, points: read.points, lifetimeMinutes: h.lifetimeMinutes, now: now) else { return }
        let had = Dictionary(raw.suffix(600).map { ($0.at.timeIntervalSince1970.rounded(), $0.mgDl) }, uniquingKeysWith: { $1 })
        let new = monitor.readings.filter { had[$0.at.timeIntervalSince1970.rounded()] != $0.mgDl }
        append(new)
        monitor.trim(now: now) // after saving: a packet also brings minutes from before the window
        defaults.set(try? JSONEncoder().encode(monitor), forKey: "ownMonitor")
        raw = ReadingLog.read((raw.suffix(600) + new).map(ReadingLog.line).joined(), since: .distantPast).reduce(into: Array(raw.dropLast(600))) { $0.append($1) }
        AppModel.shared.sensorRead()
    }

    private func append(_ new: [Reading]) {
        let data = Data(new.map(ReadingLog.line).joined().utf8)
        if let f = try? FileHandle(forWritingTo: file) {
            defer { try? f.close() }
            _ = try? f.seekToEnd()
            try? f.write(contentsOf: data)
        } else { try? data.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication) }
    }
}

extension AppModel {
    /// Your finger-pricks against this iPhone's own sensor. Nothing for readings from the A23: that phone may have calibrated them already.
    var calibrated: Calibrator.Result? {
        guard prefs.calibrate, source == .sensor || source == .fakeSensor else { return nil }
        return Calibrator.fit(Calibrator.pairs(entries, raw: OwnSensor.shared.raw), now: Date())
    }
    func sensorReadings(since: Date) -> [Reading] {
        let recent = OwnSensor.shared.raw.filter { $0.at >= since }
        guard let c = calibrated?.calibration else { return recent }
        return recent.map(c.apply)
    }
}

/// You → Sensor: what this iPhone is connected to, the practice, and calibration.
struct SensorView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var sensor = OwnSensor.shared
    @State private var letGo = false

    var body: some View {
        Page(title: t("Sensor", "السينسور", "المستشعر"), bar: false) {
            Rows(title: t("Connection", "الاتصال")) {
                Row(t("This iPhone", "الأيفون ده", "هذا الآيفون"), status)
                if sensor.source == .fakeSensor, sensor.state == .reading, let last = sensor.raw.last { Row(t("Practice reading", "قراية التدريب", "قراءة التدريب"), "\(last.mgDl) · \(ago(last.at, app.now))") }
                Row(t("Your sensor", "السينسور بتاعك", "مستشعرك"), t("On the A23", "على الـ A23"))
                if app.own, app.source == .cloud {
                    Row(t("Last reading", "آخر قراية", "آخر قراءة"), app.feed.readings.last.map { ago($0.at, app.now) } ?? t("None today", "مفيش النهارده", "لا شيء اليوم"))
                }
            }
            if sensor.source != nil { kept } else { practice }
            calibration
            Rows {
                Row(t("Sukoon renews in", "سكون يتجدّد خلال", "يتجدّد سكون خلال"), signatureEnds().map { let d = max(0, Int($0.timeIntervalSinceNow / 86_400)); return t("\(d) days", "\(d) يوم") } ?? t("Unknown", "مش معروف", "غير معروف"))
            }
        }
        .confirmationDialog(t("Let go of the practice sensor?", "تسيب سينسور التدريب؟", "فصل مستشعر التدريب؟"), isPresented: $letGo, titleVisibility: .visible) {
            Button(t("Let go", "سيبه", "افصل"), role: .destructive) { sensor.forget(); if app.source == .fakeSensor || app.source == .sensor { app.use(.cloud) } }
        }
    }

    private var status: String {
        switch sensor.state {
        case .none: t("Not connected", "مش متوصّل", "غير متصل")
        case .looking: t("Looking for it", "بيدوّر عليه", "يبحث عنه")
        case .warming(let m): t("Warming up, \(m) min", "بيسخّن، \(m) دقيقة", "يُحمّى، \(m) دقيقة")
        case .reading: t("Practice sensor", "سينسور تدريب", "مستشعر تدريب")
        case .ended: t("Ended", "خلص", "انتهى")
        case .stuck: t("It refused 3 times", "رفض ٣ مرات", "رفض ٣ مرات")
        }
    }

    private var kept: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("Practice sensor", "سينسور التدريب", "مستشعر التدريب")).font(.body.weight(.semibold))
                Text(t("Made-up numbers, to try the whole path. They never sound an alarm or suggest a dose.", "أرقام متألّفة عشان نجرّب الطريق كله. عمرها ما بترن ولا بتقترح جرعة.", "أرقام غير حقيقية لتجربة المسار كاملًا. لا تُطلق منبّهًا ولا تقترح جرعة.")).font(.subheadline).foregroundStyle(Look.sub)
                if sensor.state == .stuck { Button(t("Try again", "جرّب تاني", "أعد المحاولة"), action: sensor.tryAgain).buttonStyle(BigButton(height: 50)) }
                if let source = sensor.source {
                    if app.source == source { Button(t("Back to my own readings", "ارجع لقراياتي", "العودة إلى قراءاتي")) { app.use(.cloud) }.buttonStyle(BigButton(height: 50)) }
                    else { Button(t("Show its readings on Now", "ورّيني قراياته", "عرض قراءاته")) { app.use(source) }.buttonStyle(BigButton(height: 50)) }
                }
                Button(t("Let go", "سيبه", "افصل")) { letGo = true }.buttonStyle(BigButton(fill: Look.lowCard, ink: Look.red, height: 50))
            }
        }
    }

    private var practice: some View {
        Card {
            Text(t("Move a sensor to this iPhone", "انقل السينسور للأيفون ده", "نقل مستشعر إلى هذا الآيفون")).font(.body.weight(.semibold))
            Text(t("Locked for now. First the practice, then one supervised test on a sensor's last day. Until then your sensor stays on the A23.",
                   "مقفول دلوقتي. الأول التدريب، وبعدها اختبار واحد وإنت مركّز في آخر يوم للسينسور. لحد ساعتها السينسور بتاعك على الـ A23.",
                   "مقفل حاليًا. التدريب أولًا، ثم اختبار واحد بإشراف في آخر يوم للمستشعر. حتى ذلك الحين يبقى مستشعرك على A23.")).font(.subheadline).foregroundStyle(Look.sub).padding(.vertical, 8)
            NavigationLink(value: Place.sensorTest) { Text(t("Open the practice", "افتح التدريب", "فتح التدريب")) }.buttonStyle(BigButton(height: 50))
        }
    }

    private var calibration: some View {
        Group {
            if app.source == .cloud || app.source == .sample {
                Card(title: S("calibration_title")) {
                    SmallNote(t("For a sensor connected to this iPhone. Readings from the A23 come as that phone calibrated them, so they aren't changed again here.",
                                "للسينسور اللي متوصّل بالأيفون ده. قرايات الـ A23 بتيجي متعايرة من هناك، فمش بتتغيّر تاني هنا.",
                                "لمستشعر متصل بهذا الآيفون. قراءات A23 تصل كما عايرها ذلك الهاتف، فلا تُغيَّر هنا مرة أخرى."))
                }
            } else {
                Rows(title: S("calibration_title")) {
                    Switch(S("calibration_toggle"), sub: S("calibration_body"), on: Binding(get: { app.prefs.calibrate }, set: { app.prefs.calibrate = $0; app.sensorRead() }))
                    if let r = app.calibrated { VStack(alignment: .leading, spacing: 6) { ForEach(lines(r), id: \.self) { SmallNote($0) } }.padding(12) }
                }
            }
        }
    }
    private func lines(_ r: Calibrator.Result) -> [String] {
        var out: [String] = []
        if let c = r.calibration {
            out.append(S("calibration_using", c.pairsUsed, String(format: "%.2f", c.slope), String(format: "%+.0f", c.intercept)))
            let now = OwnSensor.shared.raw.last?.mgDl ?? 120
            out.append(S("calibration_example", now, c.apply(now), 65, c.apply(65)))
        } else { out.append(S("calibration_waiting")) }
        if !r.skipped.isEmpty { out.append(S("calibration_skipped", r.skipped.count)) }
        out.append(S("calibration_caps", "0.80", "1.25", Int(Calibrator.interceptLimit)))
        return out
    }
}
