import SukoonCore
import SwiftUI

/// A logged meal, its recorded insulin, and the glucose readings around it.
struct MealView: View {
    let id: UUID
    @EnvironmentObject private var app: AppModel
    @State private var archive: [Reading] = []
    @State private var loadedArchive: ArchiveRequest?
    @State private var failedArchive: ArchiveRequest?
    @State private var pickedTime = Date()
    @State private var pickingTime = false
    @State private var name = ""
    @State private var naming = false
    @State private var deleting = false
    @State private var tookInsulin: LogEntry?
    @State private var failure: String?
    @State private var timeFailure: String?
    @State private var saved = 0

    /// Keeps historical readings tied to this owner and meal time.
    private struct ArchiveRequest: Equatable {
        let person: UUID
        let account: UUID?
        let from: Date
    }

    private var meal: LogEntry? { app.mine.first { $0.id == id && $0.kind == .carb } }

    var body: some View {
        let current = meal
        let request = archiveRequest(current)
        Sheet(title: current.map { mealTitle($0) } ?? S("logbook_type_carb")) {
            if app.source.isMadeUp {
                Notice(t("Sample logbook. Not yours.", "سجل تجريبي. مش بتاعك.", "سجل تجريبي. ليس سجلك."), fill: Look.sampleFill, ink: .white)
            }
            if let failure { Notice(failure, fill: Look.lowCard, ink: Look.red) }
            if let current {
                mealContent(current, request: request)
            } else {
                Notice(missingMeal, fill: Look.lowCard, ink: Look.red)
            }
        } trailing: {
            if let current, current.source != nil && !current.summary && current.note != nil {
                RoundButton(icon: "ic_note", label: S("meal_name_title")) { startNaming(current) }
            }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $pickingTime) { timeSheet }
        .alert(S("meal_name_title"), isPresented: $naming) {
            TextField(S("meal_name_hint"), text: $name)
            Button(S("meal_name_save")) { rename() }
            Button(S("sensor_cancel"), role: .cancel) {}
        }
        .confirmationDialog(current.map { deleteTitle($0) } ?? "", isPresented: $deleting, titleVisibility: .visible, presenting: current) { entry in
            Button(deleteTitle(entry), role: .destructive) { remove(entry) }
            Button(S("sensor_cancel"), role: .cancel) {}
        } message: { entry in
            if let source = entry.source { Text(S("meal_detail_foods_stay", sourceName(source))) }
            else { Text(mealTitle(entry)) }
        }
        .tookInsulin($tookInsulin) { ok in
            if !ok { failure = t("Couldn't delete the meal.", "معرفناش نمسح الوجبة.", "تعذّر حذف الوجبة.") }
            else if case .meal? = app.sheet { app.sheet = nil }
        }
        .task(id: request) { await loadArchive(request) }
        .sensoryFeedback(.success, trigger: saved)
    }

    private func mealContent(_ meal: LogEntry, request: ArchiveRequest?) -> some View {
        let doses = linkedDoses(meal)
        let glucose = readings(request)
        return VStack(alignment: .leading, spacing: 12) {
            whenCard(meal)
            MealPhotoCard(id: meal.id)
            if meal.summary {
                Button { markOneMeal() } label: { Pill(S("meal_summary_one")) }.buttonStyle(.plain)
            }
            insulinCard(meal, doses: doses)
            if app.offline || (request != nil && failedArchive == request) {
                Notice(t("Couldn't load glucose readings.", "معرفناش نجيب قرايات السكر.", "تعذّر تحميل قراءات الغلوكوز."), fill: Look.notice, ink: Look.noticeInk)
            }
            responseCard(meal, readings: glucose)
            nutrients(meal)
            if let note = meal.note, note != mealTitle(meal) {
                Rows(title: S("logbook_type_note")) { Row(title: note) { EmptyView() } }
            }
            actions(meal)
        }
    }

