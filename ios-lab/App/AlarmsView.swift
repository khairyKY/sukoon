import AVFAudio
import SukoonCore
import SwiftUI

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
