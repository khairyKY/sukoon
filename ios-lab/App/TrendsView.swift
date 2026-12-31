import SukoonCore
import SwiftUI

struct TrendsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var hours = 24
    @State private var readings: [Reading] = []
    @State private var shown = 0 // the hours `readings` is for
    @State private var failed = false

    private var name: String {
        switch hours {
        case 3: t("Last 3 hours", "آخر ٣ ساعات")
        case 12: t("Last 12 hours", "آخر ١٢ ساعة")
        case 24: t("Last 24 hours", "آخر ٢٤ ساعة")
        case 168: t("Last 7 days", "آخر ٧ أيام")
        default: t("Last 14 days", "آخر ١٤ يوم", "آخر ١٤ يومًا")
        }
    }

    var body: some View {
        let from = app.now.addingTimeInterval(Double(-hours * 3600))
        let part = shown == hours ? readings.filter { $0.at >= from } : []
        Page(title: t("Trends", "الاتجاهات")) {
            if app.source.isMadeUp { Notice(t("Sample data. Not your glucose.", "بيانات تجريبية. دي مش قرايات سكرك.", "بيانات تجريبية. ليست قراءات سكرك."), fill: Look.sampleFill, ink: .white) }
            else if !app.own { Notice(app.person?.name ?? "") }
            Chips(options: [(3, t("3 h", "٣ س")), (12, t("12 h", "١٢ س")), (24, t("24 h", "٢٤ س"))] + (app.source.isMadeUp ? [] : [(168, t("7 d", "٧ أيام")), (336, t("14 d", "١٤ يوم", "١٤ يومًا"))]), chosen: $hours)
            Card(title: name, note: t("Touch and hold the line to read any moment.", "دوس مطوّل على الخط عشان تقرا أي لحظة.", "اضغط مطوّلًا على الخط لقراءة أي لحظة.")) {
                ZStack {
                    GlucoseChart(readings: part, from: from, to: app.now, pricks: app.pricks, axes: true).opacity(shown == hours ? 1 : 0)
                    if failed { Text(t("Can't reach Sukoon. Check the internet.", "مش قادر أوصل لسكون. اتأكد من النت.", "تعذّر الوصول إلى سكون. تحقّق من الإنترنت.")).foregroundStyle(Look.sub) }
                    else if shown != hours { ProgressView() }
                }
                .frame(height: 215)
            }
            if let sum = Summary(part) {
                Card(title: t("Time in range", "الوقت في المدى", "الوقت ضمن النطاق")) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(percent(sum.inRange)).font(.system(size: 40, weight: .semibold))
                        Text(t("in range, 70 to 180", "في المدى، ٧٠ لـ ١٨٠", "ضمن النطاق، ٧٠ إلى ١٨٠")).foregroundStyle(Look.sub)
                    }
                    GeometryReader { g in
                        HStack(spacing: 2) {
                            Look.redFill.frame(width: g.size.width * sum.low)
                            Look.plusFill
                            Color(red: 0.85, green: 0.64, blue: 0.33).frame(width: g.size.width * sum.high)
                        }
                    }
                    .frame(height: 16).clipShape(.capsule).padding(.vertical, 10).environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
                    HStack {
                        Text(t("Low ", "واطي ", "منخفض ") + percent(sum.low))
                        Spacer()
                        Text(t("High ", "عالي ", "مرتفع ") + percent(sum.high))
                    }
                    .font(.subheadline).foregroundStyle(Look.sub).environment(\.layoutDirection, .leftToRight)
                }
                Rows(note: coverage(part)) {
                    Row(t("Average", "المتوسط"), "\(sum.average) mg/dL")
                    Row(t("Lows", "مرات الهبوط"), "\(History.lows(part))")
                }
            }
        }
        .task(id: "\(hours) \(app.feed.readings.last?.at.timeIntervalSince1970 ?? 0) \(app.person?.id.uuidString ?? "") \(app.source.rawValue)") {
            let wanted = hours
            do {
                let new = try await app.readings(days: wanted / 24)
                guard !Task.isCancelled else { return }
                (readings, shown, failed) = (new, wanted, false)
            } catch { if !Task.isCancelled { failed = shown != wanted } }
        }
        .onChange(of: app.person?.id) { shown = 0 }
        .onChange(of: hours) { failed = false }
    }

    private func percent(_ part: Double) -> String { part > 0 && part < 0.005 ? "<1%" : "\(Int((part * 100).rounded()))%" }

    /// A number about half a week shouldn't pass for a whole one.
    private func coverage(_ part: [Reading]) -> String? {
        guard let first = part.first, app.now.timeIntervalSince(first.at) < Double(hours) * 3600 * 0.9 else { return nil }
        return t("Readings here start \(first.at.formatted(.dateTime.day().month().locale(Locale(identifier: "en_GB")))), \(time(first.at)).", "القرايات هنا بتبدأ \(first.at.formatted(.dateTime.day().month().locale(Locale(identifier: "ar_EG"))))، \(time(first.at)).", "تبدأ القراءات هنا \(first.at.formatted(.dateTime.day().month().locale(Locale(identifier: "ar_EG"))))، \(time(first.at)).")
    }
}
