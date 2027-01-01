import Foundation
import SukoonCore

/// Every setting on this iPhone, in one place. The same ones and the same normal values as Android's SettingsPrefs.
struct Prefs: Codable, Equatable {
    struct Place: Codable, Equatable { var lat: Double, lng: Double, method = PrayerTimes.Method.egypt, name: String? }
    struct Contact: Codable, Equatable, Identifiable { var id = UUID(); var name: String, phone: String }
    enum Role: String, Codable, CaseIterable { case wearer = "WEARER", follower = "FOLLOWER", both = "BOTH" }

    // Alarms
    var alarms = AlarmSettings()
    var soundPack = "ASTRAL"
    /// By alarm: a sound of its own instead of the pack's, and a vibration.
    var sounds: [String: String] = [:]
    var haptics: [String: String] = [:]
    var pausedUntil: Date?
    var afterWorkoutCheck = true
    /// Being tested: a look now and then while Sukoon is closed.
    var closedAlarms = false
    /// The reading on the Lock Screen and in the Dynamic Island.
    var liveActivity = false

    // You
    var role = Role.wearer
    var onboarded = false
    var targetHigh = 180
    var profile = Profile()
    var goal = GoalSettings()
    var supplements = ""
    var contacts: [Contact] = []
    var followedPhones: [String: String] = [:]
    var parentPin: String?
    var insulin = InsulinAction()
    /// Beta: suggested rapid doses. Off until you switch it on.
    var dose = DoseSettings()
    var afterWorkoutCut = 50
    /// Since when every meal and dose is logged on this iPhone. Nothing is learned from before.
    var learnFrom: Date?
    /// Finger-prick calibration, for a sensor connected to this iPhone.
    var calibrate = false

    // Reminders
    var doseCheckIns = true
    var mealReminder = true
    var morningOn = false, morningMinute = 8 * 60
    var basalOn = false, basalMinute = 22 * 60
    var checks = CheckSettings()

    // Supplies and the clinic
    var stock: [String: Stock] = [:]
    var pickup = Pickup()
    var labs: [LabResult] = []
    var visit: Date?
    var questions: [String] = []

    // Today: what's switched on for a while
    var workoutStart: Date?, workoutUntil: Date?
    /// After a smaller meal than its insulin: the low alarm at 90 until this.
    var mealWatchStart: Date?, mealWatchUntil: Date?
    var fasting = FastingSettings()
    var place: Place?
    var sickSince: Date?

    // Now
    var homeStats = ["KCAL", "CARBS", "RAPID", "TIR"]
    var nowLayout: String?
    var insightsAcknowledged = false
    /// A name for each thing said once and closed ("getting started", "extras").
    var seen: Set<String> = []

    // MARK: keeping it

    private static let key = "prefs"
    private typealias Bag = [String: Any]

    /// Saved values over the normal ones. A setting a newer version added gets its normal value, and one that can't be read is dropped alone.
    static func load(_ defaults: UserDefaults = .standard) -> Prefs {
        guard let data = defaults.data(forKey: key), let saved = try? JSONSerialization.jsonObject(with: data) as? Bag else { return old(defaults) }
        return read(saved)
    }

    static func read(_ saved: [String: Any]) -> Prefs {
        func decode(_ bag: Bag) -> Prefs? { (try? JSONSerialization.data(withJSONObject: bag)).flatMap { try? JSONDecoder().decode(Prefs.self, from: $0) } }
        let normal = (try? JSONEncoder().encode(Prefs())).flatMap { try? JSONSerialization.jsonObject(with: $0) as? Bag } ?? [:]
        func over(_ base: Bag, _ new: Bag) -> Bag { base.merging(new) { a, b in if let a = a as? Bag, let b = b as? Bag { over(a, b) } else { b } } }
        let all = over(normal, saved)
        if let whole = decode(all) { return whole }
        var good = normal
        for (name, value) in all {
            var next = good
            next[name] = value
            if decode(next) != nil { good = next }
        }
        return decode(good) ?? Prefs()
    }

    func save(_ defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }

    /// The six switches of 0.22 carry over.
    private static func old(_ d: UserDefaults) -> Prefs {
        var p = Prefs()
        func on(_ key: String, _ to: WritableKeyPath<AlarmSettings, Bool>) { if let v = d.object(forKey: key) as? Bool { p.alarms[keyPath: to] = v } }
        on("alarmLow", \.lowEnabled)
        on("alarmGoingLow", \.goingLowEnabled)
        on("alarmNoReadings", \.signalLossEnabled)
        on("alarmHigh", \.highEnabled)
        on("alarmFastFall", \.fastFallEnabled)
        on("alarmFastRise", \.fastRiseEnabled)
        return p
    }
}

/// Your own Gemini key, in the Keychain and nowhere else.
enum GeminiKey {
    static var value: String {
        get {
            #if DEBUG
            if Demo.on { return "demo" }
            #endif
            return Keychain.read("gemini").flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        set {
            let key = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            Keychain.write("gemini", key.isEmpty ? nil : Data(key.utf8))
        }
    }
}
