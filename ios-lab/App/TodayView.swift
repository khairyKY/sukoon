import SukoonCore
import SwiftUI

/// One thing that's on, as a chip under Now's bar.
struct StatusChip: Identifiable {
    var id: String { text }
    let text: String
    var attention = false
    var always = false
    var goal = false
    var action: (@MainActor () -> Void)?

    @MainActor static func all(_ app: AppModel) -> [StatusChip] {
        guard !app.source.isMadeUp else { return [] }
        let m = app.modes, p = app.prefs, now = app.now
        let today: @MainActor () -> Void = { app.sheet = .today }
        var list: [StatusChip] = []
        let iob = InsulinOnBoard.total(app.mine, now: now, action: p.insulin)
        if iob >= 0.05 { list.append(StatusChip(text: S("home_iob", String(format: "%.1f", iob)), always: true)) }
        if let until = app.pausedUntil { list.append(StatusChip(text: S("chip_paused", time(until)), attention: true, action: today)) }
        // The raised low line always shows, whatever Arrange Now hides.
        if m.workingOut { list.append(StatusChip(text: "\(m.workoutUntil.map { S("chip_workout", time($0)) } ?? S("today_workout")) · \(t("low alarm \(app.lowNow.line)", "تنبيه الهبوط \(app.lowNow.line)", "منبّه الانخفاض \(app.lowNow.line)"))", always: true, action: today)) }
        if let until = m.mealWatchUntil { list.append(StatusChip(text: S("chip_meal_watch", time(until)), attention: true, action: today)) }
        if !m.workingOut, m.nightWatch { list.append(StatusChip(text: S("chip_late_low", app.lowNow.line), always: true, action: today)) }
        if m.fastingNow { list.append(StatusChip(text: S("chip_fasting", time(minute: m.fasting.iftar / 60)), action: today)) }
        if m.sick {
            let due = max(app.mine.last { $0.kind == .ketone }?.at ?? .distantPast, m.sickSince!) <= now.addingTimeInterval(-Modes.KETONES_EVERY)
            list.append(StatusChip(text: due ? S("chip_ketones_due") : S("chip_sick"), attention: due, action: today))
        }
        if let targets = Goals.targets(p.profile, p.goal) {
            let stats = todayStats(app.mine, readings: app.feed.readings, now: now).merging(app.own ? Health.shared.today : [:]) { a, _ in a }
            let goal: @MainActor () -> Void = { app.open(.goals) }
            if let kcal = targets.kcal {
                let gym = app.gymToday
                let text = S("chip_kcal", grouped(stats[.kcal] ?? 0), grouped(Double(Goals.dayKcal(kcal, p.goal, gym: gym))))
                list.append(StatusChip(text: p.goal.gymDays.isEmpty ? text : gym ? S("chip_gym_day", text) : S("chip_rest_day", text), goal: true, action: goal))
            }
            if let protein = targets.proteinGrams { list.append(StatusChip(text: S("chip_protein", grouped(stats[.protein] ?? 0), protein), goal: true, action: goal)) }
        }
        return list
    }
}

/// Today: what you switch on for a while.
struct TodaySheet: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        let m = app.modes
        Sheet(title: S("today_title")) {
            part(S("today_pause"), app.pausedUntil.map { S("today_pause_until", time($0)) } ?? S("today_pause_note")) {
                if app.pausedUntil != nil { action(S("today_resume")) { app.pause(nil) } }
            } below: {
                if app.pausedUntil == nil { lengths([30, 60, 120, 240]) { app.pause($0) } }
            }
            part(S("today_workout"), m.workoutUntil.map { S("today_workout_until", time($0), app.lowNow.line) } ?? t("Low alarm at \(Modes.WORKOUT_LOW) until it ends", "تنبيه الهبوط على \(Modes.WORKOUT_LOW) لحد ما يخلص", "منبّه الانخفاض عند \(Modes.WORKOUT_LOW) حتى ينتهي")) {
                if m.workoutUntil != nil { action(S("today_end"), app.endWorkout) }
            } below: {
                if m.workoutUntil == nil {
                    if let advice, let mgDl { Notice(advice(mgDl), fill: Look.notice, ink: Look.noticeInk) }
                    lengths([60, 90, 120], app.startWorkout)
                }
            }
            Rows {
                Switch(S("today_fasting"), sub: m.fasting.on ? S("today_fasting_times", time(minute: m.fasting.suhoorEnds / 60), time(minute: m.fasting.iftar / 60)) : nil, on: $app.prefs.fasting.on)
                Switch(S("today_sick"), sub: ketones, on: Binding(get: { app.prefs.sickSince != nil }, set: { app.prefs.sickSince = $0 ? Date() : nil }))
                if m.sick { Button { app.sheet = .add(.ketone) } label: { Row(title: S("modes_log_ketones")) { Icon("ic_plus", 18) }.foregroundStyle(Look.green) }.buttonStyle(.plain) }
            }
            HStack(spacing: 20) {
                Button(S("today_goal_link")) { app.open(.goals) }
                Button(S("today_why_link")) { app.open(.guide("modes")) }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).frame(minHeight: 44).padding(.horizontal, 4)
        }
        .presentationDetents([.large])
    }

    private var mgDl: Int? { app.feed.isFresh(now: app.now) && !app.source.isMadeUp ? app.feed.readings.last?.mgDl : nil }
    private var advice: ((Int) -> String)? {
        switch Modes.beforeWorkout(mgDl, trend: app.feed.trend(now: app.now).flatMap(TrendDirection.init(code:))) {
        case .carbsAndWait?: { S("before_carbs_wait", $0) }
        case .smallCarbs?: { S("before_small_carbs", $0) }
        case .ketonesFirst?: { S("before_ketones", $0) }
        case nil: nil
        }
    }
    private var ketones: String? {
        guard app.prefs.sickSince != nil, let last = app.mine.last(where: { $0.kind == .ketone }), let mmol = last.value else { return nil }
        return S("today_last_ketones", String(format: "%.1f", mmol), time(last.at))
    }

    private func part(_ title: String, _ line: String?, @ViewBuilder control: () -> some View, @ViewBuilder below: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.body.weight(.semibold)); if let line { Text(line).font(.subheadline).foregroundStyle(Look.sub) } }
                Spacer(minLength: 0)
                control()
            }
            below()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 26))
    }

    private func action(_ label: String, _ run: @escaping () -> Void) -> some View {
        Button(label, action: run).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).padding(.horizontal, 16).frame(minHeight: 44).background(Look.mist, in: .capsule)
    }

    private func lengths(_ minutes: [Int], _ run: @escaping (Int) -> Void) -> some View {
        Flow { ForEach(minutes, id: \.self) { m in Button { run(m) } label: { Pill(choiceLength(m)) }.buttonStyle(.plain) } }
    }
}

