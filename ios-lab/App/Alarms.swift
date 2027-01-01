import ActivityKit
import AlarmKit
import AppIntents
import AVFAudio
import CoreHaptics
import SukoonCore
import SwiftUI
import UserNotifications

/// The alarm's second button.
struct OpenSukoon: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open Sukoon"
    static let openAppWhenRun = true
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { .result() }
}

/// The three ways this app can make noise, each with its own switch so a test shows which one worked.
/// Every title says TEST: nobody should take these for a real low.
final class Alarms {
    enum Way: String, CaseIterable {
        case sound, notification, alarmKit
        var on: Bool { UserDefaults.standard.object(forKey: rawValue) as? Bool ?? true }
    }

    /// The sound of an AlarmKit alarm. On a real iPhone (31 Dec 2026) a test alarm with no sound named rang, but was silent
    /// in Do Not Disturb. The cause isn't known; ours is always named, to rule that out. Apple's own can only be picked in the lab, to find out which of the two is heard.
    enum Tone: String, Codable, CaseIterable {
        case sukoon, apple
        static let file = "sukoon-alarm.caf" // made by sound.sh; 28 s, because a named sound may play only once
        var sound: AlertConfiguration.AlertSound { self == .sukoon ? .named(Self.file) : .default }
    }

    private struct NoData: AlarmMetadata {}
    private let log: LabLog?
    private var player: AVAudioPlayer?
    private var playing: AlarmType?
    private var stopTimer: Timer?
    /// Someone answered this alarm on the bar: snooze it, by its own rule. The sound has stopped already.
    var answered: (@MainActor (Sounding) -> Void)?

