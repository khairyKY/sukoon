import AVFAudio
import SukoonCore
import SwiftUI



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