/// A choice you tap, on a card.
struct Pill: View {
    let text: String
    var on = false
    init(_ text: String, on: Bool = false) { self.text = text; self.on = on }
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 16).frame(minWidth: 52, minHeight: 44)
            .background(on ? Look.greenFill : Look.sand, in: .capsule).foregroundStyle(on ? .white : Look.ink).contentShape(.capsule).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Several choices on a card, as many to a line as fit.
struct Pills<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var chosen: Value
    var body: some View {
        Flow { ForEach(options, id: \.0) { value, label in Button { withAnimation(Motion.option) { chosen = value } } label: { Pill(label, on: value == chosen) }.buttonStyle(.plain) } }
    }
}

/// "Arrange Now": a switch for each part, and the iPhone's own handles for the order.
struct ArrangeSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    private var layout: NowLayout { NowLayout.decode(app.prefs.nowLayout) }

    var body: some View {
        NavigationStack {
            List {
                Section { ForEach([NowPart.chips, .goal], id: \.self, content: row) } header: { Text(S("now_layout_top")) }
                Section {
                    ForEach(layout.order, id: \.self, content: row).onMove { from, to in
                        var next = layout
                        next.order.move(fromOffsets: from, toOffset: to)
                        app.prefs.nowLayout = next.encode()
                    }
                } header: { Text(S("now_layout_below")) } footer: { Text(S("now_layout_body")) }
                Button(S("now_layout_reset")) { app.prefs.nowLayout = nil }.listRowBackground(Look.card)
            }
            .environment(\.editMode, .constant(.active)).scrollContentBackground(.hidden).background(Look.paper)
            .navigationTitle(S("now_layout_title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(S("entry_close"), systemImage: "xmark") { dismiss() } } }
        }
        .foregroundStyle(Look.ink).tint(Look.green)
    }

    private func row(_ part: NowPart) -> some View {
        Toggle(isOn: Binding(get: { layout.shows(part) }, set: { on in
            var next = layout
            if on { next.hidden.remove(part) } else { next.hidden.insert(part) }
            app.prefs.nowLayout = next.encode()
        })) { VStack(alignment: .leading) { Text(S(part.label)); Text(S(part.what)).font(.subheadline).foregroundStyle(Look.sub) } }
            .tint(Look.plusFill).listRowBackground(Look.card)
    }
}

struct StatsSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    private let groups: [(String, [HomeStat])] = [(S("stats_food"), [.kcal, .carbs, .protein, .fat]), (S("stats_insulin"), [.rapid, .long]), (S("stats_glucose"), [.tir, .average, .lows])]

    var body: some View {
        let picked = app.prefs.homeStats
        Sheet(title: S("stats_title")) {
            SmallNote(picked.count >= MAX_HOME_STATS ? S("stats_full") : S("stats_body"))
            ForEach(groups, id: \.0) { title, stats in
                Rows(title: title) {
                    ForEach(stats, id: \.self) { stat in
                        let on = picked.contains(stat.rawValue)
                        Button {
                            if on { app.prefs.homeStats.removeAll { $0 == stat.rawValue } } else { app.prefs.homeStats.append(stat.rawValue) }
                        } label: {
                            Row(title: stat.label, sub: stat.hint) { Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Look.green : Look.sub) }
                        }
                        .buttonStyle(.plain).disabled(!on && picked.count >= MAX_HOME_STATS).opacity(on || picked.count < MAX_HOME_STATS ? 1 : 0.7).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            Button(S("stats_done", picked.count)) { dismiss() }.buttonStyle(BigButton()).padding(.top, 6)
        }
    }
}