    @ViewBuilder private func whenCard(_ meal: LogEntry) -> some View {
        if let source = meal.source {
            SmallNote(sourceName(source))
            if meal.note == nil && !meal.summary {
                Button { startNaming(meal) } label: { Pill(S("meal_name_add")) }.buttonStyle(.plain)
            }
            let prefix = meal.timeSet ? S("meal_detail_ate_at") : S("meal_detail_app_says", sourceName(source))
            let change = meal.timeSet ? S("apps_change") : S("meal_detail_when")
            Rows {
                Button {
                    pickedTime = meal.at
                    timeFailure = nil
                    pickingTime = true
                } label: {
                    Row(title: "\(prefix) \(time(meal.at))") {
                        Text(change).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
                    }
                }
                .buttonStyle(.plain)
            }
        } else {
            SmallNote(time(meal.at))
        }
    }

    private var timeSheet: some View {
        Sheet(title: S("meal_detail_when")) {
            DatePicker(S("meal_detail_when"), selection: $pickedTime, displayedComponents: .hourAndMinute)
                .labelsHidden().datePickerStyle(.wheel).frame(maxWidth: .infinity)
            if let timeFailure { Notice(timeFailure, fill: Look.lowCard, ink: Look.red) }
            Button(S("meal_name_save")) { setTime() }.buttonStyle(BigButton())
        }
    }

