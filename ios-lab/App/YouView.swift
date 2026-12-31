import AVFAudio
import SukoonCore
import SwiftUI

enum Place: Hashable { case alarms, sensor, people, sensorTest, log }

struct YouView: View {
    @EnvironmentObject private var app: AppModel
    @State private var lab = false
    @State private var choosing = false
    @State private var restored: String?

    var body: some View {
        Page(title: t("You", "حسابي")) {
            Rows {
                link(.alarms, t("Alarms", "التنبيهات"), t("While open", "وهو مفتوح", "وهو مفتوح"))
                link(.sensor, t("Sensor", "السينسور", "المستشعر"), t("On the A23", "على الـ A23"))
                Row(t("Your range", "المدى بتاعك", "نطاقك"), t("70 to 180", "٧٠ لـ ١٨٠", "٧٠ إلى ١٨٠"))
                link(.people, t("People", "الناس", "الأشخاص"), app.people.filter { !$0.own }.isEmpty ? "" : "\(app.people.filter { !$0.own }.count)")
                if let file = app.logbookFile, !app.source.isMadeUp {
                    ShareLink(item: file) { Row(title: t("Back up the logbook", "نسخة من السجل", "نسخ السجل احتياطيًا")) { Image(systemName: "square.and.arrow.up") } }.buttonStyle(.plain)
                }
                if !app.source.isMadeUp, !app.logbookBroken {
                    Button { choosing = true } label: { Row(title: t("Restore a logbook", "رجّع سجل قديم", "استعادة سجل")) { Image(systemName: "square.and.arrow.down") } }.buttonStyle(.plain)
                }
                LanguageMenu(changed: { Task { await app.shareWithWidgets() } }) { Row(title: t("Language", "اللغة")) { Chevron(value: t("English", "عربي مصري", "العربية الفصحى")) } }.buttonStyle(.plain)
            }
            Rows(title: t("Where readings come from", "القرايات جاية منين", "مصدر القراءات"), note: t("Sample data is made up. It never sounds a real alarm.", "البيانات التجريبية مش حقيقية، وعمرها ما بترن.", "البيانات التجريبية غير حقيقية، ولا تُطلق منبّهًا فعليًا أبدًا.")) {
                Row(t("Sensor on this iPhone", "سينسور على الأيفون ده", "مستشعر على هذا الآيفون"), t("Not yet", "لسه", "ليس بعد"))
                from(.cloud, t("My readings from the A23", "قراياتي من الـ A23", "قراءاتي من الـ A23"))
                from(.sample, t("Sample data", "بيانات تجريبية"))
            }
            Rows(title: t("For testing", "للتجربة", "للاختبار"), note: t("The alarm lab uses the fake sensor on your laptop.", "معمل المنبّهات بيشتغل بسينسور وهمي على اللابتوب.", "يستخدم مختبر المنبّهات المستشعر الوهمي على حاسوبك.")) {
                Button { lab = true } label: { Row(title: t("Alarm lab", "معمل المنبّهات", "مختبر المنبّهات")) { Chevron() } }.buttonStyle(.plain)
                link(.sensorTest, t("Sensor test", "تجربة السينسور", "اختبار المستشعر"), "")
                link(.log, t("Connection log", "سجل الاتصال"), "")
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            guard case .success(let file) = result else { return }
            restored = app.restore(from: file).map { t("\($0) entries are in your logbook. Nothing was removed.", "\($0) تسجيل بقوا في السجل. مفيش حاجة اتمسحت.", "\($0) تسجيل موجود في سجلك. لم يُحذف شيء.") } ?? t("That file isn't a Sukoon logbook. Nothing changed.", "الملف ده مش سجل سكون. مفيش حاجة اتغيّرت.", "هذا الملف ليس سجل سكون. لم يتغيّر شيء.")
        }
        .alert(restored ?? "", isPresented: Binding(get: { restored != nil }, set: { if !$0 { restored = nil } })) { Button(t("OK", "تمام", "حسنًا")) {} }
        .fullScreenCover(isPresented: $lab) { LabView { lab = false }.environment(\.layoutDirection, .leftToRight) }
    }

    private func link(_ place: Place, _ title: String, _ value: String) -> some View {
        NavigationLink(value: place) { Row(title: title) { Chevron(value: value) } }.buttonStyle(.plain)
    }

    private func from(_ source: Source, _ title: String) -> some View {
        Button { app.use(source) } label: {
            Row(title: title) { if app.source == source { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Look.green) } }
        }
        .buttonStyle(.plain).accessibilityAddTraits(app.source == source ? .isSelected : [])
    }
}

