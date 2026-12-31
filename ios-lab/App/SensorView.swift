import SukoonCore
import SwiftUI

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
            ForEach(Array(log.lines.enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }.listRowBackground(Look.card)
        }
        .scrollContentBackground(.hidden).background(Look.paper)
        .environment(\.layoutDirection, .leftToRight).navigationTitle(t("Connection log", "سجل الاتصال"))
    }
}
