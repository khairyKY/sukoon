import SukoonCore
import SwiftUI

/// The selected day's entries, with rapid insulin grouped under its meal.
struct LogbookView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.layoutDirection) private var direction
    @State private var selectedDay: Date?
    @State private var pickedDay = Date()
    @State private var pickingDay = false
    @State private var filter: LogEntry.Kind?
    @State private var deleting: LogEntry?
    @State private var deleted: DeletedEntry?
    @State private var tookInsulin: LogEntry?
    @State private var failed = false
    @State private var archive: [Reading] = []
    @State private var loadedArchive: ArchiveRequest?
    @State private var failedArchive: ArchiveRequest?

    /// Identifies the owner and the oldest reading needed for this page.
    private struct ArchiveRequest: Equatable {
        let person: UUID
        let account: UUID?
        let from: Date
    }

    /// Keeps the exact deleted entry until its undo expires.
    private struct DeletedEntry {
        let id = UUID()
        let entry: LogEntry
        let account: UUID?
        let source: Source
    }

    private var calendar: Calendar { .current }
    private var displayedDay: Date { selectedDay ?? calendar.startOfDay(for: app.now) }
    private var dayName: String {
        selectedDay.map { day($0) } ?? t("Today", "النهارده", "اليوم")
    }

    private var dayEntries: [LogEntry] {
        let mine = app.mine
        if let selectedDay {
            return Array(mine.reversed().filter { calendar.isDate($0.at, inSameDayAs: selectedDay) })
        }
        let since = app.now.addingTimeInterval(-86_400)
        return Array(mine.reversed().prefix { $0.at >= since })
    }

    var body: some View {
        let entries = dayEntries
        let request = archiveRequest(entries.last?.at)
        Page(title: S("logbook_title")) {
            SmallNote(totals(entries))
            dayBar
            notices(request)
            Chips(options: choices, chosen: $filter)
            timeline(entries, readings: readings(request))
            SmallNote(t("Logged on this iPhone. What you log on the A23 stays on the A23.", "متسجّل على الأيفون ده. اللي بتسجّله على الـ A23 بيفضل على الـ A23.", "مسجّل على هذا الآيفون. ما تسجّله على الـ A23 يبقى على الـ A23."))
        } trailing: {
            RoundButton(icon: "ic_plus", label: S("logbook_add_entry"), fill: Look.plusFill, ink: .white) {
                app.sheet = .choose
            }
            .disabled(app.logbookBroken || !app.own)
        }
        .sheet(isPresented: $pickingDay) { dateSheet }
        .tookInsulin($tookInsulin) { if !$0 { failed = true } }
        .confirmationDialog(deleteTitle, isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { entry in
            Button(deleteTitle, role: .destructive) { remove(entry) }
            Button(S("sensor_cancel"), role: .cancel) {}
        } message: { entry in
            Text(entryTitle(entry))
        }
        .alert(t("Couldn't change the logbook", "معرفناش نغيّر السجل", "تعذّر تغيير السجل"), isPresented: $failed) {
            Button(t("OK", "تمام", "حسنًا")) {}
        }
        .overlay(alignment: .bottom) {
            if let deleted, app.own, deleted.account == app.me, deleted.source == app.source {
                undoBar(deleted)
            }
        }
        .task(id: request) { await loadArchive(request) }
        .sensoryFeedback(.success, trigger: deleted?.id) { _, next in next != nil }
    }

    private var dayBar: some View {
        HStack(spacing: 8) {
            RoundButton(icon: "ic_back", label: t("Previous day", "اليوم اللي قبله", "اليوم السابق")) {
                moveDay(-1)
            }
            .rotationEffect(.degrees(direction == .rightToLeft ? 180 : 0))
            Spacer(minLength: 0)
            Button {
                pickedDay = displayedDay
                pickingDay = true
            } label: {
                HStack(spacing: 8) {
                    Text(dayName).font(.body.weight(.semibold)).multilineTextAlignment(.center)
                    Icon("ic_clock", 18).foregroundStyle(Look.green)
                }
                .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            RoundButton(icon: "ic_chevron", label: t("Next day", "اليوم اللي بعده", "اليوم التالي")) {
                moveDay(1)
            }
            .rotationEffect(.degrees(direction == .rightToLeft ? 180 : 0))
            .disabled(selectedDay == nil)
            .opacity(selectedDay == nil ? 0.4 : 1)
        }
    }

    private var dateSheet: some View {
        let title = t("Choose a day", "اختار يوم", "اختر يومًا")
        return Sheet(title: title) {
            DatePicker(title, selection: $pickedDay, in: ...app.now, displayedComponents: .date)
                .labelsHidden().datePickerStyle(.graphical)
            Button(t("Done", "تم", "تم")) {
                selectDay(pickedDay)
                pickingDay = false
            }
            .buttonStyle(BigButton())
        }
    }

    private func moveDay(_ offset: Int) {
        if let next = calendar.date(byAdding: .day, value: offset, to: displayedDay) {
            selectDay(next)
        }
    }

    private func selectDay(_ date: Date) {
        let today = calendar.startOfDay(for: app.now)
        let chosen = calendar.startOfDay(for: date)
        selectedDay = chosen < today ? chosen : nil
    }

    private var choices: [(LogEntry.Kind?, String)] {
        [(nil, t("All", "الكل", "الكل"))] + LogEntry.Kind.allCases.map { (Optional($0), $0.label) }
    }

    private func totals(_ entries: [LogEntry]) -> String {
        let onDay = entries.filter { calendar.isDate($0.at, inSameDayAs: displayedDay) }
        let carbs = onDay.filter { $0.kind == .carb }.reduce(0.0) { $0 + ($1.value ?? 0) }
        let rapid = onDay.filter { $0.kind == .insulin }.reduce(0.0) { $0 + ($1.value ?? 0) }
        if selectedDay == nil { return S("logbook_today_totals", amount(carbs), amount(rapid)) }
        return S("logbook_day_totals", amount(carbs), amount(rapid))
    }

    @ViewBuilder private func notices(_ request: ArchiveRequest?) -> some View {
        if app.source.isMadeUp {
            Notice(t("Sample logbook. Not yours.", "سجل تجريبي. مش بتاعك.", "سجل تجريبي. ليس سجلك."), fill: Look.sampleFill, ink: .white)
        }
        if app.logbookBroken {
            Notice(t("The logbook on this iPhone can't be read, so nothing can be added. The file is still there.", "السجل اللي على الأيفون مش بيتقري، فمش هينفع تضيف حاجة. الملف لسه موجود.", "تعذّرت قراءة السجل على هذا الآيفون، فلا يمكن إضافة شيء. الملف ما زال موجودًا."), fill: Look.lowCard, ink: Look.red)
        }
        if app.own && (app.offline || (request != nil && failedArchive == request)) {
            Notice(t("Couldn't load glucose readings.", "معرفناش نجيب قرايات السكر.", "تعذّر تحميل قراءات الغلوكوز."), fill: Look.notice, ink: Look.noticeInk)
        }
    }

    @ViewBuilder private func timeline(_ entries: [LogEntry], readings: [Reading]) -> some View {
        let groups = groupedDoses(entries)
        let attached = Set(groups.values.flatMap { $0.map(\.id) })
        let visible = entries.filter { entry in
            if let filter { return entry.kind == filter }
            return !attached.contains(entry.id)
        }
        if visible.isEmpty {
            if !app.logbookBroken {
                if entries.isEmpty && selectedDay == nil && app.own { emptyToday }
                else if entries.isEmpty { SmallNote(S("logbook_day_empty")) }
                else { SmallNote(t("No entries of this type.", "مفيش حاجة من النوع ده.", "لا توجد سجلات من هذا النوع.")) }
            }
        } else {
            Rows {
                ForEach(visible) { entry in
                    entryGroup(entry, doses: groups[entry.id] ?? [], readings: readings)
                }
            }
        }
    }

    private var emptyToday: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Drawing("logbook")
                Text(S("logbook_empty_title")).font(Look.serif(23))
                Text(S("logbook_empty_body")).font(.subheadline).foregroundStyle(Look.sub)
                Button(S("logbook_empty_cta")) { app.sheet = .choose }.buttonStyle(BigButton())
            }
        }
    }

    private func entryGroup(_ entry: LogEntry, doses: [LogEntry], readings: [Reading]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            entryButton(entry, subtitle: subtitle(entry, readings: readings), reading: glucose(entry, readings: readings))
            if entry.kind == .carb {
                ForEach(doses) { dose in
                    let parts = [doseTiming(dose, meal: entry), siteName(dose.site)].compactMap { $0 }
                    entryButton(dose, subtitle: parts.joined(separator: " · "), reading: nil)
                        .padding(.leading, 24)
                }
                if let response = mealResponse(entry, readings: readings) {
                    SmallNote(response).environment(\.layoutDirection, .leftToRight)
                        .padding(.leading, 60).padding(.trailing, 12).padding(.bottom, 10)
                }
                if doses.isEmpty && !entry.treatment && !entry.summary {
                    addInsulin(entry).padding(.leading, 54).padding(.trailing, 12).padding(.bottom, 8)
                }
            }
        }
    }

    private func entryButton(_ entry: LogEntry, subtitle: String?, reading: Reading?) -> some View {
        Button {
            app.sheet = entry.kind == .carb ? .meal(entry) : .change(entry)
        } label: {
            IconRow(icon: entry.kind.icon, title: entryTitle(entry), sub: subtitle, tint: entry.kind.tint) {
                entryNumbers(entry, reading: reading)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { deleting = entry } label: {
                Text(deleteTitle)
            }
        }
    }

    private func entryNumbers(_ entry: LogEntry, reading: Reading?) -> some View {
        HStack(spacing: 8) {
            if let reading {
                let level = Level(reading.mgDl)
                let fill = level.isLow ? Look.lowCard : level == .high ? Look.notice : Look.sand
                Tag(glucoseText(reading), fill: fill, ink: level == .inRange ? Look.ink : level.color)
                    .environment(\.layoutDirection, .leftToRight)
            }
            VStack(alignment: .trailing, spacing: 2) {
                if entry.kind != .note, let value = entry.value {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(amount(value)).font(Look.figure(22)).foregroundStyle(Look.ink)
                        Text(entry.kind.unit).font(.footnote)
                    }
                }
                Text(time(entry.at)).font(.footnote)
            }
        }
    }

    private func addInsulin(_ meal: LogEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SmallNote(S("logbook_no_insulin"))
            Button { app.sheet = .insulinFor(meal) } label: {
                Pill(S("logbook_add_insulin"))
            }
            .buttonStyle(.plain)
        }
    }

    private func groupedDoses(_ entries: [LogEntry]) -> [UUID: [LogEntry]] {
        let meals = entries.filter { $0.kind == .carb }
        let byID = Dictionary(meals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var groups: [UUID: [LogEntry]] = [:]
        for dose in entries.reversed() where dose.kind == .insulin && dose.isValid {
            let meal: LogEntry?
            if let id = dose.mealId {
                meal = byID[id]
            } else {
                meal = meals.filter { !$0.treatment && !$0.summary && abs(dose.at.timeIntervalSince($0.at)) <= 30 * 60 }
                    .min { abs(dose.at.timeIntervalSince($0.at)) < abs(dose.at.timeIntervalSince($1.at)) }
            }
            if let meal { groups[meal.id, default: []].append(dose) }
        }
        return groups
    }

    private func entryTitle(_ entry: LogEntry) -> String {
        guard entry.kind == .carb else { return entry.note ?? entry.kind.label }
        if entry.summary { return S("meal_summary_title") }
        switch entry.mealType {
        case 1: return S("hc_meal_breakfast")
        case 2: return S("hc_meal_lunch")
        case 3: return S("hc_meal_dinner")
        case 4: return S("hc_meal_snack")
        default: break
        }
        if let note = entry.note { return note }
        if entry.source != nil {
            switch calendar.component(.hour, from: entry.at) {
            case 4..<11: return S("hc_meal_breakfast")
            case 11..<17: return S("hc_meal_lunch")
            default: return S("hc_meal_dinner")
            }
        }
        return S("logbook_type_carb")
    }

    private func subtitle(_ entry: LogEntry, readings: [Reading]) -> String? {
        if let source = entry.source {
            let note = entry.note.flatMap { $0 == entryTitle(entry) ? nil : $0 }
            let energy = entry.kcal.map { "\(amount($0.rounded())) \(S("entry_unit_kcal"))" }
            return [sourceName(source), note, energy].compactMap { $0 }.joined(separator: " · ")
        }
        switch entry.kind {
        case .fingerstick:
            return [meterCheck(entry, readings: readings), siteName(entry.site)].compactMap { $0 }.joined(separator: " · ")
        case .insulin, .basal:
            let site = siteName(entry.site) ?? S("site_where")
            return entry.note == nil ? site : "\(entry.kind.label) · \(site)"
        case .carb:
            return entry.note == entryTitle(entry) ? nil : entry.note
        default:
            return entry.note == nil ? nil : entry.kind.label
        }
    }

    private func meterCheck(_ entry: LogEntry, readings: [Reading]) -> String? {
        guard entry.isValid, let value = entry.value,
              let sensor = History.nearest(readings, to: entry.at, within: 5 * 60),
              sensor.mgDl > 0 else { return nil }
        let percent = Int(floor((value.rounded() / Double(sensor.mgDl) - 1) * 100 + 0.5))
        if percent > 2 { return S("logbook_sensor_higher", sensor.mgDl, percent) }
        if percent < -2 { return S("logbook_sensor_lower", sensor.mgDl, -percent) }
        return S("logbook_sensor_same", sensor.mgDl)
    }

    private func glucose(_ entry: LogEntry, readings: [Reading]) -> Reading? {
        guard entry.kind != .fingerstick else { return nil }
        return History.nearest(readings, to: entry.at, within: 10 * 60)
    }

    private func glucoseText(_ reading: Reading) -> String {
        let arrow = switch reading.trend {
        case -2: " ↓"
        case -1: " ↘︎"
        case 0: " →"
        case 1: " ↗︎"
        case 2: " ↑"
        default: ""
        }
        return amount(Double(reading.mgDl)) + arrow
    }

    private func doseTiming(_ dose: LogEntry, meal: LogEntry) -> String {
        let minutes = Int(dose.at.timeIntervalSince(meal.at) / 60)
        if abs(minutes) < 3 { return S("logbook_prebolus_with") }
        if minutes < 0 { return S("logbook_prebolus_min", -minutes) }
        return S("entry_dose_after", minutes)
    }

    private func mealResponse(_ meal: LogEntry, readings: [Reading]) -> String? {
        guard app.now.timeIntervalSince(meal.at) >= 3600,
              let start = History.nearest(readings, to: meal.at, within: 10 * 60) else { return nil }
        let end = meal.at.addingTimeInterval(4 * 3600)
        let after = readings.filter { !$0.isPrick && $0.at > meal.at && $0.at <= end }
        let peakEnd = meal.at.addingTimeInterval(3 * 3600)
        guard let peak = after.filter({ $0.at <= peakEnd }).max(by: { $0.mgDl < $1.mgDl }),
              peak.mgDl > start.mgDl else { return nil }
        if let latest = after.last, latest.at <= peakEnd, latest.mgDl == peak.mgDl,
           app.now.timeIntervalSince(latest.at) <= 15 * 60, (latest.trend ?? 0) > 0 { return nil }
        if peak.mgDl > 180, let back = after.first(where: { $0.at > peak.at && (70...180).contains($0.mgDl) }) {
            return S("logbook_response_back", start.mgDl, peak.mgDl, time(peak.at), time(back.at))
        }
        return S("logbook_response", start.mgDl, peak.mgDl, time(peak.at))
    }

    private func archiveRequest(_ oldest: Date?) -> ArchiveRequest? {
        guard app.own, app.source == .cloud, let person = app.person, let oldest else { return nil }
        let from = oldest.addingTimeInterval(-10 * 60)
        guard from < app.now.addingTimeInterval(-86_400) || selectedDay != nil else { return nil }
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
            guard !Task.isCancelled, request == archiveRequest(dayEntries.last?.at) else { return }
            archive = found
            loadedArchive = request
        } catch {
            guard !Task.isCancelled, request == archiveRequest(dayEntries.last?.at) else { return }
            failedArchive = request
        }
    }

    private var deleteTitle: String { t("Delete", "امسح", "حذف") }

    private func remove(_ entry: LogEntry) {
        guard app.mine.contains(where: { $0.id == entry.id }) else { failed = true; return }
        if app.hadInsulin(entry) != nil { tookInsulin = entry; return }
        guard app.delete(entry) else { failed = true; return }
        deleted = DeletedEntry(entry: entry, account: app.me, source: app.source)
    }

    private func undoBar(_ item: DeletedEntry) -> some View {
        HStack(spacing: 8) {
            Notice(S("toast_entry_deleted"), fill: Look.mist, ink: Look.green)
            Button {
                guard app.own, item.account == app.me, item.source == app.source,
                      app.log([item.entry]) else { failed = true; return }
                deleted = nil
            } label: {
                Pill(S("entry_undo"), on: true)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20).padding(.bottom, app.undo == nil ? 82 : 138)
        .task(id: item.id) {
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            if deleted?.id == item.id { deleted = nil }
        }
    }
}
