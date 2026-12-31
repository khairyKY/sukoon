import SukoonCore
import SwiftUI

/// Sets up quiet iPhone reminders and the usual times for meals and checks.
struct RemindersView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var dayKind: DayKind?
    @State private var editing: Clock?
    @State private var clockDate = Date()
    @State private var refused = false

    /// The time currently being edited.
    private enum Clock: Hashable, Identifiable {
        case basal, morning, bedtime, meal(String)

        var id: Self { self }

        var title: String {
            switch self {
            case .basal: S("reminder_basal_pick")
            case .morning: t("Morning summary", "ملخّص الصبح", "ملخّص الصباح")
            case .bedtime: S("checks_bedtime")
            case .meal: S("checks_meal_time")
            }
        }
    }

    /// Restarts the notification check when its inputs change.
    private struct Refresh: Equatable {
        let now: Date
        let prefs: Prefs
        let own: Bool
        let sample: Bool
        let active: Bool
    }

    private var kind: DayKind { dayKind ?? DayKind.of(app.now) }
    private var learned: [String: Int] {
        guard !app.source.isMadeUp, !app.logbookBroken else { return [:] }
        return MealTimes.learned(app.mine, now: app.now)
    }
    private var morningTitle: String { Clock.morning.title }

    var body: some View {
        let refresh = Refresh(now: app.now, prefs: app.prefs, own: app.own,
                              sample: app.source.isMadeUp, active: phase == .active)
        Page(title: t("Reminders", "التنبيهات", "التذكيرات"), bar: false) {
            if app.source.isMadeUp {
                Notice(t("Sample data", "بيانات للتجربة", "بيانات تجريبية"))
            }
            if app.logbookBroken {
                Notice(t("Couldn’t read the logbook.", "السجل ما اتقراش.", "تعذّرت قراءة السجل."))
            }
            if app.own && app.offline {
                SmallNote(t("Couldn’t refresh sensor readings.", "قرايات السينسور ما اتحدّثتش.", "تعذّر تحديث قراءات المستشعر."))
            }
            a23Notice()
            if refused {
                Notice(t("iPhone notifications are off for Sukoon.", "إشعارات سكون مقفولة على الآيفون.", "إشعارات سكون متوقفة على الآيفون."))
            }
            basalCard
            summaryAndFollowUps
            prickCard
            mealCard
            SmallNote(t("Sukoon plans these for the next two days each time you open it.",
                        "سكون بيظبّط التذكيرات دي لليومين الجايين كل ما تفتحه.",
                        "يضبط سكون هذه التذكيرات لليومين القادمين كلما فتحته."))
        }
        .sheet(item: $editing, content: clockSheet)
        .task(id: refresh) {
            if refresh.active { await updateNotifications() }
        }
    }

    private var basalCard: some View {
        let on = app.prefs.basalOn
        let saved = app.prefs.basalMinute
        let usual = app.source.isMadeUp || app.logbookBroken ? nil : BasalReminder.usualMinute(app.mine)
        let start = on ? saved : usual.map { ($0 + 30) % 1440 } ?? 22 * 60
        let line = on ? S("reminder_basal_on", time(minute: saved)) : S("reminder_basal_off")
        return Rows {
            Switch(S("reminder_basal_setting"), sub: line, on: Binding(get: { on }, set: { enabled in
                if enabled { pick(.basal, start) }
                else { app.prefs.basalOn = false }
            }))
            if on {
                Button { pick(.basal, saved) } label: {
                    Row(title: S("reminder_basal_change", time(minute: saved))) { clockIcon }
                }
                .buttonStyle(.plain)
            }
            if let usual {
                SmallNote(S("reminder_basal_usual", time(minute: usual))).padding(12)
            }
            if app.own && !app.logbookBroken && !app.source.isMadeUp { basalDays }
        }
    }

    private var basalDays: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: app.now)
        let days = Set(app.mine.filter { $0.kind == .basal && $0.at <= app.now }
            .map { calendar.startOfDay(for: $0.at) })
        let last = days.contains(today) ? 0 : -1
        let shown = (0..<14).reversed().compactMap {
            calendar.date(byAdding: .day, value: last - $0, to: today)
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(shown, id: \.self) { date in
                    Circle().fill(days.contains(date) ? Look.green : Look.sand)
                        .frame(width: 10, height: 10)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            Text(S("basal_days", shown.filter { days.contains($0) }.count, shown.count))
                .font(.subheadline)
        }
        .padding(16)
    }

    private var summaryAndFollowUps: some View {
        Rows {
            Switch(morningTitle, sub: t("A look back at yesterday.", "نظرة على قرايات امبارح.", "نظرة على قراءات الأمس."),
                   on: asking($app.prefs.morningOn))
            if app.prefs.morningOn {
                Button { pick(.morning, app.prefs.morningMinute) } label: {
                    Row(title: morningTitle) { timeLabel(app.prefs.morningMinute) }
                }
                .buttonStyle(.plain)
            }
            Switch(t("Meal without insulin logged", "وجبة من غير إنسولين متسجّل", "وجبة بلا إنسولين مسجّل"),
                   on: asking($app.prefs.mealReminder))
            Switch(t("Dose check-ins", "متابعة الجرعات", "متابعة الجرعات"),
                   on: asking($app.prefs.doseCheckIns))
        }
    }

    private var prickCard: some View {
        Rows(title: S("checks_section_pricks"), note: S("checks_pricks_note")) {
            Switch(S("checks_before_meals"), on: asking($app.prefs.checks.beforeMeals))
            Switch(S("checks_after_meals"), on: asking($app.prefs.checks.afterMeals))
            bedtimeRow
            Switch(S("checks_after_low"), sub: S("checks_after_low_body"), on: asking($app.prefs.checks.afterLow))
            capRow
        }
    }

    private var bedtimeRow: some View {
        let binding = asking($app.prefs.checks.bedtime)
        let minute = app.prefs.checks.bedtimeMinute
        return HStack(spacing: 4) {
            Button { pick(.bedtime, minute) } label: {
                Row(title: S("checks_bedtime"), sub: time(minute: minute)) { clockIcon }
            }
            .buttonStyle(.plain)
            Toggle(S("checks_bedtime"), isOn: binding)
                .labelsHidden().tint(Look.plusFill).frame(minHeight: 44)
        }
        .padding(.trailing, 16)
    }

    private var capRow: some View {
        let range = CheckSettings.capRange
        let cap = min(max(app.prefs.checks.cap, range.lowerBound), range.upperBound)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(S("checks_cap")).font(.body)
                Text(S("checks_cap_body", range.lowerBound, range.upperBound))
                    .font(.subheadline).foregroundStyle(Look.sub)
            }
            Spacer(minLength: 0)
            RoundButton(icon: "ic_minus", label: S("checks_cap_fewer"), fill: Look.mist, ink: Look.green) {
                app.prefs.checks.cap = cap - 1
            }
            .disabled(cap == range.lowerBound).opacity(cap == range.lowerBound ? 0.4 : 1)
            Text(grouped(Double(cap))).font(Look.figure(22)).monospacedDigit()
            RoundButton(icon: "ic_plus", label: S("checks_cap_more"), fill: Look.mist, ink: Look.green) {
                app.prefs.checks.cap = cap + 1
            }
            .disabled(cap == range.upperBound).opacity(cap == range.upperBound ? 0.4 : 1)
        }
        .padding(16)
    }

    private var mealCard: some View {
        let times = learned
        return Rows(title: S("checks_section_meals"), note: S("checks_meals_note")) {
            Switch(S("checks_meal_missing"), sub: S("checks_meal_missing_body"),
                   on: asking($app.prefs.checks.mealMissing))
            Pills(options: [(DayKind.week, S("checks_week")), (.weekend, S("checks_weekend"))],
                  chosen: Binding(get: { kind }, set: { dayKind = $0 }))
                .padding(.horizontal, 16).padding(.vertical, 8)
            ForEach(reminderSlots, id: \.rawValue) { slot in
                mealRow(slot, learned: times)
            }
        }
    }

    private func mealRow(_ slot: MealSlot, learned: [String: Int]) -> some View {
        let key = CheckSettings.key(kind, slot)
        let fixed = app.prefs.checks.fixed[key]
        let minute = fixed ?? learned[key]
        let status = fixed != nil ? S("checks_set_by_you") : minute != nil ? S("checks_learned") : S("checks_not_yet")
        let canRestore = fixed != nil && learned[key] != nil
        return HStack(spacing: 0) {
            Button { pick(.meal(key), minute ?? 13 * 60) } label: {
                Row(title: mealName(slot), sub: canRestore ? nil : status) { timeLabel(minute) }
            }
            .buttonStyle(.plain)
            if canRestore {
                Button { app.prefs.checks.fixed.removeValue(forKey: key) } label: {
                    Tag(status).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(t("Use the learned time again", "ارجع للميعاد اللي الأبلكيشن اتعلّمه", "استخدم الوقت المتعلّم من جديد"))
                .padding(.trailing, 16)
            }
        }
    }

    private func mealName(_ slot: MealSlot) -> String {
        switch slot {
        case .breakfast: S("checks_breakfast")
        case .lunch: S("checks_lunch")
        default: S("checks_dinner")
        }
    }

    private var clockIcon: some View { Icon("ic_clock", 18) }

    private func timeLabel(_ minute: Int?) -> some View {
        HStack(spacing: 6) {
            Text(minute.map { time(minute: $0) } ?? "–")
                .monospacedDigit().environment(\.layoutDirection, .leftToRight)
            clockIcon
        }
    }

    private func asking(_ binding: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { binding.wrappedValue }, set: { on in
            let wasOn = binding.wrappedValue
            binding.wrappedValue = on
            if on && !wasOn { askForNotifications() }
        })
    }

    private func askForNotifications() {
        guard !app.source.isMadeUp else { return }
        Task {
            refused = !(await Reminders.ask())
            if !refused { await updateNotifications() }
        }
    }

    private func pick(_ clock: Clock, _ minute: Int) {
        let minute = min(max(minute, 0), 1439)
        let calendar = Calendar.current
        clockDate = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: app.now) ?? app.now
        editing = clock
    }

    private func clockSheet(_ clock: Clock) -> some View {
        Sheet(title: clock.title) {
            Card {
                DatePicker(clock.title, selection: $clockDate, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden().accessibilityLabel(clock.title)
            }
            Button(S("reminder_basal_set")) { save(clock) }.buttonStyle(BigButton())
        }
    }

    private func save(_ clock: Clock) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: clockDate)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        switch clock {
        case .basal:
            let wasOn = app.prefs.basalOn
            var prefs = app.prefs
            prefs.basalMinute = minute
            prefs.basalOn = true
            app.prefs = prefs
            if !wasOn { askForNotifications() }
        case .morning: app.prefs.morningMinute = minute
        case .bedtime: app.prefs.checks.bedtimeMinute = minute
        case .meal(let key): app.prefs.checks.fixed[key] = minute
        }
        editing = nil
    }

    private func updateNotifications() async {
        refused = app.own && !app.source.isMadeUp ? await Reminders.refused() : false
        await Reminders.refresh(app)
    }
}
