import ActivityKit
import AlarmKit
import AVFAudio
import SukoonCore
import SwiftUI
import UserNotifications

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

    /// `logs`: only the alarm lab writes down what rang. The app itself keeps no such file.
    init(logs: Bool = true) {
        log = logs ? LabLog.shared : nil
        if logs { watchAlarmKit() }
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
    func tryAlarmKit(_ tone: Tone, _ setting: String, at date: Date) async throws {
        guard try await AlarmManager.shared.requestAuthorization() == .authorized else { throw CocoaError(.userCancelled) }
        let id = UUID()
        try await Self.schedule(id, title: "TEST: not a real low", at: date, tone: tone)
        log?.add("alarmKit try booked", ["id": id.uuidString.prefix(4), "tone": tone.rawValue, "with": setting, "mediaVolume": Double(AVAudioSession.sharedInstance().outputVolume)])
    }

    private static func schedule(_ id: UUID, title: String, at date: Date, tone: Tone = .sukoon) async throws {
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title))
        let attributes = AlarmAttributes<NoData>(presentation: AlarmPresentation(alert: alert), metadata: nil, tintColor: .red)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: .alarm(schedule: .fixed(date), attributes: attributes, sound: tone.sound))
    }

    // MARK: now

    /// The app's own sound, while it is open. No notification and no AlarmKit: those are only tested in the lab so far.
    /// False if it couldn't start, so it is tried again instead of counting as heard.
    func ring(_ type: AlarmType) -> Bool { play(type) }

    /// Four seconds of the same sound, at the lowest rank: a real alarm takes over at once, and is never cut off by the end of the test.
    func test() async {
        guard playing == nil, play(.high) else { return }
        let mine = player
        try? await Task.sleep(for: .seconds(4))
        if player === mine { stopSound() }
    }

    func sound(_ alert: SukoonCore.Alert) {
        let title = "TEST: \(alert.type.rawValue), \(alert.mgDl)"
        log?.add("alarm", ["alarm": alert.type.rawValue, "mgdl": alert.mgDl])
        if Way.sound.on { play(alert.type) }
        if Way.notification.on { notify(id: "now", title: title, at: nil) }
        // Booked a few seconds ahead: AlarmKit only takes a time that is still to come.
        if Way.alarmKit.on, alert.type.loud { book("now", title: title, at: Date().addingTimeInterval(5)) }
    }

    @discardableResult
    private func play(_ type: AlarmType) -> Bool {
        if let playing, playing.soundRank > type.soundRank { log?.add("sound waited", ["alarm": type.rawValue]); return true }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.beep)
            player.numberOfLoops = -1
            player.volume = 1
            let started = player.play()
            self.player = player
            playing = type
            stopTimer?.invalidate()
            stopTimer = .scheduledTimer(withTimeInterval: type.soundSeconds, repeats: false) { [weak self] _ in self?.stopSound() }
            // "play() said yes" isn't sound: look a second later at whether it is really moving.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.player === player else { return }
                let running = player.isPlaying && player.currentTime > 0
                log?.add(running ? "sound running" : "sound NOT running", [
                    "alarm": type.rawValue, "started": started, "volume": Double(session.outputVolume),
                    "route": session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ","),
                ])
            }
            return started
        } catch {
            log?.add("sound failed", ["alarm": type.rawValue, "why": (error as NSError).description])
            return false
        }
    }

    private func stopSound() {
        stopTimer?.invalidate()
        player?.stop()
        player = nil
        playing = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func silence() {
        stopSound()
        cancel("now")
    }

    // MARK: ahead of time, for when this app is no longer running

    /// "No readings", booked for `at` and pushed back by every reading.
    func bookNoReadings(at date: Date) {
        let title = "TEST: no readings"
        if Way.notification.on { notify(id: "silent", title: title, at: date) }
        if Way.alarmKit.on { book("silent", title: title, at: date) }
    }

    func cancelAll() {
        stopSound()
        cancel("now")
        cancel("silent")
        for alarm in (try? AlarmManager.shared.alarms) ?? [] { try? AlarmManager.shared.cancel(id: alarm.id) }
    }

    private func cancel(_ slot: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [slot])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [slot])
        if let old = UserDefaults.standard.string(forKey: "alarm-" + slot).flatMap(UUID.init) { try? AlarmManager.shared.cancel(id: old) }
        UserDefaults.standard.removeObject(forKey: "alarm-" + slot)
    }

    private func notify(id: String, title: String, at date: Date?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "Fake sensor. Not your glucose."
        content.sound = .default
        let trigger = date.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { [log] error in
            if let error { DispatchQueue.main.async { log?.add("notification failed", ["why": error.localizedDescription]) } }
        }
    }

    /// Bookings run one after another, and the new alarm is in place before the old one goes: never a moment with none.
    private var booking: Task<Void, Never>?

    private func book(_ slot: String, title: String, at date: Date) {
        let previous = booking
        let background = UIApplication.shared.beginBackgroundTask()
        booking = Task { @MainActor [log] in
            await previous?.value
            let key = "alarm-" + slot
            let id = UUID()
            do {
                try await Self.schedule(id, title: title, at: date)
                let old = UserDefaults.standard.string(forKey: key).flatMap(UUID.init)
                UserDefaults.standard.set(id.uuidString, forKey: key)
                if let old { try? AlarmManager.shared.cancel(id: old) }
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