struct AlarmsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var volume: Float = 1
    @State private var testing = false

    var body: some View {
        Page(title: t("Alarms", "التنبيهات"), bar: false) {
            a23Notice()
            Rows(title: t("Can alarms reach you?", "المنبّهات توصلك؟", "هل تصل إليك المنبّهات؟"), note: t("With Sukoon closed or the iPhone locked, nothing rings here. The A23 does that.", "لو سكون مقفول أو الأيفون مقفول، مفيش حاجة هترن هنا. الـ A23 هو اللي بيرن.", "إذا كان سكون مغلقًا أو الآيفون مقفلًا، فلن يرنّ شيء هنا. الـ A23 هو الذي يرنّ.")) {
                Row(t("Sukoon's own sound", "صوت سكون", "صوت سكون الخاص"), t("Only while open", "وهو مفتوح بس", "وهو مفتوح فقط"))
                Row(t("iPhone alarm", "منبّه الأيفون", "منبّه الآيفون"), t("Being tested", "لسه بيتجرّب", "قيد الاختبار"), sub: Lab.silentInFocus ? t("Silent in a Focus. Keep the A23 on at night.", "مابيرنش مع وضع التركيز. خلّي الـ A23 شغّال بالليل.", "صامت مع وضع التركيز. أبقِ الـ A23 يعمل ليلًا.") : t("May stay silent in Do Not Disturb or Sleep", "ممكن مايرنش في «عدم الإزعاج» أو وضع النوم", "قد لا يرنّ في «عدم الإزعاج» أو وضع النوم"))
                Row(t("Second alarm on the A23", "منبّه تاني على الـ A23", "منبّه ثانٍ على الـ A23"), t("Not yet", "لسه", "ليس بعد"))
                Row(t("Volume", "الصوت", "مستوى الصوت"), volume < 0.5 ? t("Too low", "واطي", "منخفض جدًا") : t("OK", "تمام", "جيد"), color: volume < 0.5 ? Look.red : nil)
            }
            Rows {
                Row(t("Urgent low", "واطي جدًا", "هبوط خطير"), t("Always on", "شغّال دايمًا", "مفعّل دائمًا"), sub: t("Under 55", "تحت ٥٥"))
                toggle(t("Low", "واطي", "هبوط"), t("Under 70", "تحت ٧٠"), $app.settings.lowEnabled)
                toggle(t("Going low soon", "هينزل قريب", "انخفاض وشيك"), t("Within 20 minutes", "خلال ٢٠ دقيقة"), $app.settings.goingLowEnabled)
                toggle(t("Falling fast", "بينزل بسرعة", "انخفاض سريع"), t("2 mg/dL a minute or more", "٢ في الدقيقة أو أكتر", "٢ في الدقيقة أو أكثر"), $app.settings.fastFallEnabled)
                toggle(t("No readings", "مفيش قرايات", "لا توجد قراءات"), t("Nothing for 20 minutes", "مفيش حاجة من ٢٠ دقيقة", "لا شيء منذ ٢٠ دقيقة"), $app.settings.signalLossEnabled)
                toggle(t("High", "عالي", "ارتفاع"), t("Over 180", "فوق ١٨٠"), $app.settings.highEnabled)
                toggle(t("Rising fast", "بيطلع بسرعة", "ارتفاع سريع"), t("2 mg/dL a minute or more", "٢ في الدقيقة أو أكتر", "٢ في الدقيقة أو أكثر"), $app.settings.fastRiseEnabled)
            }
            Rows {
                Button {
                    testing = true
                    Task { await app.alarms.test(); testing = false }
                } label: { Row(title: "") { EmptyView() }.overlay(alignment: .leading) { Text(testing ? t("Playing…", "بيرن…", "يرنّ الآن…") : t("Test the sound", "جرّب الصوت", "اختبار الصوت")).foregroundStyle(Look.green).padding(.horizontal, 16) } }
                    .buttonStyle(.plain).disabled(testing)
            }
        }
        .task { while !Task.isCancelled { volume = AVAudioSession.sharedInstance().outputVolume; try? await Task.sleep(for: .seconds(1)) } }
    }

    private func toggle(_ title: String, _ sub: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { VStack(alignment: .leading, spacing: 2) { Text(title); Text(sub).font(.subheadline).foregroundStyle(Look.sub) } }
            .tint(Look.plusFill).padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 62)
    }
}

struct SensorView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Page(title: t("Sensor", "السينسور", "المستشعر"), bar: false) {
            Rows(title: t("Connection", "الاتصال")) {
                Row(t("This iPhone", "الأيفون ده", "هذا الآيفون"), t("Not connected", "مش متوصّل", "غير متصل"))
                Row(t("Your sensor", "السينسور بتاعك", "مستشعرك"), t("On the A23", "على الـ A23"))
                if app.own, !app.source.isMadeUp {
                    Row(t("Last reading", "آخر قراية", "آخر قراءة"), app.feed.readings.last.map { ago($0.at, app.now) } ?? t("None today", "مفيش النهارده", "لا شيء اليوم"))
                }
            }
            Card {
                Text(t("Move a sensor to this iPhone", "انقل السينسور للأيفون ده", "نقل مستشعر إلى هذا الآيفون")).font(.body.weight(.semibold))
                Text(t("Not yet. First the practice, then one supervised test on a sensor's last day. Until then your sensor stays on the A23.", "لسه. الأول التجربة، وبعدها اختبار واحد وإنت مركّز في آخر يوم للسينسور. لحد وقتها السينسور على الـ A23.", "ليس بعد. التدريب أولًا، ثم اختبار واحد تحت الإشراف في آخر يوم للمستشعر. وحتى ذلك الحين يبقى مستشعرك على الـ A23.")).font(.subheadline).foregroundStyle(Look.sub).padding(.top, 4).padding(.bottom, 14)
                NavigationLink(value: Place.sensorTest) { Text(t("See the test", "شوف التجربة", "عرض الاختبار")) }.buttonStyle(BigButton(height: 50))
            }
            Rows {
                Row(t("Sukoon renews in", "سكون يتجدّد خلال", "يتجدّد سكون خلال"), signatureEnds().map { let d = max(0, Int($0.timeIntervalSinceNow / 86_400)); return t("\(d) days", "\(d) يوم") } ?? t("Unknown", "مش معروف", "غير معروف"), sub: t("Open SideStore and tap Refresh All", "افتح SideStore ودوس Refresh All", "افتح SideStore واضغط Refresh All"))
            }
        }
    }
}

struct ConnectionLogView: View {
    @ObservedObject private var log = LabLog.shared
    var body: some View {
        List {
            if log.lines.isEmpty { Text(t("Nothing yet", "لسه مفيش حاجة", "لا شيء بعد")) }
            ForEach(Array(log.lines.enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }
        }
        .environment(\.layoutDirection, .leftToRight).navigationTitle(t("Connection log", "سجل الاتصال"))
    }
}
