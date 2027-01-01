import SukoonCore
import SwiftUI

/// The profile, settings and testing links on the You tab.
struct YouView: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("theme") private var colour = Theme.sage.rawValue
    @AppStorage("lang") private var language = ""
    @State private var accountName: (user: UUID, name: String)?
    @State private var nameFailed = false
    @State private var renewal = false
    @State private var lab = false

    private var wears: Bool { app.prefs.role != .follower }
    private var profileName: String {
        let ownName = app.people.first(where: \.own)?.name
        let loaded = accountName?.user == app.me ? accountName?.name : nil
        let name = (loaded ?? ownName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? S("home_nav_you") : name
    }

    var body: some View {
        Page(title: S("home_nav_you")) {
            profile
            if nameFailed {
                SmallNote(t("Couldn't load your name.", "معرفناش نجيب اسمك.", "تعذّر تحميل اسمك."))
            }
            if let ends = signatureEnds(), (0...259_200).contains(ends.timeIntervalSince(app.now)) {
                renewalNotice(ends)
            }
            grid
            if !wears { wearToo }
            sources
            testing
        }
        .clearClock()
        .task(id: app.path.isEmpty ? app.me : nil) { await loadName() }
        .sheet(isPresented: $renewal) {
            Sheet(title: S("you_fix")) {
                Notice(t("Open SideStore and tap Refresh All.", "افتح SideStore ودوس Refresh All.", "افتح SideStore واضغط Refresh All."))
            }
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $lab) {
            LabView { lab = false }.environment(\.layoutDirection, .leftToRight)
        }
    }

    private var profile: some View {
        NavigationLink(value: Place.profile) {
            Card {
                HStack(spacing: 12) {
                    Text(profileName.prefix(1).uppercased())
                        .font(Look.serif(24)).foregroundStyle(Look.green)
                        .frame(width: 48, height: 48).background(Look.mist, in: .circle)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(profileName).font(.body.weight(.semibold))
                        if wears, app.source == .cloud, app.person?.own == true, !app.feed.readings.isEmpty {
                            Tag(S("you_wears"))
                        }
                    }
                    Spacer(minLength: 0)
                    arrow
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func loadName() async {
        guard app.path.isEmpty else { return }
        nameFailed = false
        guard app.signedIn == true, let user = app.me else { return }
        #if DEBUG
        if Demo.on { return }
        #endif
        do {
            let name = try await Cloud.shared.myName()
            guard !Task.isCancelled, app.me == user else { return }
            accountName = (user, name)
        } catch {
            if !Task.isCancelled, app.me == user { nameFailed = true }
        }
    }

    private func renewalNotice(_ ends: Date) -> some View {
        let date = day(ends)
        let title = t("Renew Sukoon by \(date)", "جدّد سكون قبل \(date)", "جدّد سكون بحلول \(date)")
        return Button { renewal = true } label: {
            HStack(spacing: 10) {
                Icon("ic_clock", 18)
                Text(S("you_needs_one", title.lowercased(with: .current)))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(S("you_fix")).fontWeight(.bold)
            }
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.leading)
            .foregroundStyle(Look.noticeInk)
            .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 52)
            .background(Look.notice, in: .rect(cornerRadius: 18))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
            ForEach(tiles, id: \.place) { tile in
                NavigationLink(value: tile.place) { tile.zooms(to: tile.place) }
                    .buttonStyle(Pressed())
            }
        }
    }

    private var tiles: [YouTile] {
        let alarms = YouTile(.alarms, "ic_bell", 0xB04A42, S("you_alarms"), alarmSummary)
        let people = YouTile(.people, "ic_people", 0x3A6E93, S("you_people"), peopleSummary)
        let appearance = YouTile(.appearance, "ic_contrast", 0x56687A, S("you_appearance"), appearanceSummary)
        let help = YouTile(.help, "ic_help", 0x5E6B64, S("you_help"), S("you_help_summary"))
        guard wears else { return [people, alarms, appearance, help] }

        let action = app.prefs.insulin.sanitized()
        let insulin = S("you_insulin_summary", action.peakMinutes, amount(Double(action.durationMinutes) / 60))
        return [
            YouTile(.sensor, "ic_sensor", 0x3E7A63, S("you_sensor"), sensorSummary),
            alarms,
            people,
            YouTile(.insulin, "ic_insulin", 0x675CA6, S("you_insulin"), insulin),
            YouTile(.reminders, "ic_clock", 0x9A4F3A, S("you_reminders"), remindersSummary),
            YouTile(.meter, "ic_drop", 0xA23F55, S("meter_title"), S("meter_none")),
            YouTile(.supplies, "ic_box", 0x8A6A2E, S("you_supplies"), S("supply_summary_none")),
            YouTile(.clinic, "ic_clinic", 0xA44C78, S("you_clinic"), clinicSummary),
            YouTile(.goals, "ic_walk", 0x4A7D3A, S("you_fitness"), fitnessSummary),
            YouTile(.apps, "ic_link", 0x237A85, S("you_apps"), S("you_apps_summary")),
            YouTile(.backup, "ic_doc", 0x6F5F4E, S("you_reports"), S("you_reports_summary")),
            appearance,
            help,
            YouTile(.guide(""), "ic_book", 0xA65A2A, S("help_title"), S("you_guide_summary")),
        ]
    }

    private var sensorSummary: String {
        if app.source.isMadeUp { return S("you_sensor_demo") }
        if app.offline { return t("Couldn't get readings", "معرفناش نجيب القرايات", "تعذّر جلب القراءات") }
        guard app.person?.own == true, !app.feed.readings.isEmpty else { return S("you_sensor_none") }
        return t("On the A23", "على الـ A23", "على الـ A23")
    }

    private var alarmSummary: String {
        if app.source.isMadeUp {
            return t("Off in demo", "مقفولة في التجربة", "متوقفة في الوضع التجريبي")
        }
        let s = app.settings
        let on = 1 + [s.lowEnabled, s.goingLowEnabled, s.highEnabled, s.signalLossEnabled].filter { $0 }.count
        return S("you_alarms_on", on)
    }

    private var peopleSummary: String {
        let names = wears ? app.prefs.contacts.map(\.name) : app.people.filter { !$0.own }.map(\.name)
        let shown = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !shown.isEmpty { return shown.prefix(2).joined(separator: arabic ? "، " : ", ") }
        if wears { return S("you_people_none") }
        return t("No one followed yet", "مفيش حد بتتابعه لسه", "لا تتابع أحدًا بعد")
    }

    private var remindersSummary: String {
        var parts: [String] = []
        if app.prefs.mealReminder { parts.append(S("you_reminders_meals")) }
        if app.prefs.morningOn { parts.append(t("Morning", "الصبح", "الصباح")) }
        if app.prefs.basalOn { parts.append(S("reminder_basal_section")) }
        return parts.isEmpty ? S("you_reminders_off") : parts.joined(separator: " · ")
    }

    private var clinicSummary: String {
        guard let visit = app.prefs.visit, visit >= Calendar.current.startOfDay(for: app.now) else {
            return S("clinic_summary_none")
        }
        return S("clinic_summary_visit", day(visit))
    }

    private var fitnessSummary: String {
        let goal = app.prefs.goal
        let name: String
        switch goal.kind {
        case .none: return S("you_fitness_none")
        case .maintain: name = t("Maintain", "تثبيت الوزن", "الحفاظ على الوزن")
        case .bulk: name = t("Lean bulk", "زيادة عضل", "زيادة الكتلة العضلية")
        case .cut: name = t("Fat loss", "تنزيل دهون", "خفض الدهون")
        }
        guard let kcal = Goals.targets(app.prefs.profile, goal)?.kcal else { return name }
        return S("you_fitness_summary", name, grouped(Double(kcal)))
    }

    private var appearanceSummary: String {
        let theme = (Theme(rawValue: colour) ?? .sage).name
        let words = language.isEmpty ? S("you_language_auto") : t("English", "عربي مصري", "العربية الفصحى")
        return [S("theme_auto"), theme, words].joined(separator: " · ")
    }

    private var wearToo: some View {
        Button {
            app.prefs.role = .both
            app.path.append(.sensor)
        } label: {
            Card {
                Text(S("you_follower_note")).font(.footnote).foregroundStyle(Look.sub)
                Text(S("you_wear_too")).font(.body.weight(.semibold)).foregroundStyle(Look.green).padding(.top, 4)
            }
        }
        .buttonStyle(.plain)
    }

    private var sources: some View {
        Rows(title: t("Where readings come from", "القرايات جاية منين", "مصدر القراءات"), note: t("Sample data is made up. It never sounds a real alarm.", "البيانات التجريبية مش حقيقية، وعمرها ما بترن.", "البيانات التجريبية غير حقيقية، ولا تُطلق منبّهًا فعليًا أبدًا.")) {
            Row(t("Sensor on this iPhone", "سينسور على الأيفون ده", "مستشعر على هذا الآيفون"), t("Not yet", "لسه", "ليس بعد"))
            from(.cloud, t("My readings from the A23", "قراياتي من الـ A23", "قراءاتي من الـ A23"))
            from(.sample, t("Sample data", "بيانات تجريبية", "بيانات تجريبية"))
            if app.offline, app.source == .cloud {
                Row(title: t("Couldn't get readings from the A23.", "معرفناش نجيب القرايات من الـ A23.", "تعذّر جلب القراءات من الـ A23.")) {
                    Icon("ic_sync", 18)
                }
            }
        }
    }

    private var testing: some View {
        Rows(title: t("For testing", "للتجربة", "للاختبار"), note: t("The alarm lab uses the fake sensor on your laptop.", "معمل المنبّهات بيشتغل بسينسور وهمي على اللابتوب.", "يستخدم مختبر المنبّهات المستشعر الوهمي على حاسوبك.")) {
            Button { lab = true } label: {
                Row(title: t("Alarm lab", "معمل المنبّهات", "مختبر المنبّهات")) { arrow }
            }
            .buttonStyle(.plain)
            link(.sensorTest, t("Sensor test", "تجربة السينسور", "اختبار المستشعر"))
            link(.log, t("Connection log", "سجل الاتصال", "سجل الاتصال"))
        }
    }

    private var arrow: some View {
        Icon("ic_chevron", 18).foregroundStyle(Look.sub).scaleEffect(x: arabic ? -1 : 1)
    }

    private func link(_ place: Place, _ title: String) -> some View {
        NavigationLink(value: place) { Row(title: title) { arrow } }.buttonStyle(.plain)
    }

    private func from(_ source: Source, _ title: String) -> some View {
        Button { app.use(source) } label: {
            Row(title: title) {
                if app.source == source { Icon("ic_check", 20).foregroundStyle(Look.green) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(app.source == source ? .isSelected : [])
    }

}

/// A settings link with a section colour and its current status.
private struct YouTile: View {
    let place: Place
    let icon: String
    let hue: Int
    let title: String
    let status: String

    init(_ place: Place, _ icon: String, _ hue: Int, _ title: String, _ status: String) {
        self.place = place
        self.icon = icon
        self.hue = hue
        self.title = title
        self.status = status
    }

    var body: some View {
        let tint = Look.tint(hue)
        Card {
            Icon(icon, 20).foregroundStyle(tint)
                .frame(width: 36, height: 36).background(tint.opacity(0.13), in: .rect(cornerRadius: 11))
                .padding(.bottom, 9)
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(status).font(.footnote).foregroundStyle(Look.sub).lineLimit(1)
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(status)
    }
}

