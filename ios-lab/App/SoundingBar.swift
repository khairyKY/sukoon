import Combine
import SukoonCore
import SwiftUI

/// An alarm that is making noise right now, and how to stop it.
struct Sounding: Identifiable {
    enum Kind { case real, lab, tryout }
    let id = UUID()
    let type: AlarmType
    var mgDl: Int?
    var who: String?
    var kind = Kind.real
    var stop: @MainActor () -> Void = {}
}

/// The one record of what sounds: the app's own alarms, the alarm lab's, and an iPhone alarm still ringing from when Sukoon was closed.
/// Used on the main thread only.
final class SoundingNow: ObservableObject {
    static let shared = SoundingNow()
    @Published private(set) var all: [AnyHashable: Sounding] = [:]
    /// The red screen for an urgent low is really in front, with its own buttons. An open sheet can keep it from coming up.
    @Published var urgentScreen = false

    /// A real one before a test, then the more urgent.
    static func first(_ all: [AnyHashable: Sounding]) -> Sounding? {
        all.values.max { ($0.kind == .real ? 10 : 0) + $0.type.soundRank < ($1.kind == .real ? 10 : 0) + $1.type.soundRank }
    }
    func begin(_ what: Sounding, by owner: AnyHashable) { all[owner] = what }
    func end(_ owner: AnyHashable) { if all[owner] != nil { all[owner] = nil } }
}

/// Names the alarm and stops it. In a small window of its own, so it lies over every tab, page and sheet, and touches beside it go through.
@MainActor
final class SoundingWindow {
    static let shared = SoundingWindow()
    private var window: UIWindow?
    private var shown: UUID?
    private var watching: Set<AnyCancellable> = []

    func start() {
        guard watching.isEmpty else { return }
        let now = SoundingNow.shared
        now.$all.combineLatest(now.$urgentScreen).receive(on: RunLoop.main).sink { [weak self] all, urgent in
            MainActor.assumeIsolated { self?.show(SoundingNow.first(all), urgent) }
        }.store(in: &watching)
        // An alarm can start before the first window is there.
        NotificationCenter.default.publisher(for: UIScene.didActivateNotification).receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.show(SoundingNow.first(now.all), now.urgentScreen) }
        }.store(in: &watching)
    }

    private func show(_ what: Sounding?, _ urgentScreen: Bool) {
        guard let what, !(urgentScreen && what.kind == .real && what.who == nil && what.type == .urgentLow) else {
            window?.isHidden = true
            window = nil
            shown = nil
            return
        }
        guard shown != what.id, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState != .background }),
              let main = scene.windows.first(where: { $0 !== window }) else { return }
        let host = UIHostingController(rootView: SoundingBar(what: what).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight))
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        let width = main.bounds.width - 20
        let height = min(host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height, main.bounds.height * 0.7)
        let bar = UIWindow(windowScene: scene)
        bar.frame = CGRect(x: 10, y: main.safeAreaInsets.top + 2, width: width, height: height)
        bar.windowLevel = .alert + 1
        bar.backgroundColor = .clear
        bar.overrideUserInterfaceStyle = main.overrideUserInterfaceStyle
        bar.rootViewController = host
        bar.isHidden = false // there at once: no fade before you can stop it
        window?.isHidden = true
        window = bar
        shown = what.id
        UIAccessibility.post(notification: .screenChanged, argument: host.view)
    }
}

struct SoundingBar: View {
    let what: Sounding
    @ObservedObject private var app = AppModel.shared

    private var low: Bool { what.type.soundRank > 0 }
    private var high: Bool { [.high, .risingFast].contains(what.type) }
    private var ink: Color { low ? Look.red : high ? Look.noticeInk : Look.ink }
    private var title: String {
        if what.kind == .tryout { return t("Trying a sound", "بنجرّب صوت", "تجربة صوت") }
        let name = [what.who, what.type.alarmTitle].compactMap { $0 }.joined(separator: ": ")
        return what.kind == .lab ? "TEST: " + name : name
    }
    private var minutes: Int { app.snoozeMinutes(what.type, own: what.who == nil) }
    private var button: String {
        what.kind != .real ? t("Stop", "وقّفه", "إيقاف") : what.type.once ? S("alarm_action_ok") : S("home_btn_snooze_for", choiceLength(minutes))
    }
    private var comesBack: String? {
        guard what.kind == .real else { return nil }
        return what.type.once
            ? t("Comes back only if it starts again.", "مش هيرجع غير لو حصل تاني.", "لن يعود إلا إذا بدأ من جديد.")
            : t("Comes back in \(choiceLength(minutes)) if it's still like this and Sukoon is open.", "هيرجع بعد \(choiceLength(minutes)) لو لسه كده وسكون مفتوح.", "سيعود بعد \(choiceLength(minutes)) إذا استمر ذلك وكان سكون مفتوحًا.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: low ? "arrowtriangle.down.fill" : high ? "arrowtriangle.up.fill" : "bell.fill").font(.subheadline).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title).font(.headline)
                        if let mgDl = what.mgDl, what.type != .signalLoss { Text(verbatim: "\(mgDl)").font(Look.figure(24)) }
                    }
                    if let comesBack { Text(comesBack).font(.subheadline).foregroundStyle(Look.ink) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink).accessibilityElement(children: .combine)
            Button(button) { what.stop() }
                .buttonStyle(BigButton(fill: low ? Look.redFill : Look.greenFill, height: 50))
                .accessibilityLabel("\(button). \(title)").accessibilityIdentifier("stop-alarm")
        }
        .padding(14).fixedSize(horizontal: false, vertical: true)
        .background(low ? Look.lowCard : high ? Look.notice : Look.card, in: .rect(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(ink.opacity(0.35)) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}