    /// `logs`: only the alarm lab writes down what rang. The app itself keeps no such file.
    init(logs: Bool = true) {
        log = logs ? LabLog.shared : nil
        if logs { watchAlarmKit() } else { watchClosed() }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let ended = AVAudioSession.InterruptionType(rawValue: raw) == .ended
            log?.add("sound interrupted", ["ended": ended])
            // A call or another alarm took over: carry on if this alarm still has time left.
            if ended, let player { try? AVAudioSession.sharedInstance().setActive(true); player.play() }
        }
    }

    func askPermission() async {
        let notifications = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        let alarms = try? await AlarmManager.shared.requestAuthorization()
        await MainActor.run { log?.add("permissions", ["notifications": notifications, "alarmKit": alarms == .authorized]) }
    }

    /// What AlarmKit says its alarms are doing. "alerting" is not proof of sound: only a person can say that.
    private func watchAlarmKit() {
        Task { @MainActor [log] in
            log?.add("alarmKit", ["permission": String(describing: AlarmManager.shared.authorizationState),
                                  "soundFile": Bundle.main.url(forResource: Tone.file, withExtension: nil) != nil])
            var known: [UUID: String] = [:]
            for await alarms in AlarmManager.shared.alarmUpdates {
                let current = Dictionary(uniqueKeysWithValues: alarms.map { ($0.id, String(describing: $0.state)) })
                for (id, state) in current where known[id] != state { log?.add("alarmKit alarm", ["id": id.uuidString.prefix(4), "state": state]) }
                for id in known.keys where current[id] == nil { log?.add("alarmKit alarm", ["id": id.uuidString.prefix(4), "state": "gone"]) }
                known = current
            }
        }
    }

    /// One alarm by itself, far enough ahead to lock the phone or close the app. Throws if it wasn't booked.
    @MainActor
    func tryAlarmKit(_ tone: Tone, _ setting: String, as type: AlarmType, at date: Date) async throws {
        guard try await AlarmManager.shared.requestAuthorization() == .authorized else { throw CocoaError(.userCancelled) }
        let id = UUID()
        try await Self.schedule(id, title: "TEST: \(type == .high ? "high" : "low"), not real", as: type, at: date, tone: tone)
        log?.add("alarmKit try booked", ["id": id.uuidString.prefix(4), "tone": tone.rawValue, "with": setting, "mediaVolume": Double(AVAudioSession.sharedInstance().outputVolume)])
    }

    /// Apple draws the alarm: the black screen, the Stop button and the layout can't be changed. The words, one colour and a second button are ours.
    private static func schedule(_ id: UUID, title: String, as type: AlarmType, at date: Date, tone: Tone = .sukoon) async throws {
        // Told apart by shape too, not by colour alone.
        let (mark, colour): (String, Color) = switch type {
        case .urgentLow, .low, .goingLow, .fallingFast: ("▼ ", Color(red: 0.92, green: 0.30, blue: 0.27))
        case .high, .risingFast: ("▲ ", Color(red: 0.95, green: 0.66, blue: 0.23))
        case .signalLoss: ("", Color(red: 0.56, green: 0.75, blue: 0.66))
        }
        let open = AlarmButton(text: LocalizedStringResource(stringLiteral: t("Open Sukoon", "افتح سكون")), textColor: .white, systemImageName: type == .high ? "arrow.up.circle.fill" : "drop.fill")
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: mark + title), secondaryButton: open, secondaryButtonBehavior: .custom)
        let attributes = AlarmAttributes<NoData>(presentation: AlarmPresentation(alert: alert), metadata: nil, tintColor: colour)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: .alarm(schedule: .fixed(date), attributes: attributes, secondaryIntent: OpenSukoon(), sound: tone.sound))
    }

    // MARK: now

    /// The app's own sound, while it is open. No notification and no AlarmKit: those are only tested in the lab so far.
    /// False if it couldn't start, so it is tried again instead of counting as heard.
    func ring(_ alert: SukoonCore.Alert, who: String?, _ prefs: Prefs) -> Bool {
        let type = alert.type
        let rang = play(type, file: SoundPack.file(type, prefs), as: Sounding(type: type, mgDl: alert.mgDl, who: who))
        if playing == type { feel.start(Feel.of(type, prefs)) }
        return rang
    }
    let feel = Feeler()

    /// With Sukoon closed: a notification, and for the loud ones an iPhone alarm too. True means booked, never heard.
    func ringClosed(_ alert: SukoonCore.Alert, who: String?) -> Bool {
        let title = [who, alert.type.alarmTitle].compactMap { $0 }.joined(separator: ": ")
        notify(id: "closed", title: title, body: alert.type == .signalLoss ? "" : "\(alert.mgDl) \(S("home_unit_mgdl"))", at: nil)
        if alert.type.loud { book("closed", title: alert.type == .signalLoss ? title : "\(title) \(alert.mgDl)", as: alert.type, mgDl: alert.mgDl, who: who, at: Date().addingTimeInterval(5)) }
        return true
    }
    /// Until every booking has been handed to iOS, so a look isn't over too soon.
    func booked() async { await booking?.value }

    /// Four seconds of one sound, at the lowest rank: a real alarm takes over at once, and is never cut off by the end of the test.
    @MainActor func test(_ file: URL? = nil) async {
        guard playing == nil, play(.high, file: file, as: Sounding(type: .high, kind: .tryout)) else { return }
        let mine = player
        try? await Task.sleep(for: .seconds(4))
        if player === mine { stopSound() }
    }

    func sound(_ alert: SukoonCore.Alert) {
        let title = "TEST: \(alert.type.rawValue), \(alert.mgDl)"
        log?.add("alarm", ["alarm": alert.type.rawValue, "mgdl": alert.mgDl])
        if Way.sound.on { play(alert.type, as: Sounding(type: alert.type, mgDl: alert.mgDl, kind: .lab)) }
        if Way.notification.on { notify(id: "now", title: title, at: nil) }
        // Booked a few seconds ahead: AlarmKit only takes a time that is still to come.
        if Way.alarmKit.on, alert.type.loud { book("now", title: title, as: alert.type, at: Date().addingTimeInterval(5)) }
    }

    /// Another alarm, as urgent or more, has the sound now: this one waits for its turn. A sound being tried never holds one up.
    func busy(for type: AlarmType) -> Bool { !trying && (playing.map { $0.soundRank >= type.soundRank } ?? false) }
    private var trying = false

    @discardableResult
    private func play(_ type: AlarmType, file: URL? = nil, as what: Sounding) -> Bool {
        if let playing, playing.soundRank > type.soundRank { log?.add("sound waited", ["alarm": type.rawValue]); return true }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
            try session.setActive(true)
            // A sound that can't be opened is never a silent alarm: the beep plays instead.
            let player = try file.flatMap { try? AVAudioPlayer(contentsOf: $0) } ?? AVAudioPlayer(data: Self.beep)
            player.numberOfLoops = -1
            player.volume = 1
            guard player.play() else { log?.add("sound refused", ["alarm": type.rawValue]); return false } // what sounds now goes on
            self.player?.stop()
            self.player = player
            playing = type
            trying = what.kind == .tryout
            say(what)
            stopTimer?.invalidate()
            stopTimer = .scheduledTimer(withTimeInterval: Self.seconds(type), repeats: false) { [weak self] _ in self?.stopSound() }
            // "play() said yes" isn't sound: look a second later at whether it is really moving.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.player === player else { return }
                let running = player.isPlaying && player.currentTime > 0
                log?.add(running ? "sound running" : "sound NOT running", [
                    "alarm": type.rawValue, "volume": Double(session.outputVolume),
                    "route": session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ","),
                ])
            }
            return true
        } catch {
            log?.add("sound failed", ["alarm": type.rawValue, "why": (error as NSError).description])
            return false
        }
    }

    /// One alarm ended or was answered: only its own sound goes quiet, never another one's.
    func silence(only types: Set<AlarmType>) {
        if let playing, types.contains(playing) { stopSound() }
        if booked(slot).map({ types.contains($0.type) }) ?? true { cancel(slot) }
    }
    private var slot: String { log == nil ? "closed" : "now" } // the lab's alarms and the app's never touch each other

    /// The iPhone alarm in this slot, as the bar shows it.
    private func booked(_ slot: String) -> Sounding? {
        guard let what = UserDefaults.standard.stringArray(forKey: "alarm-\(slot)-what"), what.count == 3, let type = AlarmType(rawValue: what[0]) else { return nil }
        return Sounding(type: type, mgDl: Int(what[1]), who: what[2].isEmpty ? nil : what[2])
    }

    private func stopSound() {
        stopTimer?.invalidate()
        feel.stop()
        player?.stop()
        player = nil
        playing = nil
        SoundingNow.shared.end(ObjectIdentifier(self))
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// A minute for an urgent low, less for the rest. The tap test needs longer than that to get there.
    private static func seconds(_ type: AlarmType) -> TimeInterval {
        #if DEBUG
        if Demo.on { return 600 }
        #endif
        return type.soundSeconds
    }

    /// From here until it stops, the bar over every screen names it and can stop it.
    private func say(_ what: Sounding) {
        var shown = what
        shown.stop = { [weak self] in
            guard let self else { return }
            guard what.kind != .tryout else { return stopSound() }
            silence(only: [what.type])
            answered?(what)
        }
        SoundingNow.shared.begin(shown, by: ObjectIdentifier(self))
    }

    /// The iPhone alarm booked while Sukoon was closed can still be ringing when you open Sukoon: then the bar stops that one too.
    private static let closedBar = "closed"
    private func watchClosed() {
        Task { @MainActor [weak self] in
            for await alarms in AlarmManager.shared.alarmUpdates {
                let id = UserDefaults.standard.string(forKey: "alarm-closed").flatMap(UUID.init)
                guard let id, alarms.contains(where: { $0.id == id && $0.state == .alerting }), var ringing = self?.booked("closed") else {
                    SoundingNow.shared.end(Self.closedBar)
                    continue
                }
                let answer = ringing, type = ringing.type
                ringing.stop = { self?.silence(only: [type]); self?.answered?(answer) }
                SoundingNow.shared.begin(ringing, by: Self.closedBar)
            }
        }
    }

    func silence() {
        stopSound()
        cancel(slot)
    }

    // MARK: ahead of time, for when this app is no longer running

    /// "No readings", booked for `at` and pushed back by every reading.
    func bookNoReadings(at date: Date) {
        let title = "TEST: no readings"
        if Way.notification.on { notify(id: "silent", title: title, at: date) }
        if Way.alarmKit.on { book("silent", title: title, as: .signalLoss, at: date) }
    }

    func cancelAll() {
        stopSound()
        cancel("now")
        cancel("silent")
        for alarm in (try? AlarmManager.shared.alarms) ?? [] { try? AlarmManager.shared.cancel(id: alarm.id) }
    }

    private func cancel(_ slot: String) {
        cancels[slot, default: 0] += 1
        if slot == "closed" { SoundingNow.shared.end(Self.closedBar) }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [slot])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [slot])
        if let old = UserDefaults.standard.string(forKey: "alarm-" + slot).flatMap(UUID.init) {
            try? AlarmManager.shared.stop(id: old) // one that is ringing
            try? AlarmManager.shared.cancel(id: old)
        }
        UserDefaults.standard.removeObject(forKey: "alarm-" + slot)
        UserDefaults.standard.removeObject(forKey: "alarm-\(slot)-what")
    }

    private func notify(id: String, title: String, body: String = "Fake sensor. Not your glucose.", at date: Date?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = date.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { [log] error in
            if let error { DispatchQueue.main.async { log?.add("notification failed", ["why": error.localizedDescription]) } }
        }
    }

    /// Bookings run one after another, and the new alarm is in place before the old one goes: never a moment with none.
    private var booking: Task<Void, Never>?
    private var cancels: [String: Int] = [:] // stopped while its booking was still on the way to iOS: it must not ring after all

    private func book(_ slot: String, title: String, as type: AlarmType, mgDl: Int? = nil, who: String? = nil, at date: Date) {
        let previous = booking, before = cancels[slot, default: 0]
        let background = UIApplication.shared.beginBackgroundTask()
        booking = Task { @MainActor [weak self, log] in
            await previous?.value
            let key = "alarm-" + slot
            let id = UUID()
            do {
                try await Self.schedule(id, title: title, as: type, at: date)
                guard self?.cancels[slot, default: 0] ?? before == before else {
                    try? AlarmManager.shared.cancel(id: id)
                    UIApplication.shared.endBackgroundTask(background)
                    return
                }
                let old = UserDefaults.standard.string(forKey: key).flatMap(UUID.init)
                UserDefaults.standard.set(id.uuidString, forKey: key)
                UserDefaults.standard.set([type.rawValue, mgDl.map { String($0) } ?? "", who ?? ""], forKey: key + "-what")
                if let old {
                    try? AlarmManager.shared.stop(id: old)
                    try? AlarmManager.shared.cancel(id: old)
                }
                if slot == "now" { log?.add("alarmKit booked") }
            } catch {
                log?.add("alarmKit failed", ["slot": slot, "why": String(describing: error)])
            }
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// One second of two-tone beep, made here so no sound file is needed.
    private static let beep: Data = {
        let rate = 22_050
        var samples = Data(capacity: rate * 2)
        for i in 0..<rate {
            let t = Double(i) / Double(rate)
            let on = t.truncatingRemainder(dividingBy: 0.25) < 0.18
            let value = on ? sin(2 * .pi * (t < 0.5 ? 880 : 1175) * t) * 0.9 : 0
            withUnsafeBytes(of: Int16(value * 32_767).littleEndian) { samples.append(contentsOf: $0) }
        }
        var wav = Data()
        func text(_ s: String) { wav.append(contentsOf: s.utf8) }
        func number<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        text("RIFF"); number(UInt32(36 + samples.count)); text("WAVEfmt ")
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1)); number(UInt32(rate)); number(UInt32(rate * 2)); number(UInt16(2)); number(UInt16(16))
        text("data"); number(UInt32(samples.count))
        return wav + samples
    }()
}

