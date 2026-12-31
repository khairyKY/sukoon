import AVFAudio
import SukoonCore
import SwiftUI

enum Place: Hashable { case alarms, sensor, people, sensorTest, log }

struct YouView: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("lang") private var lang = ""
    @State private var lab = false
    @State private var choosing = false
    @State private var restored: String?

    var body: some View {
        Page(title: t("You", "حسابي")) {
            Rows {
                link(.alarms, t("Alarms", "التنبيهات"), t("While open", "وهو مفتوح"))
                link(.sensor, t("Sensor", "السينسور"), t("On the A23", "على الـ A23"))
                Row(t("Your range", "المدى بتاعك"), t("70 to 180", "٧٠ لـ ١٨٠"))
                link(.people, t("People", "الناس"), app.people.filter { !$0.own }.isEmpty ? "" : "\(app.people.filter { !$0.own }.count)")
                if let file = app.logbookFile, !app.source.isMadeUp {
                    ShareLink(item: file) { Row(title: t("Back up the logbook", "نسخة من السجل")) { Image(systemName: "square.and.arrow.up") } }.buttonStyle(.plain)
                }
                if !app.source.isMadeUp, !app.logbookBroken {
                    Button { choosing = true } label: { Row(title: t("Restore a logbook", "رجّع سجل قديم")) { Image(systemName: "square.and.arrow.down") } }.buttonStyle(.plain)
                }
                Button { lang = arabic ? "en" : "ar"; Task { await app.shareWithWidgets() } } label: { Row(title: t("Language", "اللغة")) { Chevron(value: t("English", "العربي")) } }.buttonStyle(.plain)
            }
            Rows(title: t("Where readings come from", "القرايات جاية منين"), note: t("Sample data is made up. It never sounds a real alarm.", "البيانات التجريبية مش حقيقية، وعمرها ما بترن.")) {
                Row(t("Sensor on this iPhone", "سينسور على الأيفون ده"), t("Not yet", "لسه"))
                from(.cloud, t("My readings from the A23", "قراياتي من الـ A23"))
                from(.sample, t("Sample data", "بيانات تجريبية"))
            }
            Rows(title: t("For testing", "للتجربة"), note: t("The alarm lab uses the fake sensor on your laptop.", "معمل المنبّهات بيشتغل بسينسور وهمي على اللابتوب.")) {
                Button { lab = true } label: { Row(title: t("Alarm lab", "معمل المنبّهات")) { Chevron() } }.buttonStyle(.plain)
                link(.sensorTest, t("Sensor test", "تجربة السينسور"), "")
                link(.log, t("Connection log", "سجل الاتصال"), "")
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            guard case .success(let file) = result else { return }
            restored = app.restore(from: file).map { t("\($0) entries are in your logbook. Nothing was removed.", "\($0) تسجيل بقوا في السجل. مفيش حاجة اتمسحت.") } ?? t("That file isn't a Sukoon logbook. Nothing changed.", "الملف ده مش سجل سكون. مفيش حاجة اتغيّرت.")
        }
        .alert(restored ?? "", isPresented: Binding(get: { restored != nil }, set: { if !$0 { restored = nil } })) { Button(t("OK", "تمام")) {} }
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
            Rows(title: t("Can alarms reach you?", "المنبّهات توصلك؟"), note: t("With Sukoon closed or the iPhone locked, nothing rings here. The A23 does that.", "لو سكون مقفول أو الأيفون مقفول، مفيش حاجة هترن هنا. الـ A23 هو اللي بيرن.")) {
                Row(t("Sukoon's own sound", "صوت سكون"), t("Only while open", "وهو مفتوح بس"))
                Row(t("iPhone alarm", "منبّه الأيفون"), t("Being tested", "لسه بيتجرّب"), sub: t("Would ring even if Sukoon is closed", "المفروض يرن حتى لو سكون مقفول"))
                Row(t("Second alarm on the A23", "منبّه تاني على الـ A23"), t("Not yet", "لسه"))
                Row(t("Volume", "الصوت"), volume < 0.5 ? t("Too low", "واطي") : t("OK", "تمام"), color: volume < 0.5 ? Look.red : nil)
            }
            Rows {
                Row(t("Urgent low", "واطي جدًا"), t("Always on", "شغّال دايمًا"), sub: t("Under 55", "تحت ٥٥"))
                toggle(t("Low", "واطي"), t("Under 70", "تحت ٧٠"), $app.settings.lowEnabled)
                toggle(t("Going low soon", "هينزل قريب"), t("Within 20 minutes", "خلال ٢٠ دقيقة"), $app.settings.goingLowEnabled)
                toggle(t("Falling fast", "بينزل بسرعة"), t("2 mg/dL a minute or more", "٢ في الدقيقة أو أكتر"), $app.settings.fastFallEnabled)
                toggle(t("No readings", "مفيش قرايات"), t("Nothing for 20 minutes", "مفيش حاجة من ٢٠ دقيقة"), $app.settings.signalLossEnabled)
                toggle(t("High", "عالي"), t("Over 180", "فوق ١٨٠"), $app.settings.highEnabled)
                toggle(t("Rising fast", "بيطلع بسرعة"), t("2 mg/dL a minute or more", "٢ في الدقيقة أو أكتر"), $app.settings.fastRiseEnabled)
            }
            Rows {
                Button {
                    testing = true
                    Task { await app.alarms.test(); testing = false }
                } label: { Row(title: "") { EmptyView() }.overlay(alignment: .leading) { Text(testing ? t("Playing…", "بيرن…") : t("Test the sound", "جرّب الصوت")).foregroundStyle(Look.green).padding(.horizontal, 16) } }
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
        Page(title: t("Sensor", "السينسور"), bar: false) {
            Rows(title: t("Connection", "الاتصال")) {
                Row(t("This iPhone", "الأيفون ده"), t("Not connected", "مش متوصّل"))
                Row(t("Your sensor", "السينسور بتاعك"), t("On the A23", "على الـ A23"))
                if app.own, !app.source.isMadeUp {
                    Row(t("Last reading", "آخر قراية"), app.feed.readings.last.map { ago($0.at, app.now) } ?? t("None today", "مفيش النهارده"))
                }
            }
            Card {
                Text(t("Move a sensor to this iPhone", "انقل السينسور للأيفون ده")).font(.body.weight(.semibold))
                Text(t("Not yet. First the practice, then one supervised test on a sensor's last day. Until then your sensor stays on the A23.", "لسه. الأول التجربة، وبعدها اختبار واحد وإنت مركّز في آخر يوم للسينسور. لحد وقتها السينسور على الـ A23.")).font(.subheadline).foregroundStyle(Look.sub).padding(.top, 4).padding(.bottom, 14)
                NavigationLink(value: Place.sensorTest) { Text(t("See the test", "شوف التجربة")) }.buttonStyle(BigButton(height: 50))
            }
            Rows {
                Row(t("Sukoon renews in", "سكون يتجدّد خلال"), signatureEnds().map { let d = max(0, Int($0.timeIntervalSinceNow / 86_400)); return t("\(d) days", "\(d) يوم") } ?? t("Unknown", "مش معروف"), sub: t("Open SideStore and tap Refresh All", "افتح SideStore ودوس Refresh All"))
            }
        }
    }
}

struct ConnectionLogView: View {
    @ObservedObject private var log = LabLog.shared
    var body: some View {
        List {
            if log.lines.isEmpty { Text(t("Nothing yet", "لسه مفيش حاجة")) }
            ForEach(Array(log.lines.enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }
        }
        .environment(\.layoutDirection, .leftToRight).navigationTitle(t("Connection log", "سجل الاتصال"))
    }
}
