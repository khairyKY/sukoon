import CoreBluetooth
import Foundation
import SukoonCore
import SwiftUI
import UIKit
import UserNotifications

/// Help and about under You.
struct HelpView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var notifications: UNAuthorizationStatus?
    @State private var renewal: Date?
    @State private var checkedRenewal = false
    @State private var settingsFailed = false
    @State private var detail: HelpDetail?

    var body: some View {
        Page(title: title, bar: false) {
            setup
            GuideGettingStarted(steps: GuideSetupStep.iPhone, eyebrow: S("start_eyebrow"))
            finishSetup
            updates
            about
            SmallNote(versionAndSafety)
        }
        .sheet(item: $detail, content: detailSheet)
        .task(id: phase) {
            guard phase == .active else { return }
            renewal = Self.readRenewal()
            checkedRenewal = true
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if !Task.isCancelled { notifications = settings.authorizationStatus }
        }
    }

    private var title: String {
        t("Help & about", "المساعدة وعن الأبلكيشن", "المساعدة وحول التطبيق")
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rows(title: t("Setup", "الإعداد", "الإعداد")) {
                Button(action: openSettings) {
                    IconRow(icon: "ic_bell", title: t("Notifications", "الإشعارات", "الإشعارات"), sub: notificationStatus) {
                        forward
                    }
                }
                .buttonStyle(.plain)
                IconRow(icon: "ic_sensor", title: t("Bluetooth", "البلوتوث", "البلوتوث"),
                        sub: t("Only when the iPhone reads the sensor", "بس لو الآيفون بيقرا السينسور", "فقط عند قراءة المستشعر بالآيفون")) {
                    Text(bluetoothStatus).font(.footnote).multilineTextAlignment(.trailing)
                }
                Button {
                    app.prefs.seen.insert(GuideSetupStep.alarmsOpened)
                    app.open(.alarms)
                } label: {
                    IconRow(icon: "ic_play", title: t("Test my alarms", "جرّب التنبيهات", "جرّب المنبّهات"),
                            sub: t("Try the sounds while Sukoon is open", "جرّب الأصوات وسكون مفتوح", "جرّب الأصوات أثناء فتح سكون")) {
                        forward
                    }
                }
                .buttonStyle(.plain)
            }
            a23Notice()
            if settingsFailed {
                SmallNote(t("Couldn't open Settings.", "الإعدادات ما فتحتش.", "تعذّر فتح الإعدادات."))
            }
        }
    }

    @ViewBuilder private var finishSetup: some View {
        let account = app.signedIn == true
        let contact = !app.prefs.contacts.isEmpty
        let quiet = !app.alarmState.activeSince.keys.contains { $0.loud }
        let aboveLow = app.feed.readings.last.map { $0.mgDl >= app.settings.low } ?? false
        if GuideSetupStep.hasReadings(app), app.prefs.seen.contains(GuideSetupStep.alarmsOpened),
           quiet, aboveLow, !app.prefs.seen.contains(GuideSetupStep.finishDismissed), !(account && contact) {
            GuideChecklist(
                eyebrow: S("finish_eyebrow"),
                title: S("finish_title"),
                steps: [
                    GuideSetupStep(title: S("finish_account"), link: "people"),
                    GuideSetupStep(title: S("finish_emergency"), link: "people")
                ],
                done: [account, contact],
                onStep: { _ in app.open(.people) },
                onDismiss: {
                    app.prefs.seen.insert(GuideSetupStep.finishDismissed)
                    app.prefs.seen.insert(GuideSetupStep.startDismissed)
                }
            )
        }
    }

    private var updates: some View {
        Rows(title: t("Updates", "التحديثات", "التحديثات")) {
            IconRow(icon: "ic_sync", title: renewalTitle, sub: renewalNote) { EmptyView() }
        }
    }

    private var renewalTitle: String {
        guard let renewal else { return t("Renew Sukoon", "جدّد سكون", "جدّد سكون") }
        let date = day(renewal)
        return t("Renew by \(date)", "جدّد قبل \(date)", "جدّد بحلول \(date)")
    }

    private var renewalNote: String {
        let instructions = t("In SideStore, tap Refresh All every 7 days.", "في SideStore، دوس Refresh All كل ٧ أيام.", "في SideStore، اضغط Refresh All كل ٧ أيام.")
        if renewal != nil {
            return instructions + " " + t("Sukoon won't open after it expires.", "سكون مش هيفتح بعد ما المدة تخلص.", "لن يفتح سكون بعد انتهاء الصلاحية.")
        }
        if checkedRenewal {
            return instructions + " " + t("Couldn't read the renewal date.", "ما قدرناش نقرا ميعاد التجديد.", "تعذّرت قراءة موعد التجديد.")
        }
        return instructions
    }

    private var about: some View {
        Rows(title: t("About", "عن سكون", "حول سكون")) {
            NavigationLink {
                GuideView(topic: "")
            } label: {
                IconRow(icon: "ic_book", title: S("help_title")) { forward }
            }
            .buttonStyle(.plain)
            Button { detail = .privacy } label: {
                IconRow(icon: "ic_lock", title: t("Privacy", "الخصوصية", "الخصوصية"),
                        sub: t("What Sukoon keeps, and what leaves your phone", "إيه اللي سكون بيحفظه وإيه اللي بيخرج من موبايلك", "ما يحتفظ به سكون وما يغادر هاتفك")) {
                    forward
                }
            }
            .buttonStyle(.plain)
            Button { detail = .licences } label: {
                IconRow(icon: "ic_doc", title: licencesTitle) { forward }
            }
            .buttonStyle(.plain)
            projectRow
        }
    }

    @ViewBuilder private var projectRow: some View {
        let title = t("Project page", "صفحة المشروع", "صفحة المشروع")
        if let url = Self.projectURL {
            Link(destination: url) {
                IconRow(icon: "ic_link", title: title) { forward }
            }
            .buttonStyle(.plain)
        } else {
            IconRow(icon: "ic_link", title: title, sub: t("Project link unavailable", "لينك المشروع مش متاح", "رابط المشروع غير متاح")) { EmptyView() }
        }
    }

    /// The app bundle supplies the project address through SukoonProjectURL.
    private static var projectURL: URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "SukoonProjectURL") as? String,
              let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    private var versionAndSafety: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let name = version.map { "Sukoon \($0)" } ?? t("Sukoon · Version unavailable", "سكون · الإصدار مش متاح", "سكون · الإصدار غير متاح")
        let safety = t(
            "Sukoon shows glucose readings and keeps a logbook. It isn't a medical device. If a reading doesn't match how you feel, check with a finger-prick. Follow your diabetes team's plan.",
            "سكون بيعرض قرايات السكر وبيحفظ سجلك. هو مش جهاز طبي. لو القراية مش ماشية مع إحساسك، قيس بوخزة صباع. اتبع خطة فريق السكر بتاعك.",
            "يعرض سكون قراءات الغلوكوز ويحفظ سجلك. وهو ليس جهازًا طبيًا. إذا لم تطابق القراءة شعورك، تحقّق بوخزة إصبع. اتّبع خطة فريق السكري."
        )
        return name + " · " + safety
    }

    private var notificationStatus: String {
        guard let notifications else { return t("Checking…", "بنتأكد…", "جارٍ التحقّق…") }
        switch notifications {
        case .authorized, .ephemeral: return allowed
        case .provisional: return t("Allowed quietly", "مسموح من غير صوت", "مسموح به بصمت")
        case .denied: return t("Off", "مقفولة", "متوقّفة")
        case .notDetermined: return notAsked
        @unknown default: return unavailable
        }
    }

    private var bluetoothStatus: String {
        switch CBManager.authorization {
        case .allowedAlways: return allowed
        case .denied: return t("Off", "مقفول", "متوقّف")
        case .restricted: return t("Restricted", "عليه قيود", "مقيّد")
        case .notDetermined: return notAsked
        @unknown default: return unavailable
        }
    }

    private var allowed: String { t("Allowed", "مسموح", "مسموح به") }
    private var notAsked: String { t("Not asked yet", "لسه ما طلبناش", "لم يُطلب بعد") }
    private var unavailable: String { t("Status unavailable", "الحالة مش متاحة", "الحالة غير متاحة") }
    private var licencesTitle: String { t("Licences", "التراخيص", "التراخيص") }
    private var forward: some View { Icon("ic_chevron", 16).flipsForRightToLeftLayoutDirection(true) }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            settingsFailed = true
            return
        }
        settingsFailed = false
        openURL(url) { accepted in settingsFailed = !accepted }
    }

    private func detailSheet(_ detail: HelpDetail) -> some View {
        Sheet(title: detail == .licences ? licencesTitle : t("Privacy", "الخصوصية", "الخصوصية")) {
            if detail == .privacy {
                Card {
                    Text(t(
                        "Your logbook is kept on this iPhone. Sukoon fetches readings from your account when you use online readings. People you share with can see your real readings. Sample readings are made up. If you use the AI assistant, it sends the information needed for your request.",
                        "سجلك بيتحفظ على الآيفون ده. سكون بيجيب القرايات من حسابك لما تستخدم قرايات الإنترنت. الناس اللي بتشارك معاهم يقدروا يشوفوا قراياتك الحقيقية. القرايات التجريبية مش حقيقية. لو استخدمت المساعد، بيبعت البيانات المطلوبة عشان يرد.",
                        "يُحفظ سجلك على هذا الآيفون. يجلب سكون القراءات من حسابك عند استخدام القراءات عبر الإنترنت. يمكن لمن تشارك معهم رؤية قراءاتك الحقيقية. القراءات التجريبية غير حقيقية. إذا استخدمت المساعد، فإنه يرسل المعلومات اللازمة لطلبك."
                    ))
                    .font(.body)
                }
            } else if let licence = Self.readLicences() {
                Card { Text(verbatim: licence).font(.body).textSelection(.enabled) }
            } else {
                Notice(t("Couldn't read the licences.", "ما قدرناش نقرا التراخيص.", "تعذّرت قراءة التراخيص."))
            }
        }
    }

    private static func readLicences() -> String? {
        for name in ["Licences", "Licenses", "LICENSE", "LICENCE"] {
            let file = Bundle.main.url(forResource: name, withExtension: "txt")
                ?? Bundle.main.url(forResource: name, withExtension: nil)
            guard let file else { continue }
            if let text = try? String(contentsOf: file, encoding: .utf8),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return nil
    }

    private static func readRenewal() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let first = data.range(of: Data("<plist".utf8)),
              let last = data.range(of: Data("</plist>".utf8), in: first.upperBound..<data.endIndex) else {
            return nil
        }
        let xml = data.subdata(in: first.lowerBound..<last.upperBound)
        let plist = try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil)
        return (plist as? [String: Any])?["ExpirationDate"] as? Date
    }
}

/// The two about sheets.
private enum HelpDetail: String, Identifiable {
    case privacy, licences
    var id: Self { self }
}