    private func insulinCard(_ meal: LogEntry, doses: [LogEntry]) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 20) {
                    if let carbs = meal.value {
                        figure(S("entry_carbs"), value: carbs, unit: S("logbook_unit_grams"))
                    }
                    if !doses.isEmpty {
                        let units = doses.reduce(0.0) { $0 + ($1.value ?? 0) }
                        figure(S("meal_detail_insulin"), value: units, unit: S("logbook_unit_units"))
                    }
                }
                if doses.isEmpty {
                    SmallNote(S("meal_detail_no_insulin_yet"))
                } else {
                    ForEach(doses) { dose in
                        doseRow(dose, meal: meal)
                    }
                }
                if !meal.treatment && !meal.summary {
                    let title = doses.isEmpty ? S("logbook_add_insulin") : S("meal_detail_add_more")
                    Button { app.sheet = .insulinFor(meal) } label: { Pill(title) }.buttonStyle(.plain)
                }
            }
        }
    }

    private func figure(_ label: String, value: Double, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(Look.sub)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(amount(value)).font(Look.figure(38))
                Text(unit).font(.subheadline).foregroundStyle(Look.sub)
            }
        }
    }

    private func doseRow(_ dose: LogEntry, meal: LogEntry) -> some View {
        let details = [doseTiming(dose, meal: meal), siteName(dose.site)].compactMap { $0 }.joined(separator: " · ")
        return Button {
            app.sheet = .change(dose)
        } label: {
            IconRow(icon: "ic_insulin", title: time(dose.at), sub: details, tint: Look.violet) {
                if let value = dose.value {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(amount(value)).font(Look.figure(22)).foregroundStyle(Look.ink)
                        Text(S("logbook_unit_units")).font(.footnote)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func responseCard(_ meal: LogEntry, readings: [Reading]) -> some View {
        let from = meal.at.addingTimeInterval(-3600)
        let to = meal.at.addingTimeInterval(4 * 3600)
        let points = readings.filter { $0.at >= from && $0.at <= to }
        let pricks = app.mine.filter { $0.kind == .fingerstick && $0.isValid && $0.at <= app.now }
        return Card(title: S("meal_detail_what")) {
            VStack(alignment: .leading, spacing: 8) {
                GlucoseChart(readings: points, from: from, to: to, pricks: pricks, axes: true)
                    .frame(height: 152).environment(\.layoutDirection, .leftToRight)
                Text(response(meal, readings: points)).font(.subheadline)
            }
        }
    }

    @ViewBuilder private func nutrients(_ meal: LogEntry) -> some View {
        let grams = S("logbook_unit_grams")
        if [meal.value, meal.fiber, meal.sugar, meal.protein, meal.fat, meal.kcal].contains(where: { $0 != nil }) {
            Rows(title: S("meal_detail_whats_in")) {
                if let value = meal.value { Row(S("entry_carbs"), nutrient(value, grams), color: Look.ink) }
                if let value = meal.fiber { Row(S("entry_fiber"), nutrient(value, grams)).padding(.leading, 14) }
                if let value = meal.sugar { Row(S("entry_sugar"), nutrient(value, grams)).padding(.leading, 14) }
                if let value = meal.protein { Row(S("entry_protein"), nutrient(value, grams)) }
                if let value = meal.fat { Row(S("entry_fat"), nutrient(value, grams)) }
                if let value = meal.kcal { Row(S("entry_energy"), "\(grouped(value)) \(S("entry_unit_kcal"))") }
            }
        }
    }

    private func nutrient(_ value: Double, _ unit: String) -> String {
        let rounded = value >= 10 ? value.rounded() : (value * 10).rounded() / 10
        return "\(amount(rounded)) \(unit)"
    }

    private func actions(_ meal: LogEntry) -> some View {
        VStack(spacing: 6) {
            Button(S("meal_detail_edit")) { app.sheet = .change(meal) }
                .buttonStyle(BigButton())
            Button(t("Again", "سجّلها تاني", "سجّلها مرة أخرى")) { repeatMeal() }
                .buttonStyle(BigButton(fill: Look.mist, ink: Look.green))
            Button(deleteTitle(meal), role: .destructive) { deleting = true }
                .buttonStyle(BigButton(fill: Look.lowCard, ink: Look.red))
        }
    }

    private func linkedDoses(_ meal: LogEntry) -> [LogEntry] {
        let entries = app.mine
        let meals = entries.reversed().filter { $0.kind == .carb && !$0.treatment && !$0.summary }
        return entries.filter { dose in
            guard dose.kind == .insulin && dose.isValid else { return false }
            if let linked = dose.mealId { return linked == meal.id }
            guard !meal.treatment, !meal.summary,
                  abs(dose.at.timeIntervalSince(meal.at)) <= 30 * 60 else { return false }
            let nearest = meals.filter { abs(dose.at.timeIntervalSince($0.at)) <= 30 * 60 }
                .min { abs(dose.at.timeIntervalSince($0.at)) < abs(dose.at.timeIntervalSince($1.at)) }
            return nearest?.id == meal.id
        }
    }

    private func doseTiming(_ dose: LogEntry, meal: LogEntry) -> String {
        let minutes = Int(dose.at.timeIntervalSince(meal.at) / 60)
        if abs(minutes) < 3 { return S("logbook_prebolus_with") }
        if minutes < 0 { return S("logbook_prebolus_min", -minutes) }
        return S("entry_dose_after", minutes)
    }

    private func response(_ meal: LogEntry, readings: [Reading]) -> String {
        let peakEnd = meal.at.addingTimeInterval(3 * 3600)
        let after = readings.filter { !$0.isPrick && $0.at > meal.at }
        let early = after.filter { $0.at <= peakEnd }
        guard let start = History.nearest(readings, to: meal.at, within: 10 * 60),
              let peak = early.max(by: { $0.mgDl < $1.mgDl }) else {
            return S("meal_detail_no_data")
        }
        if let latest = after.last, latest.at <= peakEnd, latest.mgDl == peak.mgDl,
           app.now.timeIntervalSince(latest.at) <= 15 * 60, (latest.trend ?? 0) > 0 {
            return S("meal_detail_rising", latest.mgDl)
        }
        if peak.mgDl > 180 && peak.mgDl > start.mgDl {
            let rose = S("meal_detail_rose", start.mgDl, peak.mgDl, time(peak.at))
            if let back = after.first(where: { $0.at > peak.at && (70...180).contains($0.mgDl) }) {
                return "\(rose) \(S("meal_detail_back", time(back.at)))"
            }
            return rose
        }
        if (70...180).contains(start.mgDl), after.allSatisfy({ (70...180).contains($0.mgDl) }) {
            return S("meal_detail_stayed", peak.mgDl)
        }
        let value = amount(Double(peak.mgDl))
        let at = time(peak.at)
        return t("Peak \(value) at \(at).", "أعلى قراية كانت \(value) الساعة \(at).", "أعلى قراءة كانت \(value) الساعة \(at).")
    }

    private func mealTitle(_ meal: LogEntry) -> String {
        if meal.summary { return S("meal_summary_title") }
        switch meal.mealType {
        case 1: return S("hc_meal_breakfast")
        case 2: return S("hc_meal_lunch")
        case 3: return S("hc_meal_dinner")
        case 4: return S("hc_meal_snack")
        default: break
        }
        if let note = meal.note { return note }
        if meal.source != nil {
            switch Calendar.current.component(.hour, from: meal.at) {
            case 4..<11: return S("hc_meal_breakfast")
            case 11..<17: return S("hc_meal_lunch")
            default: return S("hc_meal_dinner")
            }
        }
        return S("logbook_type_carb")
    }

    private func archiveRequest(_ meal: LogEntry?) -> ArchiveRequest? {
        guard app.own, app.source == .cloud, let person = app.person, let meal else { return nil }
        let from = meal.at.addingTimeInterval(-3600)
        guard from < app.now.addingTimeInterval(-86_400) else { return nil }
        return ArchiveRequest(person: person.id, account: app.me, from: from)
    }

    private func readings(_ request: ArchiveRequest?) -> [Reading] {
        guard app.own else { return [] }
        let earlier = request != nil && loadedArchive == request ? archive : []
        let all = (earlier + app.feed.readings).filter { $0.at <= app.now }
        return Dictionary(all.map { ($0.at, $0) }, uniquingKeysWith: { _, live in live })
            .values.sorted { $0.at < $1.at }
    }

    private func loadArchive(_ request: ArchiveRequest?) async {
        guard let request, request != loadedArchive else { return }
        failedArchive = nil
        let days = max(2, Int(ceil(app.now.timeIntervalSince(request.from) / 86_400)))
        do {
            let found = try await app.readings(days: days)
            guard !Task.isCancelled, request == archiveRequest(meal) else { return }
            archive = found
            loadedArchive = request
        } catch {
            guard !Task.isCancelled, request == archiveRequest(meal) else { return }
            failedArchive = request
        }
    }

    private var missingMeal: String {
        if app.logbookBroken {
            return t("Couldn't read the logbook on this iPhone.", "معرفناش نقرا السجل على الآيفون ده.", "تعذّرت قراءة السجل على هذا الآيفون.")
        }
        return t("This meal isn't available.", "الوجبة دي مش موجودة.", "هذه الوجبة غير متاحة.")
    }

    private var saveFailure: String {
        t("Couldn't save the meal.", "معرفناش نسجّل الوجبة.", "تعذّر حفظ الوجبة.")
    }

    private func startNaming(_ meal: LogEntry) {
        name = meal.note ?? ""
        naming = true
    }

    private func rename() {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        update { $0.note = text.isEmpty ? nil : text }
    }

    private func markOneMeal() {
        update { $0.summary = false }
    }

    private func update(_ edit: (inout LogEntry) -> Void) {
        guard var meal else { failure = missingMeal; return }
        edit(&meal)
        guard app.log([meal]) else { failure = saveFailure; return }
        failure = nil
        saved += 1
    }

    private func setTime() {
        guard var meal else { timeFailure = missingMeal; return }
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: pickedTime)
        guard let hour = parts.hour, let minute = parts.minute,
              var date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: meal.at) else {
            timeFailure = saveFailure
            return
        }
        if date > app.now, let previous = calendar.date(byAdding: .day, value: -1, to: date) {
            date = previous
        }
        meal.at = date
        meal.timeSet = true
        guard app.log([meal]) else { timeFailure = saveFailure; return }
        timeFailure = nil
        failure = nil
        saved += 1
        pickingTime = false
    }

    private func repeatMeal() {
        guard var copy = meal else { failure = missingMeal; return }
        copy.id = UUID()
        copy.at = app.now
        copy.source = nil
        copy.mealId = nil
        copy.timeSet = false
        let label = copy.value.map { "\(amount($0)) \(S("logbook_unit_grams"))" } ?? mealTitle(copy)
        guard app.logged([copy], label) else { failure = saveFailure; return }
        app.sheet = nil
    }

    private func deleteTitle(_ meal: LogEntry) -> String {
        meal.source == nil ? t("Delete", "امسح", "حذف") : S("meal_detail_hide")
    }

    private func remove(_ entry: LogEntry) {
        guard let meal, meal.id == entry.id else { failure = missingMeal; return }
        if app.hadInsulin(meal) != nil { tookInsulin = meal; return }
        guard app.delete(meal) else {
            failure = t("Couldn't delete the meal.", "معرفناش نمسح الوجبة.", "تعذّر حذف الوجبة.")
            return
        }
        app.sheet = nil
    }
}
