import SukoonCore
import SwiftUI

struct AddView: View {
    private enum What: Hashable { case meal, insulin, prick, workout }
    private enum Field { case first, second }

    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var what = What.meal
    @State private var field = Field.first
    @State private var first = ""
    @State private var second = ""
    @State private var before = 0
    @State private var longActing = false
    @State private var at = Date()
    @State private var timeChosen = false
    @State private var sure = false
    @State private var failed = false
    @State private var lowPrick = false
    private let old: LogEntry?

    /// Nil adds something new; an entry opens it to change.
    init(changing old: LogEntry? = nil) {
        self.old = old
        guard let old, let kind = Self.what(old) else { return }
        _what = State(initialValue: kind)
        _first = State(initialValue: amount(old.value ?? 0))
        _longActing = State(initialValue: old.kind == .basal)
        _at = State(initialValue: old.at)
        _timeChosen = State(initialValue: true)
    }

    static func canChange(_ entry: LogEntry) -> Bool { what(entry) != nil }
    private static func what(_ entry: LogEntry) -> What? {
        switch entry.kind {
        case .carb: .meal
        case .insulin, .basal: .insulin
        case .fingerstick: .prick
        case .activity: .workout
        case .note, .ketone, .weight: nil
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44).background(Look.card, in: .circle) }
                    .accessibilityLabel(t("Close", "اقفل", "إغلاق"))
                Spacer()
                Text(old == nil ? t("Add", "ضيف", "إضافة") : t("Change", "عدّل", "تعديل")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if timeChosen {
                    DatePicker("", selection: $at, in: min(old?.at ?? .distantFuture, Date().addingTimeInterval(-7 * 86_400))...max(old?.at ?? .distantPast, Date())).labelsHidden()
                } else {
                    Button(t("Now", "دلوقتي", "الآن")) { at = Date(); timeChosen = true }.font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44).background(Look.card, in: .capsule)
                        .accessibilityHint(t("Choose another time", "اختار وقت تاني", "اختيار وقت آخر"))
                }
            }
            .buttonStyle(.plain)
            if old == nil { Chips(options: [(What.meal, t("Meal", "وجبة")), (.insulin, t("Insulin", "أنسولين", "الأنسولين")), (.prick, t("Finger-prick", "قياس صباع", "وخز الإصبع")), (.workout, t("Workout", "تمرين"))], chosen: $what) }
            if app.source.isMadeUp { Notice(t("Sample data. This goes in the sample logbook.", "بيانات تجريبية. ده هيتسجّل في السجل التجريبي.", "بيانات تجريبية. سيُسجَّل هذا في السجل التجريبي."), fill: Look.sampleFill, ink: .white) }
            else if what == .meal || what == .insulin, app.insulinWorking >= 0.05, let newest = app.entries.last(where: { $0.kind == .insulin && $0.at <= app.now }) {
                Notice(t("\(amount(app.insulinWorking)) u still working. The last was at \(time(newest.at)), logged here.", "لسه فيه \(amount(app.insulinWorking)) وحدة شغّالة. آخر جرعة الساعة \(time(newest.at))، متسجّلة هنا.", "ما زالت \(amount(app.insulinWorking)) وحدة تعمل. آخر جرعة الساعة \(time(newest.at))، مسجّلة هنا."), fill: Look.notice, ink: Look.noticeInk)
            }
            HStack(spacing: 10) {
                switch what {
                case .meal:
                    box(t("Carbs", "كارب", "الكربوهيدرات"), first, t("g", "جم", "غ"), .first)
                    if old == nil { box(t("Rapid insulin", "أنسولين سريع"), second, t("u", "وحدة"), .second) }
                case .insulin: box(longActing ? t("Long-acting", "طويل المفعول") : t("Rapid insulin", "أنسولين سريع"), first, t("u", "وحدة"), .first)
                case .prick: box(t("Meter", "الجهاز", "جهاز القياس"), first, "mg/dL", .first)
                case .workout: box(t("Workout", "تمرين"), first, t("min", "دقيقة"), .first)
                }
            }
            if what == .meal, !second.isEmpty {
                Text(t("When did you take the insulin?", "خدت الأنسولين إمتى؟", "متى أخذت الأنسولين؟")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.sub).frame(maxWidth: .infinity, alignment: .leading)
                Chips(options: [(0, t("With it", "معاها", "معها")), (10, t("10 min before", "قبلها بـ١٠ دقايق", "قبلها بـ١٠ دقائق")), (20, t("20 min before", "قبلها بـ٢٠ دقيقة", "قبلها بـ٢٠ دقيقة"))], chosen: $before)
            }
            if what == .insulin { Chips(options: [(false, t("Rapid", "سريع")), (true, t("Long-acting", "طويل المفعول"))], chosen: $longActing) }
            Spacer(minLength: 0)
            keypad
            Button(saveLabel) { bigDose ? (sure = true) : save() }.buttonStyle(BigButton(height: 58)).disabled(entries.isEmpty || !entries.allSatisfy(\.isValid))
        }
        .padding(16).foregroundStyle(Look.ink).background(Look.paper)
        .onChange(of: what) { first = ""; second = ""; field = .first; before = 0; longActing = false }
        .alert(t("Is \(amount(units)) u right?", "\(amount(units)) وحدة صح؟", "هل \(amount(units)) وحدة صحيحة؟"), isPresented: $sure) {
            Button(t("Yes, save it", "أيوه، احفظ", "نعم، احفظ"), action: save)
            Button(t("Change it", "عدّلها"), role: .cancel) {}
        }
        .alert(t("It wasn't saved", "متحفظش", "لم يُحفظ"), isPresented: $failed) { Button(t("OK", "تمام", "حسنًا")) {} } message: { Text(t("Nothing was added to the logbook. Try again.", "مفيش حاجة اتضافت للسجل. جرّب تاني.", "لم يُضف شيء إلى السجل. حاول مجددًا.")) }
        .alert(t("Saved. You're under 70.", "اتحفظ. إنت تحت ٧٠.", "حُفظ. سكرك تحت ٧٠."), isPresented: $lowPrick) { Button(t("OK", "تمام", "حسنًا")) { dismiss() } } message: {
            Text(t("Have 15 g of fast carbs now, then check again in 15 minutes.", "خد ١٥ جرام سكريات سريعة دلوقتي، وافحص تاني بعد ١٥ دقيقة.", "تناول ١٥ غرامًا من السكريات السريعة الآن، ثم افحص مجددًا بعد ١٥ دقيقة."))
        }
    }

    private func box(_ title: String, _ value: String, _ unit: String, _ mine: Field) -> some View {
        Button { field = mine } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Look.sub)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value.isEmpty ? "–" : value).font(.system(size: 42, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                    Text(unit).foregroundStyle(Look.sub)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(field == mine ? Look.plusFill : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(field == mine ? .isSelected : [])
    }

    private var keypad: some View {
        LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: 3), spacing: 8) {
            ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫"], id: \.self) { key in
                Button { press(key) } label: {
                    Group { if key == "⌫" { Image(systemName: "delete.left") } else { Text(key) } }
                        .font(.title2.weight(.medium)).frame(maxWidth: .infinity, minHeight: 54).background(Look.card, in: .rect(cornerRadius: 16))
                }
                .accessibilityLabel(key == "⌫" ? t("Delete", "امسح", "حذف") : key)
            }
        }
        .buttonStyle(.plain).environment(\.layoutDirection, .leftToRight)
    }

    private func press(_ key: String) {
        var text = field == .first ? first : second
        if key == "⌫" { _ = text.popLast() }
        else if key == "." { if !text.contains(".") { text += text.isEmpty ? "0." : "." } }
        else {
            if text == "0" { text = "" }
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            if parts.count == 2 ? parts[1].isEmpty : text.count < 3 { text += key }
        }
        if field == .first { first = text } else { second = text }
    }

    // MARK: saving

    private var entries: [LogEntry] {
        let when = timeChosen ? at : Date()
        func one(_ kind: LogEntry.Kind, _ text: String, _ at: Date) -> LogEntry? { text.isEmpty ? nil : LogEntry(id: old?.id ?? UUID(), at: at, kind: kind, value: Double(text) ?? -1, note: old?.note) }
        switch what {
        case .meal: return [one(.carb, first, when), one(.insulin, second, when.addingTimeInterval(Double(-before * 60)))].compactMap { $0 }
        case .insulin: return [one(longActing ? .basal : .insulin, first, when)].compactMap { $0 }
        case .prick: return [one(.fingerstick, first, when)].compactMap { $0 }
        case .workout: return [one(.activity, first, when)].compactMap { $0 }
        }
    }
    private var units: Double { entries.filter { $0.kind == .insulin || $0.kind == .basal }.compactMap(\.value).max() ?? 0 }
    /// 45 typed for 4.5: ask once.
    private var bigDose: Bool { entries.contains { $0.kind == .insulin && ($0.value ?? 0) >= 20 || $0.kind == .basal && ($0.value ?? 0) >= 50 } }

    private var saveLabel: String {
        let parts = entries.map { e in
            let v = amount(max(e.value ?? 0, 0))
            return switch e.kind {
            case .carb: t("\(v) g", "\(v) جم", "\(v) غ")
            case .insulin, .basal: t("\(v) u", "\(v) وحدة")
            case .activity: t("\(v) min", "\(v) دقيقة")
            default: v
            }
        }
        return parts.isEmpty ? t("Save", "احفظ") : t("Save ", "احفظ ") + parts.joined(separator: t(" and ", " و"))
    }

    private func save() {
        let new = entries
        guard app.log(new) else { failed = true; return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if !app.source.isMadeUp, let prick = new.first(where: { $0.kind == .fingerstick }), (prick.value ?? 100) < 70, prick.at.timeIntervalSinceNow > -15 * 60 { lowPrick = true } else { dismiss() }
    }
}