/// Android's sound packs: one sound per kind of alarm.
enum SoundPack: String, CaseIterable {
    case astral = "ASTRAL", orbit = "ORBIT", glass = "GLASS", clear = "CLEAR", bells = "BELLS"

    enum Role: String, CaseIterable { case urgent, low, going_low, high, no_readings, reminder }

    static func role(_ type: AlarmType) -> Role {
        switch type {
        case .urgentLow: .urgent
        case .low: .low
        case .goingLow, .fallingFast: .going_low
        case .high, .risingFast: .high
        case .signalLoss: .no_readings
        }
    }

    func name(_ role: Role) -> String {
        guard self == .bells else { return "\(rawValue.lowercased())_\(role.rawValue)" }
        return switch role {
        case .urgent: "sukoon_rise"
        case .low: "sukoon_ripple"
        case .going_low: "sukoon_drift"
        case .high: "sukoon_warm"
        case .no_readings: "sukoon_knock"
        case .reminder: "sukoon_chime"
        }
    }

    static func url(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds") }

    /// The sound you chose for this alarm, or the pack's own.
    static func file(_ type: AlarmType, _ prefs: Prefs) -> URL? {
        prefs.sounds[type.rawValue].flatMap(url) ?? url((SoundPack(rawValue: prefs.soundPack) ?? .astral).name(role(type)))
    }
}

/// How an alarm feels in your hand while Sukoon is open: Android's patterns, as (milliseconds, strength), on and off in turn.
enum Feel: String, CaseIterable {
    case sos = "SOS", pulse = "PULSE", heartbeat = "HEARTBEAT", rising = "RISING", falling = "FALLING", double = "DOUBLE", tap = "TAP", off = "OFF"

