import SukoonCore
import SwiftUI

/// Sets, changes or removes the parent PIN.
struct LockView: View {
    @EnvironmentObject private var app: AppModel
    @State private var operation: PINOperation?

    var body: some View {
        Page(title: S("lock_title"), bar: false) {
            Rows {
                IconRow(icon: "ic_lock", title: S("lock_title"), sub: S(app.prefs.parentPin == nil ? "lock_off_body" : "lock_on_body")) {}
                if app.prefs.parentPin == nil {
                    action(S("lock_set"), .set)
                } else {
                    action(S("apps_change"), .change)
                    action(S("lock_remove"), .remove)
                }
            }
        }
        .sheet(item: $operation) { mode in
            ParentPINSheet(mode: mode, marker: app.prefs.parentPin)
        }
    }

    private func action(_ title: String, _ next: PINOperation) -> some View {
        Button { operation = next } label: {
            Row(title: title) {
                Icon("ic_chevron", 18).scaleEffect(x: arabic ? -1 : 1)
            }
            .foregroundStyle(next == .remove ? Look.red : Look.green)
        }
        .buttonStyle(.plain)
    }
}

/// Shows protected settings after the parent has entered their PIN.
struct Locked<Content: View>: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var lock = ParentLock.shared
    @State private var asking = false
    let title: String?
    @ViewBuilder let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        Group {
            if app.locked {
                if let title {
                    Page(title: title, bar: false) { prompt }
                } else {
                    prompt
                }
            } else {
                content
            }
        }
        .sheet(isPresented: $asking) {
            ParentPINSheet(mode: .unlock, marker: app.prefs.parentPin)
        }
    }

    private var prompt: some View {
        Rows {
            Button { asking = true } label: {
                IconRow(icon: "ic_lock", title: S("lock_locked")) {
                    Text(S("lock_unlock")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

extension AppModel {
    /// A parent's PIN is set, applies (it is for children: never from 18), and hasn't been typed in the last five minutes.
    var locked: Bool {
        guard let pin = prefs.parentPin, SukoonCore.ParentLock.appliesTo(prefs.profile.ageYears) else { return false }
        return !ParentLock.shared.allows(pin, user: me)
    }
}

/// The operation requested when opening a PIN sheet.
private enum PINOperation: String, Identifiable {
    case set, change, remove, unlock

    var id: Self { self }
}

/// A masked numeric sheet for entering and confirming a parent PIN.
private struct ParentPINSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lock = ParentLock.shared
    @State private var pin = ""
    @State private var again = ""
    @State private var verifiedUntil: ContinuousClock.Instant?
    @State private var problem: String?
    @State private var failures = 0
    let mode: PINOperation
    let marker: String?

    private var setting: Bool { mode == .set || verifiedUntil != nil }
    private var title: String { S(setting ? "lock_set_title" : "lock_enter_title") }
    private var instruction: String {
        if !setting { return S("lock_enter_body") }
        return t(
            "Use 4 to 8 digits. You'll need the PIN to change alarms and your range.",
            "اختار من ٤ لـ٨ أرقام. هتحتاج الرقم عشان تغيّر التنبيهات والمدى.",
            "استخدم من ٤ إلى ٨ أرقام. ستحتاج إلى الرمز لتغيير التنبيهات ونطاقك."
        )
    }

    var body: some View {
        Sheet(title: title) {
            SmallNote(instruction)
            Rows {
                pinField(S("lock_pin"), text: $pin)
                if setting { pinField(S("lock_pin_again"), text: $again) }
            }
            if let message { Notice(message, fill: Look.notice, ink: Look.noticeInk) }
            Button(S(setting ? "lock_set" : "lock_unlock"), action: submit)
                .buttonStyle(BigButton())
                .disabled(!ParentLock.valid(pin) || (setting && !ParentLock.valid(again)) || (!setting && lock.waiting))
        }
        .presentationDetents([.large])
        .sensoryFeedback(.error, trigger: failures)
    }

    private var message: String? {
        if !setting, lock.waiting {
            return t("Wait a minute and try again.", "استنى دقيقة وجرّب تاني.", "انتظر دقيقة وحاول مرة أخرى.")
        }
        return problem
    }

    private func pinField(_ label: String, text: Binding<String>) -> some View {
        let digits = Binding(get: { text.wrappedValue }, set: { text.wrappedValue = ParentLock.digits($0) })
        return SecureField(label, text: digits)
            .keyboardType(.numberPad).privacySensitive()
            .padding(.horizontal, 16).frame(minHeight: 52)
    }

    private func submit() {
        guard marker == app.prefs.parentPin else {
            fail(t("The parent lock changed. Open it again.", "قفل الأهل اتغيّر. افتحه تاني.", "تغيّر قفل الوالدين. افتحه مرة أخرى."))
            return
        }
        if setting {
            save()
            return
        }
        guard let marker else { return }
        switch lock.check(pin, marker: marker) {
        case .correct:
            problem = nil
            pin = ""
            switch mode {
            case .unlock:
                lock.grant(marker, user: app.me)
                dismiss()
            case .change:
                verifiedUntil = ContinuousClock().now.advanced(by: .seconds(300))
            case .remove:
                guard ParentLock.remove(marker) else { saveFailed(); return }
                app.prefs.parentPin = nil
                lock.revoke()
                dismiss()
            case .set:
                break
            }
        case .wrong:
            pin = ""
            fail(S("lock_wrong"))
        case .waiting:
            pin = ""
            problem = nil
        case .unreadable:
            pin = ""
            fail(t("Couldn't read the parent PIN.", "معرفناش نقرا الرقم بتاع قفل الأهل.", "تعذّرت قراءة رمز قفل الوالدين."))
        }
    }

    private func save() {
        if let verifiedUntil, verifiedUntil <= ContinuousClock().now {
            self.verifiedUntil = nil
            pin = ""
            again = ""
            fail(t("Enter the current PIN again.", "اكتب الرقم الحالي تاني.", "أدخل الرمز الحالي مرة أخرى."))
            return
        }
        guard pin == again else {
            fail(t("The PINs don't match.", "الرقمين مش زي بعض.", "الرمزان غير متطابقين."))
            return
        }
        guard let saved = ParentLock.store(pin, replacing: marker) else { saveFailed(); return }
        app.prefs.parentPin = saved
        lock.revoke()
        dismiss()
    }

    private func saveFailed() {
        fail(t("Couldn't save the parent lock.", "معرفناش نحفظ قفل الأهل.", "تعذّر حفظ قفل الوالدين."))
    }

    private func fail(_ text: String) {
        problem = text
        failures += 1
    }
}

/// Keeps the PIN in the Keychain and shares retries and unlock time across settings screens.
@MainActor
private final class ParentLock: ObservableObject {
    static let shared = ParentLock()

    /// The result of checking a PIN against the current lock.
    enum Check { case correct, wrong, waiting, unreadable }

    /// An in-memory unlock for one account and one PIN.
    private struct Access {
        let marker: String
        let user: UUID?
        let until: ContinuousClock.Instant
    }

    @Published private var access: Access?
    @Published private(set) var waiting = false
    private let clock = ContinuousClock()
    private var retryAt: ContinuousClock.Instant?
    private var attempts = 0
    private var expiry: Task<Void, Never>?
    private var retry: Task<Void, Never>?

    func allows(_ marker: String, user: UUID?) -> Bool {
        guard let access else { return false }
        return access.marker == marker && access.user == user && clock.now < access.until
    }

    func grant(_ marker: String, user: UUID?) {
        revoke()
        let until = clock.now.advanced(by: .seconds(300))
        access = Access(marker: marker, user: user, until: until)
        expiry = Task { [weak self, clock] in
            do { try await clock.sleep(until: until) } catch { return }
            self?.access = nil
        }
    }

    func revoke() {
        expiry?.cancel()
        expiry = nil
        access = nil
    }

    func check(_ pin: String, marker: String) -> Check {
        if let retryAt, clock.now < retryAt { return .waiting }
        if retryAt != nil { resetTries() }
        guard let key = Self.key(marker), let stored = Keychain.read(key) else { return .unreadable }
        if stored == Data(pin.utf8) {
            resetTries()
            return .correct
        }
        attempts += 1
        if attempts < 5 { return .wrong }
        let until = clock.now.advanced(by: .seconds(60))
        retryAt = until
        waiting = true
        retry = Task { [weak self, clock] in
            do { try await clock.sleep(until: until) } catch { return }
            self?.resetTries()
        }
        return .waiting
    }

    private func resetTries() {
        retry?.cancel()
        retry = nil
        retryAt = nil
        attempts = 0
        waiting = false
    }

    static func digits(_ text: String) -> String {
        text.compactMap { character -> String? in
            guard let digit = character.wholeNumberValue, character.isNumber, (0...9).contains(digit) else { return nil }
            return String(digit)
        }.prefix(8).joined()
    }

    static func valid(_ pin: String) -> Bool {
        (4...8).contains(pin.count) && pin == digits(pin)
    }

    static func store(_ pin: String, replacing marker: String?) -> String? {
        guard valid(pin) else { return nil }
        let id = marker ?? UUID().uuidString
        guard let key = key(id) else { return nil }
        let data = Data(pin.utf8)
        Keychain.write(key, data)
        return Keychain.read(key) == data ? id : nil
    }

    static func remove(_ marker: String) -> Bool {
        guard let key = key(marker) else { return false }
        Keychain.write(key, nil)
        return Keychain.read(key) == nil
    }

    private static func key(_ marker: String) -> String? {
        guard UUID(uuidString: marker) != nil else { return nil }
        return "parent-pin.\(marker)"
    }
}
