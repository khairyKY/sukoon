import SukoonCore
import SwiftUI
import UserNotifications

/// Keeps the next clinic date, questions for the doctor, and lab results.
struct ClinicView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var editing: Editor?
    @State private var visitDate = Date()
    @State private var question = ""
    @State private var visitNote: String?

    /// The clinic sheet currently open.
    private enum Editor: Hashable, Identifiable {
        case visit, lab(LabKind)

        var id: Self { self }
    }

    /// The inputs for scheduling clinic visit notifications.
    private struct VisitSchedule: Equatable {
        let date: Date?
        let sample: Bool
        let active: Bool
    }

    var body: some View {
        let schedule = VisitSchedule(date: app.prefs.visit, sample: app.source.isMadeUp, active: phase == .active)
        Page(title: t("Clinic visit", "زيارة العيادة", "زيارة العيادة"), bar: false) {
            if app.source.isMadeUp { Notice(t("Sample data", "بيانات للتجربة", "بيانات تجريبية")) }
            visitCard
            questionsCard
            labsCard
            reportLink
        }
        .sheet(item: $editing, content: editor)
        .task(id: schedule) {
            if schedule.active { await scheduleVisit(schedule) }
        }
    }

    private var visitCard: some View {
        Rows(note: visitNote) {
            Button {
                visitDate = app.prefs.visit ?? Calendar.current.date(byAdding: .day, value: 14, to: app.now) ?? app.now
                editing = .visit
            } label: {
                Row(title: S("clinic_visit"), sub: visitLine) { Icon("ic_clock", 18) }
            }
            .buttonStyle(.plain)
        }
    }

    private var visitLine: String {
        guard let visit = app.prefs.visit else { return S("clinic_visit_none") }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: app.now)
        let date = calendar.startOfDay(for: visit)
        let days = calendar.dateComponents([.day], from: today, to: date).day ?? 0
        let label = S("clinic_visit_on", day(visit))
        return days >= 0 ? label + " · " + SP("clinic_in_days", days, days) : label
    }

    private var questionsCard: some View {
        let automatic = Clinic.questions([], labs: app.prefs.labs, today: app.now).compactMap(labQuestion)
        let own = app.prefs.questions
        return Rows(title: S("clinic_questions")) {
            if automatic.isEmpty && own.isEmpty {
                SmallNote(S("clinic_no_questions")).padding(12)
            }
            ForEach(automatic, id: \.self) { text in
                Row(title: text, sub: S("clinic_from_insights")) { EmptyView() }
            }
            ForEach(own.indices, id: \.self) { index in
                ownQuestion(own[index], at: index)
            }
            HStack(spacing: 8) {
                TextField(S("clinic_add_question"), text: $question, axis: .vertical)
                    .font(.body).lineLimit(1...4).frame(minHeight: 44)
                Button(S("clinic_add"), action: addQuestion)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
                    .padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44)
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
        }
    }

    private func labQuestion(_ question: AutoQuestion) -> String? {
        switch question.kind {
        case .hba1cDue: S("q_hba1c_due")
        case .kidneyDue: S("q_kidney_due")
        case .lipidsDue: S("q_lipids_due")
        default: nil
        }
    }

    private func ownQuestion(_ text: String, at index: Int) -> some View {
        Row(title: text) {
            Button(S("supply_remove"), role: .destructive) { removeQuestion(text, at: index) }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Look.red)
                .padding(.horizontal, 4).frame(minWidth: 44, minHeight: 44)
                .buttonStyle(.plain)
        }
        .contextMenu {
            Button(S("supply_remove"), role: .destructive) { removeQuestion(text, at: index) }
        }
    }

    private func addQuestion() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        app.prefs.questions.append(text)
        question = ""
    }

    private func removeQuestion(_ text: String, at index: Int) {
        guard app.prefs.questions.indices.contains(index), app.prefs.questions[index] == text else { return }
        app.prefs.questions.remove(at: index)
    }

    private var labsCard: some View {
        let labs = app.prefs.labs
        let latest = Clinic.latest(labs)
        return Rows(title: S("clinic_labs")) {
            ForEach(LabKind.allCases, id: \.rawValue) { kind in
                labRow(kind, latest: latest[kind], due: Clinic.due(kind, labs: labs, today: app.now))
            }
        }
    }

    private func labRow(_ kind: LabKind, latest: LabResult?, due: Bool) -> some View {
        let detail = latest.map(labLine) ?? S("clinic_lab_none")
        let sub = kind == .cystatinC ? detail + "\n" + S("clinic_cystatin_note") : detail
        return Button { editing = .lab(kind) } label: {
            Row(title: labName(kind), sub: sub) {
                if due { Tag(S("clinic_due"), fill: Look.notice, ink: Look.noticeInk) }
                else { Icon("ic_chevron", 16) }
            }
        }
        .buttonStyle(.plain)
    }

    private var reportLink: some View {
        let available = app.own && !app.source.isMadeUp
        return Button {
            app.sheet = nil
            app.tab = .trends
            app.trends = .report
        } label: {
            IconRow(icon: "ic_doc", title: S("clinic_share")) { Icon("ic_chevron", 16) }
                .background(Look.card, in: .rect(cornerRadius: 26))
        }
        .buttonStyle(.plain).disabled(!available)
    }

    @ViewBuilder private func editor(_ editor: Editor) -> some View {
        switch editor {
        case .visit:
            Sheet(title: S("clinic_visit")) {
                Card {
                    DatePicker(S("clinic_visit"), selection: $visitDate, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().accessibilityLabel(S("clinic_visit"))
                }
                Button(S("entry_save")) {
                    app.prefs.visit = Calendar.current.startOfDay(for: visitDate)
                    editing = nil
                }
                .buttonStyle(BigButton())
            }
        case .lab(let kind):
            let history = app.prefs.labs.filter { $0.kind == kind }.sorted { $0.date > $1.date }.prefix(4)
            ClinicLabEditor(kind: kind, title: labName(kind), today: app.now, history: history.map(labLine)) { result in
                app.prefs.labs.append(result)
                editing = nil
            }
        }
    }

    private func labName(_ kind: LabKind) -> String {
        switch kind {
        case .hba1c: S("lab_hba1c")
        case .creatinine: S("lab_creatinine")
        case .cystatinC: S("lab_cystatin")
        case .egfr: S("lab_egfr")
        case .uacr: S("lab_uacr")
        case .ldl: S("lab_ldl")
        }
    }

    private func labLine(_ result: LabResult) -> String {
        S("clinic_lab_value", amount(result.value), result.kind.unit, day(result.date))
    }

    private func scheduleVisit(_ schedule: VisitSchedule) async {
        let center = UNUserNotificationCenter.current()
        let offsets = [-2, 0]
        let prefix = "settings-clinic-visit-"
        let ids = offsets.map { prefix + String($0) }
        let calendar = Calendar.current
        guard !schedule.sample, let visit = schedule.date else {
            center.removePendingNotificationRequests(withIdentifiers: ids)
            visitNote = nil
            return
        }
        // Date-only visits use 9 a.m. local time for both notifications.
        let dates = offsets.compactMap { offset -> (Int, Date)? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: visit),
                  let at = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date),
                  at > app.now else { return nil }
            return (offset, at)
        }
        guard !dates.isEmpty else {
            center.removePendingNotificationRequests(withIdentifiers: ids)
            visitNote = nil
            return
        }
        let allowed = await Reminders.ask()
        guard !Task.isCancelled else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard allowed else {
            visitNote = t("iPhone notifications are off for Sukoon.", "إشعارات سكون مقفولة على الآيفون.", "إشعارات سكون متوقفة على الآيفون.")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = S("clinic_visit")
        content.body = S("clinic_visit_on", day(visit))
        content.sound = .default
        do {
            for (offset, at) in dates {
                guard !Task.isCancelled else { return }
                let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                try await center.add(UNNotificationRequest(identifier: prefix + String(offset), content: content, trigger: trigger))
            }
            if !Task.isCancelled {
                visitNote = dates.count == 2 ? S("clinic_visit_note") :
                    t("Reminder set for the day of the visit.", "فيه تنبيه يوم الزيارة.", "ضُبط تذكير في يوم الزيارة.")
            }
        } catch {
            if !Task.isCancelled {
                visitNote = t("Couldn’t set the clinic reminders.", "تنبيهات العيادة ما اتظبطتش.", "تعذّر ضبط تذكيرات العيادة.")
            }
        }
    }
}

