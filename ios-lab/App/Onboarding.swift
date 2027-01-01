import SukoonCore
import SwiftUI

/// The first start: Android's steps in Android's order. An account comes right after the role,
/// because for now every reading here arrives through it.
struct Onboarding: View {
    enum Step: Hashable { case role, account, sensor, alarms, permissions, code, ready }

    @EnvironmentObject private var app: AppModel
    @AppStorage("lang") private var lang = ""
    #if DEBUG
    @State private var path: [Step] = ["first-role": [.role], "first-sensor": [.sensor], "first-alarms": [.alarms], "first-code": [.code], "first-ready": [.ready]][Demo.screen] ?? []
    #else
    @State private var path: [Step] = []
    #endif
    @State private var understood = false
    @State private var role = Prefs.Role.wearer
    @State private var followed: String?
    @State private var entering = false
    @State private var asked = false

    private var steps: [Step] {
        [.role, .account] + (role == .follower ? [] : [.sensor, .alarms]) + [.permissions] + (role == .wearer ? [] : [.code]) + [.ready]
    }

    var body: some View {
        NavigationStack(path: $path) {
            welcome.navigationDestination(for: Step.self) { step in
                page(step).navigationBarBackButtonHidden(step == .ready)
            }
        }
        .tint(Look.green)
        .onAppear { Reminders.welcoming = true }.onDisappear { Reminders.welcoming = false }
        .sheet(isPresented: $entering) {
            EnterInviteView { code in
                let before = Set(app.people.map(\.id))
                try await Cloud.shared.redeem(code)
                await app.reload()
                if let new = app.people.first(where: { !before.contains($0.id) }) { app.choose(new); followed = new.name }
                next(.code)
            }
        }
    }

    private func next(_ step: Step) {
        guard let i = steps.firstIndex(of: step), path.last == step else { return }
        var to = i + 1
        if to < steps.count, steps[to] == .account, app.signedIn == true { to += 1 }
        if to < steps.count { path.append(steps[to]) } else { finish() }
    }

    private func finish() {
        Reminders.welcoming = false // first: saving the settings below books the reminders
        app.prefs.role = role
        app.prefs.onboarded = true
    }

    // MARK: pages