    var steps: [(ms: Int, strength: Float)] {
        func buzz(_ all: [Float]) -> [(Int, Float)] { all.enumerated().flatMap { [(220, $1), ($0 == 3 ? 800 : 110, 0)] } }
        func dots(_ rest: Int) -> [(Int, Float)] { [(150, 1), (120, 0), (150, 1), (120, 0), (150, 1), (rest, 0)] }
        let dashes: [(Int, Float)] = [(450, 1), (150, 0), (450, 1), (150, 0), (450, 1), (300, 0)]
        return switch self {
        case .sos: dots(300) + dashes + dots(1000)
        case .pulse: [(600, 0.8), (400, 0)]
        case .heartbeat: [(90, 1), (110, 0), (140, 0.7), (1000, 0)]
        case .rising: buzz([0.25, 0.5, 0.75, 1])
        case .falling: buzz([1, 0.75, 0.5, 0.25])
        case .double: [(400, 0.85), (250, 0), (400, 0.85), (1200, 0)]
        case .tap: [(60, 0.7), (1940, 0)]
        case .off: []
        }
    }

    static func usual(_ type: AlarmType) -> Feel {
        switch type {
        case .urgentLow: .sos
        case .low: .pulse
        case .goingLow: .rising
        case .high: .heartbeat
        case .signalLoss: .tap
        case .fallingFast: .falling
        case .risingFast: .double
        }
    }
    /// What an alarm may be set to: urgent low always vibrates.
    static func choices(_ type: AlarmType) -> [Feel] { type == .urgentLow ? allCases.filter { $0 != .off } : allCases }
    static func of(_ type: AlarmType, _ prefs: Prefs) -> Feel { prefs.haptics[type.rawValue].flatMap(Feel.init) ?? usual(type) }
}

/// Plays a pattern over and over until told to stop. No haptics on this phone, or an error: the sound carries on alone.
final class Feeler {
    private var engine: CHHapticEngine?
    private var player: CHHapticAdvancedPatternPlayer?

    func start(_ feel: Feel, loop: Bool = true) {
        stop()
        let steps = feel.steps
        guard !steps.isEmpty, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        var at = 0.0, events: [CHHapticEvent] = []
        for (ms, strength) in steps {
            let long = Double(ms) / 1000
            if strength > 0 { events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: strength), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)], relativeTime: at, duration: long)) }
            at += long
        }
        do {
            let engine = try CHHapticEngine()
            try engine.start()
            let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: events, parameters: []))
            player.loopEnabled = loop
            player.loopEnd = at
            try player.start(atTime: 0)
            (self.engine, self.player) = (engine, player)
        } catch {}
    }

    func stop() {
        try? player?.stop(atTime: 0)
        engine?.stop()
        (engine, player) = (nil, nil)
    }
}