/// Records a lab value and the date of its result.
private struct ClinicLabEditor: View {
    let kind: LabKind
    let title: String
    let history: [String]
    let save: (LabResult) -> Void
    @State private var value = ""
    @State private var date: Date

    init(kind: LabKind, title: String, today: Date, history: [String], save: @escaping (LabResult) -> Void) {
        self.kind = kind
        self.title = title
        self.history = history
        self.save = save
        _date = State(initialValue: today)
    }

    var body: some View {
        let result = Double(value)
        Sheet(title: title) {
            Rows {
                TextField(kind.unit, text: $value)
                    .font(.body).keyboardType(.decimalPad)
                    .padding(.horizontal, 16).frame(minHeight: 52)
                    .onChange(of: value) { _, text in value = cleaned(text) }
                DatePicker(t("Result date", "تاريخ النتيجة", "تاريخ النتيجة"), selection: $date, displayedComponents: .date)
                    .padding(.horizontal, 16).frame(minHeight: 52)
            }
            ForEach(history.indices, id: \.self) { index in
                SmallNote(history[index])
            }
            Button(S("entry_save")) {
                guard let result, result.isFinite else { return }
                save(LabResult(kind: kind, value: result, date: Calendar.current.startOfDay(for: date)))
            }
            .buttonStyle(BigButton()).disabled(result?.isFinite != true)
        }
    }

    private func cleaned(_ text: String) -> String {
        var number = ""
        for character in text {
            if let digit = character.wholeNumberValue, (0...9).contains(digit) {
                number.append(String(digit))
            } else if (character == "." || character == "," || character == "٫") && !number.contains(".") {
                number.append(".")
            }
            if number.count == 6 { break }
        }
        return number
    }
}