    private var welcome: some View {
        VStack(spacing: 14) {
            HStack {
                Spacer()
                LanguageMenu { Text(verbatim: "English · العربية").font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
            }
            Spacer(minLength: 0)
            SukoonMark(size: 76)
            Text(S("app_name")).font(Look.serif(46))
            Text(S("ob_tagline")).font(Look.serif(22))
            Text(S("ob_welcome_body")).font(.subheadline).foregroundStyle(Look.sub)
            Spacer(minLength: 0)
            Button { understood.toggle() } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: understood ? "checkmark.square.fill" : "square").font(.title2).foregroundStyle(Look.green)
                    Text(S("ob_disclaimer")).font(.footnote).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14).background(Look.card, in: .rect(cornerRadius: 18)).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(understood ? .isSelected : [])
            Button(S("ob_get_started")) { path = [.role] }.buttonStyle(BigButton()).disabled(!understood)
        }
        .multilineTextAlignment(.center)
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.paper)
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder private func page(_ step: Step) -> some View {
        switch step {
        case .role:
            stepPage(step, S("ob_role_title"), S("ob_role_body"),
                     button: S(role == .wearer ? "ob_role_continue_wearer" : role == .follower ? "ob_role_continue_follower" : "ob_role_continue_both")) {
                roleCard(.wearer, "ic_sensor", "ob_role_wearer", [S("ob_need_account")],
                         body: t("Your glucose, logbook and insights here.", "سكرك والسجل والتحليلات هنا.", "سكرك وسجلك وتحليلاتك هنا."))
                roleCard(.follower, "ic_eye", "ob_role_follower", [S("ob_need_code"), S("ob_need_account")], body: S("ob_role_follower_body"))
                roleCard(.both, "ic_both", "ob_role_both", [S("ob_need_code"), S("ob_need_account")], body: S("ob_role_both_body"))
            }
        case .account:
            SignInView(first: true).onChange(of: app.signedIn) { if app.signedIn == true { next(.account) } }
        case .sensor:
            stepPage(step, S("sensor_title"), t("For now your A23 reads the sensor, and your readings come here through your account.",
                                                "دلوقتي الـ A23 هو اللي بيقرا السينسور، والقرايات بتوصل هنا عن طريق حسابك.",
                                                "حاليًا يقرأ الـ A23 المستشعر، وتصل القراءات إلى هنا عبر حسابك.")) {
                a23Notice()
                Card {
                    if let last = app.feed.readings.last {
                        Text(t("Your newest reading is here", "آخر قراية وصلت هنا", "وصلت أحدث قراءة")).font(.body.weight(.semibold))
                        Text("\(last.mgDl) \(S("home_unit_mgdl")) · \(time(last.at))").font(.subheadline).foregroundStyle(Look.sub)
                    } else {
                        Text(t("No readings here yet", "مفيش قرايات وصلت لسه", "لا قراءات هنا بعد")).font(.body.weight(.semibold))
                        Text(t("On the A23: You, People, and share with this account.", "على الـ A23: حسابي، الناس، وشارك بنفس الحساب ده.", "على الـ A23: حسابي، الأشخاص، ثم شارك بهذا الحساب."))
                            .font(.subheadline).foregroundStyle(Look.sub)
                    }
                }
            }
        case .alarms:
            stepPage(step, S("ob_alarms_title"), S("ob_alarms_body"), button: S("ob_looks_good")) {
                a23Notice()
                RangeCard()
                Rows(note: onlyOpen) {
                    Row(S("alarm_urgent_title"), S("ob_urgent_always"))
                    Switch(S("alarm_low_title"), sub: S("ob_below", app.prefs.alarms.low), on: $app.prefs.alarms.lowEnabled)
                    Switch(S("alarm_going_low_title"), sub: S("ob_going_low_when"), on: $app.prefs.alarms.goingLowEnabled)
                    Switch(S("alarm_high_title"), sub: S("ob_above", app.prefs.alarms.high), on: $app.prefs.alarms.highEnabled)
                    Switch(S("alarm_signal_title"), sub: S("ob_after_min", app.prefs.alarms.signalLossMinutes), on: $app.prefs.alarms.signalLossEnabled)
                    Switch(S("ob_quiet_title"), sub: S("ob_quiet_body"), on: quiet)
                }
            }
        case .permissions:
            stepPage(step, t("Notifications", "الإشعارات", "الإشعارات"),
                     t("For meal and insulin reminders.", "عشان تذكيرات الأكل والأنسولين.", "لتذكيرات الوجبات والأنسولين."),
                     button: asked ? S("ob_continue") : t("Turn on", "شغّلها", "تفعيل"), action: {
                         if asked { next(step) } else { Task { _ = await Reminders.ask(); asked = true; next(step) } }
                     }) {
                SmallNote(onlyOpen)
                SmallNote(t("The camera and microphone are asked for the first time you use them.", "الكاميرا والمايك هيتطلبوا أول مرة تستخدمهم.", "يُطلب إذن الكاميرا والميكروفون عند أول استخدام."))
            }
        case .code:
            stepPage(step, S("ob_code_title"), S("ob_code_body"), button: S("sharing_enter_code"), action: { entering = true }) {
                Drawing("people")
                SmallNote(onlyOpen)
                Card(title: S("ob_code_no_app")) {
                    Text(S("ob_code_no_app_body")).font(.subheadline).foregroundStyle(Look.sub)
                    ShareLink(item: S("ob_send_app_text")) { Text(S("ob_send_app")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).frame(minHeight: 44) }
                }
                Button(S("ob_later")) { next(step) }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
        case .ready:
            VStack(spacing: 16) {
                Spacer()
                SukoonMark(size: 76)
                Text(followed.map { S("ob_following_title", $0) } ?? S("ob_ready_title")).font(Look.serif(34))
                if role != .follower { a23Notice() }
                Spacer()
                Button(S("ob_go_home")) { finish() }.buttonStyle(BigButton())
            }
            .multilineTextAlignment(.center).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.paper)
        }
    }

    private var onlyOpen: String {
        t("Alarms on this iPhone sound only while Sukoon is open.", "تنبيهات الأيفون ده بترن بس وسكون مفتوح.", "منبّهات هذا الآيفون ترنّ فقط وسكون مفتوح.")
    }

    private var quiet: Binding<Bool> {
        Binding(get: { app.prefs.alarms.quietHighsFrom >= 0 }, set: { on in
            app.prefs.alarms.quietHighsFrom = on ? 23 : -1
            app.prefs.alarms.quietHighsTo = on ? 7 : -1
        })
    }

    private func stepPage<Content: View>(_ step: Step, _ title: String, _ body: String, button: String = S("ob_continue"),
                                         action: (() -> Void)? = nil, @ViewBuilder content: () -> Content) -> some View {
        Page(title: title, bar: false) {
            ProgressView(value: Double((steps.firstIndex(of: step) ?? 0) + 1), total: Double(steps.count)).tint(Look.green)
            SmallNote(body)
            content()
        }
        .safeAreaInset(edge: .bottom) {
            Button(button) { if let action { action() } else { next(step) } }
                .buttonStyle(BigButton()).padding(.horizontal, 20).padding(.vertical, 10).background(Look.paper)
        }
    }

    private func roleCard(_ which: Prefs.Role, _ icon: String, _ title: String, _ needs: [String], body: String) -> some View {
        let on = role == which
        return Button { role = which } label: {
            Card {
                HStack(spacing: 12) {
                    Icon(icon, 26).foregroundStyle(Look.green)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(S(title)).font(.body.weight(.semibold))
                        Text(body).font(.subheadline).foregroundStyle(Look.sub)
                    }
                    Spacer(minLength: 0)
                    if on { Icon("ic_check", 20).foregroundStyle(Look.green) }
                }
                if on {
                    Text(S("ob_you_need")).font(.footnote.weight(.semibold)).foregroundStyle(Look.sub).padding(.top, 8)
                    ForEach(needs, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            .multilineTextAlignment(.leading)
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(on ? Look.green : .clear, lineWidth: 2) }
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
