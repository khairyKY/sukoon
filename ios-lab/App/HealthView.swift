import SukoonCore
import SwiftUI

/// You → Apps & data → Apple Health.
struct HealthView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var health = Health.shared

    var body: some View {
        Page(title: "Apple Health", bar: false) {
            if app.source.isMadeUp {
                Notice(t("Sample data. Apple Health is off.", "دي بيانات للتجربة. Apple Health مقفول.", "هذه بيانات تجريبية. Apple Health متوقف."))
            } else if !health.available {
                Notice(S("hc_unavailable"))
            } else if !health.on {
                Drawing("walk")
                SmallNote(t("Brings in meals and workouts from other apps, and shares your readings with them.",
                            "بيجيب الوجبات والتمارين من الأبلكيشنات التانية، وبيديها قراياتك.",
                            "يجلب الوجبات والتمارين من التطبيقات الأخرى، ويشارك قراءاتك معها."))
                Button(S("hc_connect_short")) { Task { await health.connect(app) } }.buttonStyle(BigButton())
            } else {
                connected
            }
            if let problem = health.problem { Notice(problem, fill: Look.notice, ink: Look.noticeInk) }
            if !app.source.isMadeUp, health.available {
                SmallNote(S("hc_mfp_hint"))
                SmallNote(t("Numbers from Apple Health never set off an alarm.", "الأرقام اللي من Apple Health عمرها ما بترن.", "لا تُطلق أرقام Apple Health أي منبّه أبدًا."))
            }
        }
        .task { await health.sync(app) }
    }

    @ViewBuilder private var connected: some View {
        Rows {
            Switch(S("hc_meals_title"), sub: S("hc_meals_body"), on: $health.meals)
            Switch(S("hc_activity"), sub: S("hc_activity_body"), on: $health.workouts)
            Switch(S("hc_export"), sub: S("hc_share_body"), on: $health.share)
        }
        if !health.today.isEmpty {
            Rows(title: t("Today", "النهارده", "اليوم")) {
                if let steps = health.today[.steps] { Row(S("stat_steps"), grouped(steps)) }
                if let water = health.today[.water] { Row(S("stat_water"), "\(amount(water)) \(S("stat_unit_water"))") }
            }
        }
        Button(S(health.busy ? "hc_syncing" : "hc_sync_now")) { Task { await health.sync(app, now: true) } }
            .buttonStyle(BigButton()).disabled(health.busy)
        if let result = health.result { SmallNote(result) }
        // iOS never tells an app whether reading was refused.
        SmallNote(t("Nothing coming in? Open the Health app, tap your picture, then Apps, then Sukoon, and turn everything on.",
                    "مفيش حاجة بتوصل؟ افتح أبلكيشن Health، دوس على صورتك، بعدين Apps، بعدين Sukoon، وشغّل كله.",
                    "لا يصل شيء؟ افتح تطبيق Health، واضغط صورتك، ثم Apps، ثم Sukoon، وفعّل كل الخيارات."))
        Button(t("Turn off", "اقفله", "إيقاف")) { health.disconnect() }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Look.red).frame(minHeight: 44)
    }
}
