import SukoonCore
import SwiftUI

struct LogbookView: View {
    private enum Show: Hashable { case all, meals, insulin, pricks }
    @EnvironmentObject private var app: AppModel
    @State private var show = Show.all
    @State private var asked: LogEntry?
    @State private var changing: LogEntry?
    @State private var failed = false

    private var days: [(day: Date, entries: [LogEntry])] {
        let shown = app.entries.filter {
            switch show {
            case .all: true
            case .meals: $0.kind == .carb
            case .insulin: $0.kind == .insulin || $0.kind == .basal
            case .pricks: $0.kind == .fingerstick
            }
        }
        return Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.at) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value.sorted { $0.at > $1.at }) }
    }

    var body: some View {
        Page(title: t("Logbook", "السجل")) {
            if app.source.isMadeUp { Notice(t("Sample logbook. Not yours.", "سجل تجريبي. مش بتاعك.", "سجل تجريبي. ليس سجلك."), fill: Look.sampleFill, ink: .white) }
            if app.logbookBroken { Notice(t("The logbook on this iPhone can't be read, so nothing can be added. The file is still there.", "السجل اللي على الأيفون مش بيتقري، فمش هينفع تضيف حاجة. الملف لسه موجود.", "تعذّرت قراءة السجل على هذا الآيفون، فلا يمكن إضافة شيء. الملف ما زال موجودًا."), fill: Look.lowCard, ink: Look.red) }
            Chips(options: [(Show.all, t("All", "الكل")), (.meals, t("Meals", "الوجبات")), (.insulin, t("Insulin", "أنسولين", "الأنسولين")), (.pricks, t("Finger-pricks", "قياس صباع", "وخز الإصبع"))], chosen: $show)
            if days.isEmpty {
                Card { Text(t("Nothing here yet. Tap + to add something.", "لسه مفيش حاجة. دوس + عشان تضيف.", "لا شيء هنا بعد. اضغط + للإضافة.")) }
            }
            // ponytail: every day at once; a LazyVStack when years of entries make it slow
            ForEach(days, id: \.day) { day in
                Rows(title: heading(day.day, day.entries)) {
                    ForEach(day.entries) { entry in
                        Button { asked = entry } label: { Row(title(entry), value(entry), sub: detail(entry)) }.buttonStyle(.plain)
                    }
                }
            }
            Text(t("Logged on this iPhone. What you log on the A23 stays on the A23.", "متسجّل على الأيفون ده. اللي بتسجّله على الـ A23 بيفضل على الـ A23.", "مسجّل على هذا الآيفون. ما تسجّله على الـ A23 يبقى على الـ A23.")).font(.footnote).foregroundStyle(Look.sub)
        }
        .confirmationDialog(asked.map { "\(title($0)) · \(value($0)) · \(time($0.at))" } ?? "", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), titleVisibility: .visible, presenting: asked) { entry in
            if AddView.canChange(entry) { Button(t("Change it", "عدّلها")) { changing = entry } }
            Button(t("Delete it", "امسحها", "احذفه"), role: .destructive) { failed = !app.delete(entry) }
        }
        .sheet(item: $changing) { AddView(changing: $0).environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight) }
        .alert(t("It wasn't deleted", "متمسحتش", "لم يُحذف"), isPresented: $failed) { Button(t("OK", "تمام", "حسنًا")) {} }
    }

    private func heading(_ day: Date, _ entries: [LogEntry]) -> String {
        let name = Calendar.current.isDateInToday(day) ? t("Today", "النهارده", "اليوم") : Calendar.current.isDateInYesterday(day) ? t("Yesterday", "امبارح", "أمس")
            : day.formatted(.dateTime.weekday(.wide).day().month().locale(Locale(identifier: arabic ? "ar_EG" : "en_GB")))
        func sum(_ kind: LogEntry.Kind) -> Double { entries.filter { $0.kind == kind }.reduce(0) { $0 + ($1.value ?? 0) } }
        let carbs = sum(.carb), units = sum(.insulin)
        return ([name] + (carbs > 0 ? [t("\(amount(carbs)) g", "\(amount(carbs)) جم", "\(amount(carbs)) غ")] : []) + (units > 0 ? [t("\(amount(units)) u", "\(amount(units)) وحدة")] : [])).joined(separator: " · ")
    }

    private func title(_ e: LogEntry) -> String {
        switch e.kind {
        case .carb:
            if (e.value ?? 0) < 20 { return t("Snack", "سناك", "وجبة خفيفة") }
            return switch Calendar.current.component(.hour, from: e.at) {
            case 4..<11: t("Breakfast", "فطار", "الفطور")
            case 11..<17: t("Lunch", "غدا", "الغداء")
            default: t("Dinner", "عشا", "العشاء")
            }
        case .insulin: return t("Rapid insulin", "أنسولين سريع")
        case .basal: return t("Long-acting", "طويل المفعول")
        case .fingerstick: return t("Finger-prick", "قياس صباع", "وخز الإصبع")
        case .activity: return t("Workout", "تمرين")
        case .note: return e.note ?? ""
        case .ketone: return t("Ketones", "كيتونات", "الكيتونات")
        case .weight: return t("Weight", "الوزن")
        }
    }

    private func value(_ e: LogEntry) -> String {
        guard let v = e.value.map(amount) else { return "" }
        return switch e.kind {
        case .carb: t("\(v) g", "\(v) جم", "\(v) غ")
        case .insulin, .basal: t("\(v) u", "\(v) وحدة")
        case .activity: t("\(v) min", "\(v) دقيقة")
        case .weight: t("\(v) kg", "\(v) كجم", "\(v) كغ")
        default: v
        }
    }

    private func detail(_ e: LogEntry) -> String {
        let readings = app.own ? app.feed.readings : [] // never someone else's glucose next to your meals
        switch e.kind {
        case .carb:
            guard let meal = History.afterMeal(readings, at: e.at) else { return time(e.at) }
            let rise = "\(time(e.at)) · \u{2066}\(meal.start) → \(meal.peak)\u{2069}"
            return meal.backBy.map { rise + t(", back by \(time($0))", "، رجع \(time($0))", "، عاد الساعة \(time($0))") } ?? rise
        case .insulin:
            guard let meal = app.entries.first(where: { $0.kind == .carb && $0.at >= e.at && $0.at.timeIntervalSince(e.at) <= 45 * 60 }) else { return time(e.at) }
            let minutes = Int((meal.at.timeIntervalSince(e.at) / 60).rounded())
            return time(e.at) + " · " + (minutes < 2 ? t("with the meal", "مع الوجبة") : t("\(minutes) min before", "قبلها بـ\(minutes) دقيقة"))
        case .fingerstick:
            return History.nearest(readings, to: e.at, within: 5 * 60).map { time(e.at) + t(" · sensor said \($0.mgDl)", " · السينسور قال \($0.mgDl)", " · المستشعر قال \($0.mgDl)") } ?? time(e.at)
        default: return time(e.at)
        }
    }
}
