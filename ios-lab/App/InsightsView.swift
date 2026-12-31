import SukoonCore
import SwiftUI

/// The 14-day digest and the readings behind each finding.
@MainActor
struct InsightsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var snapshot: Snapshot?
    @State private var failed: Scope?
    @State private var retry = 0
    @State private var summaryOpen = false
    @State private var evidenceOpen = false
    @State private var moreOpen = false
    @State private var graphOpen = false

    /// The account and glucose source that a result belongs to.
    private struct Scope: Equatable, Sendable {
        let account, person: UUID?
        let source: SukoonCore.Source
        let own, logbookBroken: Bool
    }

    /// The inputs that can change the digest while this tab is open.
    private struct Request: Equatable, Sendable {
        let scope: Scope
        let latest: Reading?
        let events: [LogEntry]
        let day: Date
        let high, retry: Int
    }

    /// One analysis, with the same readings available for its graph.
    private struct Snapshot: Sendable {
        let scope: Scope
        let readings: [Reading]
        let now: Date
        let insights: [Insight]
        let digest: InsightDigest
        let hasBasal: Bool
    }

    private var scope: Scope {
        Scope(account: app.me, person: app.person?.id, source: app.source,
              own: app.own, logbookBroken: app.own && app.logbookBroken)
    }

    private var request: Request? {
        guard app.prefs.insightsAcknowledged else { return nil }
        if app.source == .cloud, app.person == nil, !app.loaded, !app.offline { return nil }
        let since = app.now.addingTimeInterval(-Double(InsightEngine.windowDays) * 86_400)
        let events = scope.logbookBroken ? [] : app.mine.filter { $0.at > since && $0.at <= app.now }
        return Request(scope: scope, latest: app.feed.readings.last, events: events,
                       day: Calendar.current.startOfDay(for: app.now), high: app.prefs.targetHigh, retry: retry)
    }

    private var current: Snapshot? {
        guard let snapshot, snapshot.scope == scope else { return nil }
        return snapshot
    }

    private var canAct: Bool { app.own && !app.source.isMadeUp }

    var body: some View {
        let wanted = request
        Page(title: S("insights_tab")) {
            if app.source.isMadeUp { sampleNotice }
            else if !app.own {
                Notice(t("Followed readings", "قرايات الشخص اللي بتتابعه", "قراءات الشخص الذي تتابعه"))
            }
            if app.prefs.insightsAcknowledged { unlocked }
            else { acknowledgement }
        }
        .task(id: wanted) { if let wanted { await load(wanted) } }
        .onChange(of: scope) {
            summaryOpen = false
            evidenceOpen = false
            moreOpen = false
            graphOpen = false
        }
        .onChange(of: current?.digest.oneThing?.insight) { evidenceOpen = false }
        .sheet(isPresented: $graphOpen) {
            if let current { graph(current) }
        }
    }

    private var sampleNotice: some View {
        Notice(t("Sample data. Not your glucose.", "بيانات تجريبية. دي مش قرايات سكرك.", "بيانات تجريبية. ليست قراءات سكرك."),
               fill: Look.mist, ink: Look.green)
    }

    private var logScope: String {
        t("Insights only sees meals and insulin logged on this iPhone.",
          "الأنماط بتشوف بس الوجبات والأنسولين اللي اتسجّلوا على الآيفون ده.",
          "تقرأ الأنماط فقط الوجبات والأنسولين المسجّلة على هذا الآيفون.")
    }

    private var acknowledgement: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text(S("insights_ack_title")).font(Look.serif(24)).accessibilityAddTraits(.isHeader)
                Text(S("insights_ack_body")).font(.subheadline)
                SmallNote(logScope)
                Button(S("insights_ack_button")) { app.prefs.insightsAcknowledged = true }
                    .buttonStyle(BigButton())
            }
        }
    }

    @ViewBuilder private var unlocked: some View {
        if scope.logbookBroken {
            Notice(t("Couldn't read the logbook.", "سكون ماقدرش يقرا السجل.", "تعذّرت قراءة السجل."),
                   fill: Look.notice, ink: Look.noticeInk)
        }
        if failed == scope {
            Notice(t("Couldn't load glucose readings.", "سكون ماقدرش يحمّل قرايات السكر.", "تعذّر تحميل قراءات الغلوكوز."),
                   fill: Look.notice, ink: Look.noticeInk)
            Button(t("Try again", "جرّب تاني", "حاول مرة أخرى")) {
                failed = nil
                retry += 1
            }
            .buttonStyle(BigButton())
        } else if let current {
            digest(current)
        } else {
            SmallNote(t("Loading readings…", "بنسحب القرايات…", "جارٍ تحميل القراءات…"))
        }
        SmallNote(logScope)
        SmallNote(S("insights_banner"))
    }

    private func load(_ wanted: Request) async {
        if wanted.scope.source == .cloud, wanted.scope.person == nil, app.offline {
            await app.reload()
            guard !Task.isCancelled, request == wanted else { return }
            if app.offline { failed = wanted.scope; return }
        }
        do {
            let history = try await app.readings(days: 14)
            guard !Task.isCancelled, request == wanted else { return }
            let recent = app.feed.readings
            let now = app.now
            let zone = TimeZone.current

            let result = await Task.detached(priority: .userInitiated) {
                let byTime = Dictionary((history + recent).map { ($0.at, $0) }, uniquingKeysWith: { _, new in new })
                let since = now.addingTimeInterval(-Double(InsightEngine.windowDays) * 86_400)
                let readings = byTime.values.filter { $0.at > since && $0.at <= now }.sorted { $0.at < $1.at }
                let events = wanted.events
                var insights = InsightEngine.analyze(readings, allEvents: events, now: now, timeZone: zone, high: wanted.high)
                if !wanted.scope.own || wanted.scope.logbookBroken {
                    insights.removeAll {
                        switch $0 {
                        case .basalDrift, .dawnRise: return true
                        default: return false
                        }
                    }
                }
                let digest = InsightDigestBuilder.build(insights, events: events, now: now, timeZone: zone)
                return Snapshot(scope: wanted.scope, readings: readings, now: now, insights: insights,
                                digest: digest, hasBasal: events.contains { $0.kind == .basal })
            }.value
            guard !Task.isCancelled, request == wanted else { return }
            snapshot = result
            failed = nil
        } catch {
            if !Task.isCancelled, request == wanted { failed = wanted.scope }
        }
    }

    @ViewBuilder private func digest(_ result: Snapshot) -> some View {
        let digest = result.digest
        fourteenDays(result)
        if let finding = digest.oneThing {
            oneThing(finding, in: result)
        } else if let need = digest.notEnough {
            switch need {
            case .readings: notEnough(need, in: result)
            case .meals:
                if app.own && !scope.logbookBroken { notEnough(need, in: result) }
                else { calm }
            }
        } else {
            calm
        }
        if !digest.alsoWorth.isEmpty {
            findingRows(digest.alsoWorth, title: S("in2_also"), in: result)
        }
        if !digest.more.isEmpty {
            let label = moreOpen ? S("in2_less") : SP("in2_more", digest.more.count, digest.more.count)
            Button {
                withAnimation(revealAnimation(reduceMotion)) { moreOpen.toggle() }
            } label: {
                Row(title: label) { InsightChevron(open: moreOpen, vertical: true) }
                    .foregroundStyle(Look.green)
            }
            .buttonStyle(.plain)
            if moreOpen { findingRows(digest.more, in: result) }
        }
    }

    private func fourteenDays(_ result: Snapshot) -> some View {
        Rows {
            if let targets = result.digest.targets {
                Button {
                    withAnimation(revealAnimation(reduceMotion)) { summaryOpen.toggle() }
                } label: {
                    rangeLine(result.digest)
                }
                .buttonStyle(.plain)
                if summaryOpen {
                    VStack(spacing: 8) {
                        InsightDetail(insight: .targets(targets))
                        if let week = result.insights.first(where: {
                            if case .weekOverWeek = $0 { return true }
                            return false
                        }) {
                            InsightDetail(insight: week)
                        }
                    }
                    .padding(8).background(Look.paper)
                }
            } else {
                rangeLine(result.digest)
            }
        }
    }

    private func rangeLine(_ digest: InsightDigest) -> some View {
        HStack(spacing: 10) {
            Text(S("in2_days_label", digest.days)).font(.footnote).foregroundStyle(Look.sub)
            Text(digest.inRange.map { S("in2_in_range", $0) } ?? "–")
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
            if let change = digest.inRangeChange, change != 0 {
                Tag(change > 0 ? "↑ \(change)" : "↓ \(-change)",
                    fill: change > 0 ? Look.mist : Look.notice, ink: change > 0 ? Look.range : Look.amber)
                    .environment(\.layoutDirection, .leftToRight)
            }
            if digest.targets != nil { InsightChevron(open: summaryOpen) }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 50)
        .contentShape(.rect).accessibilityElement(children: .combine)
    }

    private func oneThing(_ finding: Finding, in result: Snapshot) -> some View {
        let words = findingWords(finding, hasBasal: result.hasBasal)
        let related = relatedInsights(finding, result.insights)
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(S("in2_one_thing"))
                Text(words.title).font(Look.serif(24)).accessibilityAddTraits(.isHeader)
                Button {
                    withAnimation(revealAnimation(reduceMotion)) { evidenceOpen.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text(words.evidence).font(.subheadline).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        InsightChevron(open: evidenceOpen)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).foregroundStyle(Look.sub)
                if canAct { primaryAction(finding) }
                if evidenceOpen { insightDetails(related).padding(4).background(Look.paper, in: .rect(cornerRadius: 26)) }
            }
        }
    }

    private func findingRows(_ findings: [Finding], title: String? = nil, in result: Snapshot) -> some View {
        Rows(title: title) {
            ForEach(Array(findings.enumerated()), id: \.offset) { _, finding in
                InsightFindingRow(finding: finding, hasBasal: result.hasBasal,
                                  related: relatedInsights(finding, result.insights))
            }
        }
    }

    private func notEnough(_ need: NotEnough, in result: Snapshot) -> some View {
        let words = progressWords(need)
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(S("in2_not_enough"))
                Text(words.title).font(Look.serif(24))
                HStack(spacing: 4) {
                    ForEach(0..<words.needed, id: \.self) { index in
                        Capsule().fill(index < words.days ? Look.plusFill : Look.line).frame(height: 6)
                    }
                }
                .accessibilityHidden(true)
                SmallNote(words.progress)
                if case .readings = need, words.days >= words.needed,
                   let first = result.insights.first, case .notEnoughData(let days, let coverage) = first {
                    SmallNote(S("insight_nodata_body", days, coverage))
                }
                if case .meals = need, canAct {
                    Button {
                        app.sheet = .add(.carb)
                    } label: {
                        HStack(spacing: 8) { Icon("ic_food", 18); Text(S("in2_log_meal")) }
                    }
                    .buttonStyle(BigButton())
                }
                SmallNote(S("in2_need_note"))
            }
        }
    }

    private func progressWords(_ need: NotEnough) -> (title: String, progress: String, days: Int, needed: Int) {
        switch need {
        case .readings(let days, let needed):
            return (S("in2_need_readings", needed), S("in2_need_readings_progress", days, needed), days, needed)
        case .meals(let days, let needed):
            return (S("in2_need_meals", needed), S("in2_need_meals_progress", days, needed), days, needed)
        }
    }

    private var calm: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(S("in2_one_thing"))
                Text(S("in2_calm")).font(Look.serif(24))
                SmallNote(S("in2_calm_body"))
            }
        }
    }

    private func primaryAction(_ finding: Finding) -> some View {
        let inEffect = InEffect(goingLow: app.prefs.alarms.goingLowEnabled, workoutCheck: app.prefs.afterWorkoutCheck)
        let offered = finding.actions.filter { action($0) != nil }
        let chosen = offered.first { $0.applies(on: inEffect) } ?? .lookAt
        let alreadyOn = chosen == .lookAt && offered.first.map { !$0.applies(on: inEffect) } == true
        return VStack(alignment: .leading, spacing: 6) {
            if let step = action(chosen) {
                Button(step.title, action: step.run).buttonStyle(BigButton())
                SmallNote(alreadyOn ? S("in2_cap_already") : step.caption)
                if chosen == .turnOnGoingLow { a23Notice() }
            }
        }
    }

    private func action(_ kind: InsightAction) -> (title: String, caption: String, run: @MainActor () -> Void)? {
        switch kind {
        case .turnOnGoingLow:
            return (S("in2_act_going_low"),
                    t("Opens Alarm settings.", "بيفتح إعدادات التنبيهات.", "يفتح إعدادات المنبّهات."),
                    { app.open(.alarms) })
        case .turnOnWorkoutCheck:
            return (S("in2_act_workout"), S("in2_cap_workout"), { app.prefs.afterWorkoutCheck = true })
        case .logInsulin:
            return (S("in2_act_log_insulin"),
                    t("Choose a meal in your logbook to record insulin you already took.",
                      "اختار وجبة من السجل وسجّل الأنسولين اللي أخدته.",
                      "اختر وجبة من السجل لتسجيل الأنسولين الذي أخذته."),
                    { app.trends = .logbook })
        case .report:
            return (S("in2_act_report"), S("in2_cap_report"), { app.trends = .report })
        case .lookAt:
            return (S("in2_act_look"), S("in2_cap_look"), { graphOpen = true })
        default:
            return nil
        }
    }

    private func graph(_ result: Snapshot) -> some View {
        let from = result.now.addingTimeInterval(-14 * 86_400)
        return Sheet(title: t("Graph", "الرسم", "الرسم البياني")) {
            if app.source.isMadeUp { sampleNotice }
            Card(title: t("Last 14 days", "آخر ١٤ يوم", "آخر ١٤ يومًا")) {
                GlucoseChart(readings: result.readings, from: from, to: result.now, pricks: app.pricks, axes: true)
                    .frame(height: 260)
            }
        }
        .presentationDetents([.large])
    }
}

/// One finding, with its full explanation revealed below the row.
private struct InsightFindingRow: View {
    let finding: Finding
    let hasBasal: Bool
    let related: [Insight]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = false

    var body: some View {
        let words = findingWords(finding, hasBasal: hasBasal)
        VStack(spacing: 0) {
            Button {
                withAnimation(revealAnimation(reduceMotion)) { open.toggle() }
            } label: {
                Row(title: words.title, sub: words.evidence) { InsightChevron(open: open) }
            }
            .buttonStyle(.plain)
            if open { insightDetails(related).padding(8).background(Look.paper) }
        }
        .onChange(of: finding.insight) { open = false }
    }
}

/// A chevron that points with the text when closed and down when opened.
private struct InsightChevron: View {
    let open: Bool
    var vertical = false
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Icon("ic_chevron", 16)
            .scaleEffect(x: !vertical && !open && direction == .rightToLeft ? -1 : 1, y: 1)
            .rotationEffect(.degrees(vertical && open ? -90 : vertical || open ? 90 : 0))
            .foregroundStyle(Look.sub)
    }
}

private func revealAnimation(_ reduced: Bool) -> Animation {
    reduced ? .easeInOut(duration: 0.12) : .snappy
}

private func relatedInsights(_ finding: Finding, _ insights: [Insight]) -> [Insight] {
    guard case .lowsStory = finding.insight else { return [finding.insight] }
    let related = insights.filter {
        switch $0 {
        case .recurringLows, .nights, .stacking, .activityLows, .rebounds: return true
        default: return false
        }
    }
    if !related.isEmpty { return related }
    return insights.filter {
        if case .targets = $0 { return true }
        return false
    }
}

private func insightDetails(_ insights: [Insight]) -> some View {
    VStack(spacing: 8) {
        ForEach(insights.indices, id: \.self) { index in InsightDetail(insight: insights[index]) }
    }
}

private func findingWords(_ finding: Finding, hasBasal: Bool) -> (title: String, evidence: String) {
    let insight = finding.insight
    let good = insight.level == SukoonCore.Level.good
    switch insight {
    case .lowsStory(let story):
        let title: String
        if let r = story.recurring {
            title = S("in2_lows_cluster", insightHour(r.fromHour), insightHour(r.toHour))
        } else if story.nightsWithLows >= 2 {
            title = S("in2_lows_nights", story.nightsWithLows, story.nights)
        } else if story.totalLows > 0 {
            title = S("in2_lows_count", story.totalLows)
        } else {
            title = S("in2_lows_often")
        }
        let base = story.recurring.map { S("in2_ev_days", $0.days) }
            ?? (story.totalLows > 0 ? S("in2_ev_lows", story.totalLows) : S("in2_ev_goal"))
        let cause: String? = switch story.cause {
        case .workouts?: S("in2_cause_workouts")
        case .stacking?: S("in2_cause_stacking")
        case nil: nil
        }
        return (title, cause.map { "\(base) · \($0)" } ?? base)
    case .mealOutcomes(let meal):
        let slot = insightSlot(meal.slot)
        let title: String
        if meal.lowWithin4h >= 2 {
            title = S("in2_meal_low", meal.lowWithin4h, meal.meals, slot.lowercased())
        } else {
            title = S(finding.priority >= 60 ? "in2_meal_hard" : "in2_meal_rise", slot, meal.averagePeak)
        }
        return (title, S("in2_ev_meals", meal.meals))
    case .recurringHighs(let from, let to, let days):
        return (S("in2_highs", insightHour(from), insightHour(to)), S("in2_ev_percent_days", days))
    case .rebounds(let count, let lows):
        return (S("in2_rebound"), S("in2_ev_of_lows", count, lows))
    case .basalDrift(let nights, let drifting, let drift):
        let title = good ? S(hasBasal ? "in2_basal_ok" : "in2_nights_ok") : overnightDrift(drift)
        return (title, S("in2_ev_basal", drifting, nights))
    case .basalHabits(let logged, let days, let spread, let unlogged, let usual):
        let title: String
        if let unlogged, usual > 0, days - logged >= 2 { title = basalComparison(unlogged, usual) }
        else if spread > 180 { title = S("in2_basal_spread", spread / 60) }
        else { title = S("in2_basal_steady") }
        return (title, S("in2_ev_basal_days", logged, days))
    case .activityEffects(let kinds):
        guard let kind = kinds.first else { return (S("insight_effects_title"), "") }
        return (S("in2_activity", kind.kind, signedInsight(kind.change)), S("in2_ev_activity", kind.count))
    case .lowTreatments(let lows, let grams, _, let rebounds):
        return (S("in2_treatments", grams), S("in2_ev_of_lows", rebounds, lows))
    case .meterAgreement(let checks, let agree, _):
        return (S(good ? "in2_meter_ok" : "in2_meter_off"), S("in2_ev_checks", agree, checks))
    case .dawnRise(let count, let nights, let rise):
        return (S("in2_dawn", rise), S("in2_ev_mornings", count, nights))
    case .variability(let cv):
        return (S(good ? "in2_cv_ok" : "in2_cv_high"), S("in2_ev_cv", cv))
    case .rotation(let site, let count, let total, _):
        return (S("in2_rotation", insightSite(site), count, total), S("in2_ev_rotation"))
    case .richMeals(_, _, _, _, let rich, let lean):
        return (S("in2_rich"), S("in2_ev_rich", signedInsight(rich), signedInsight(lean)))
    case .preBolus(let early, let late, let earlyRise, let lateRise):
        return (S("in2_prebolus", earlyRise, lateRise), S("in2_ev_prebolus", early, late))
    case .carbDays(let higher, let lower, let split, let days):
        return (S("in2_carbdays", higher, lower), S("in2_ev_carbdays", split, days))
    case .carbResponse(let slots, let peak):
        let title = slots.max(by: { $0.per10g < $1.per10g }).map { S("in2_carb_response", insightSlot($0.slot)) }
        return (title ?? S("insight_carb_title"), S("in2_ev_peak", peak))
    case .nights(let inRange, let nights, let lows):
        let title = lows >= 2 ? S("in2_lows_nights", lows, nights) : S("in2_nights_ok")
        return (title, S("in2_ev_nights", inRange, nights))
    case .notEnoughData, .targets, .recurringLows, .stacking, .weekOverWeek, .activityLows:
        return (detailWords(insight)?.title ?? S("insights_title"), "")
    }
}

/// One expanded observation, including its numbers and source.
private struct InsightDetail: View {
    let insight: Insight
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch insight {
        case .targets(let targets): targetCard(targets)
        case .weekOverWeek(let range, let before, let mean, let meanBefore, let lows, let lowsBefore):
            weekCard(range, before, mean, meanBefore, lows, lowsBefore)
        case .carbResponse(let slots, let peak): carbCard(slots, peak: peak)
        default:
            if let words = detailWords(insight) { textCard(words) }
        }
    }

    private func card<Content: View>(_ title: String, source: String?, @ViewBuilder content: () -> Content) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(insightColor(insight.level)).frame(width: 8, height: 8).padding(.top, 7)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    content()
                    if let source { SmallNote(S("insight_source", source)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func textCard(_ words: DetailWords) -> some View {
        card(words.title, source: words.source) {
            ForEach(words.lines.indices, id: \.self) { index in
                Text(words.lines[index]).font(.subheadline)
            }
            if let note = words.note { SmallNote(note) }
            if let discuss = words.discuss {
                Eyebrow(S("insight_discuss_label"))
                Text(discuss).font(.subheadline)
            }
        }
    }

    private func targetCard(_ targets: Insight.Targets) -> some View {
        card(S("insight_tir_title", targets.days), source: S("insight_src_tir")) {
            target(S("insight_tir_in_range"), targets.inRange, S("insight_goal_over", 70), targets.metInRange)
            if let own = targets.inYourRange, let high = targets.yourHigh {
                Text(S("insight_tir_yours", high, own)).font(.subheadline)
            }
            target(S("insight_tir_below70"), targets.below70, S("insight_goal_under", 4), targets.metBelow70)
            target(S("insight_tir_below54"), targets.below54, S("insight_goal_under", 1), targets.metBelow54)
            target(S("insight_tir_above180"), targets.above180, S("insight_goal_under", 25), targets.metAbove180)
            target(S("insight_tir_above250"), targets.above250, S("insight_goal_under", 5), targets.metAbove250)
            Text(S("insight_tir_mean", targets.meanMgDl, amount(targets.gmiPercent))).font(.subheadline)
            if targets.days < 14 || targets.coveragePercent < 70 {
                SmallNote(S("insight_tir_coverage", targets.days, targets.coveragePercent))
            }
        }
    }

    private func target(_ label: String, _ percent: Int, _ goal: String, _ met: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(percent)%").fontWeight(.semibold).foregroundStyle(met ? Look.range : Look.red)
                .environment(\.layoutDirection, .leftToRight)
            Text(goal).font(.footnote).foregroundStyle(Look.sub)
        }
        .font(.subheadline).accessibilityElement(children: .combine)
    }

    private func weekCard(_ range: Int, _ before: Int, _ mean: Int, _ meanBefore: Int, _ lows: Int, _ lowsBefore: Int) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return card(S("insight_week_title"), source: S("insight_src_tir")) {
            layout {
                comparison(S("insight_week_in_range"), "\(range)%", range - before, higherIsBetter: true)
                comparison(S("insight_week_average"), "\(mean)", mean - meanBefore, higherIsBetter: false)
                comparison(S("insight_week_lows"), "\(lows)", lows - lowsBefore, higherIsBetter: false)
            }
        }
    }

    private func comparison(_ label: String, _ value: String, _ delta: Int, higherIsBetter: Bool) -> some View {
        let better = higherIsBetter ? delta > 0 : delta < 0
        return VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.footnote).foregroundStyle(Look.sub)
            Text(value).font(Look.figure(26)).environment(\.layoutDirection, .leftToRight)
            Text(delta == 0 ? "±0" : signedInsight(delta))
                .font(.footnote.weight(.semibold)).foregroundStyle(delta == 0 ? Look.sub : better ? Look.range : Look.red)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func carbCard(_ slots: [Insight.SlotRise], peak: Int) -> some View {
        let top = slots.max { $0.per10g < $1.per10g }
        let bottom = slots.min { $0.per10g < $1.per10g }
        let title: String
        if let top, let bottom, top.per10g >= bottom.per10g * 3 / 2, top.per10g - bottom.per10g >= 5 {
            title = S("insight_carb_title_slot", insightSlot(top.slot).lowercased())
        } else {
            title = S("insight_carb_title")
        }
        return card(title, source: S("insight_src_carb")) {
            Text(S("insight_carb_body")).font(.subheadline)
            ForEach(slots, id: \.slot) { slot in
                carbBar(slot, maximum: max(top?.per10g ?? 1, 1), highest: slot == top && slots.count > 1)
            }
            SmallNote(S("insight_carb_peak", peak))
        }
    }

    private func carbBar(_ slot: Insight.SlotRise, maximum: Int, highest: Bool) -> some View {
        let fraction = max(0.05, Double(max(slot.per10g, 1)) / Double(maximum))
        return HStack(spacing: 8) {
            Text(insightSlot(slot.slot)).foregroundStyle(Look.sub)
            GeometryReader { size in
                Capsule().fill(highest ? Look.amberFill : Look.rangeFill)
                    .frame(width: size.size.width * CGFloat(fraction))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minWidth: 16, idealWidth: 72, maxWidth: 100, minHeight: 10, idealHeight: 10, maxHeight: 10)
            .environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
            Text(signedInsight(slot.per10g)).fontWeight(.semibold).environment(\.layoutDirection, .leftToRight)
        }
        .font(.subheadline).accessibilityElement(children: .combine)
    }
}

/// The text shown below a finding when it is expanded.
private struct DetailWords {
    let title: String
    let lines: [String]
    let source: String?
    var note: String? = nil
    var discuss: String? = nil
}

private func detailWords(_ insight: Insight) -> DetailWords? {
    let level: SukoonCore.Level = insight.level
    switch insight {
    case .notEnoughData(let days, let coverage):
        return DetailWords(title: S("insight_nodata_title"), lines: [S("insight_nodata_body", days, coverage)], source: nil)
    case .variability(let cv):
        let line = S(level == .good ? "insight_cv_good" : "insight_cv_high", cv)
        return DetailWords(title: S("insight_cv_title"), lines: [line], source: S("insight_src_cv"))
    case .recurringLows(let lows):
        let title = S("insight_lows_title", insightHour(lows.fromHour), insightHour(lows.toHour))
        let line = S("insight_lows_body", lows.days, lows.episodes, lows.totalEpisodes)
        return DetailWords(title: title, lines: [line], source: S("insight_src_lows"))
    case .recurringHighs(let from, let to, let days):
        let title = S("insight_highs_title", insightHour(from), insightHour(to))
        return DetailWords(title: title, lines: [S("insight_highs_body", days)], source: S("insight_src_tir"))
    case .dawnRise(let count, let nights, let rise):
        let line = S("insight_dawn_body", count, nights, rise)
        return DetailWords(title: S("insight_dawn_title"), lines: [line], source: S("insight_src_dawn"))
    case .mealOutcomes(let meal):
        let title = S("insight_meal_title", insightSlot(meal.slot), meal.meals)
        let line = S("insight_meal_body", meal.highAt2h, meal.meals, meal.lowWithin4h, meal.averageRise)
        return DetailWords(title: title, lines: [line], source: S("insight_src_meal"))
    case .preBolus(let early, let late, let earlyRise, let lateRise):
        let line = S("insight_prebolus_body", earlyRise, early, lateRise, late)
        return DetailWords(title: S("insight_prebolus_title"), lines: [line], source: S("insight_src_prebolus"))
    case .stacking(let count, let lows):
        let line = S("insight_stacking_body", count, lows)
        return DetailWords(title: S("insight_stacking_title"), lines: [line], source: S("insight_src_stacking"))
    case .richMeals(let rich, _, let richPeak, let leanPeak, let richAt4h, let leanAt4h):
        let line = S("insight_rich_body", richPeak, leanPeak, signedInsight(richAt4h), signedInsight(leanAt4h), rich)
        return DetailWords(title: S("insight_rich_title"), lines: [line], source: S("insight_src_rich"))
    case .rebounds(let count, let lows):
        return DetailWords(title: S("insight_rebound_title"), lines: [S("insight_rebound_body", count, lows)],
                           source: S("insight_src_rebound"), discuss: S("insight_rebound_discuss"))
    case .lowTreatments(let lows, let grams, let seconds, let rebounds):
        let line = S("insight_treatments_body", lows, grams, seconds, rebounds)
        return DetailWords(title: S("insight_treatments_title"), lines: [line], source: S("insight_src_treatments"),
                           discuss: level == .attention ? S("insight_rebound_discuss") : nil)
    case .basalDrift(let nights, let drifting, let drift):
        let line = S("insight_basal_body", nights, signedInsight(drift), drifting)
        return DetailWords(title: S("insight_basal_title"), lines: [line], source: S("insight_src_basal"))
    case .basalHabits(let logged, let days, let spread, let unlogged, let usual):
        var lines = [S("insight_basal_habits_body", logged, days, spread / 60, spread % 60)]
        if let unlogged, usual > 0 { lines.append(basalComparison(unlogged, usual)) }
        return DetailWords(title: S("insight_basal_habits_title"), lines: lines, source: S("basal_late_source"))
    case .activityEffects(let kinds):
        let lines = kinds.map { kind in
            let line = S("insight_activity_line", kind.kind, kind.count, signedInsight(kind.change))
            guard let night = kind.nightLowest, let other = kind.otherNightsLowest else { return line }
            return line + " " + S("insight_activity_night", night, other)
        }
        return DetailWords(title: S("insight_effects_title"), lines: lines, source: S("insight_src_activity"))
    case .activityLows(let count, let workouts, let overnight):
        let line = S("insight_activity_body", count, workouts, overnight)
        return DetailWords(title: S("insight_activity_title"), lines: [line], source: S("insight_src_activity"))
    case .nights(let inRange, let nights, let lows):
        let line = S("insight_nights_body", inRange, nights, lows)
        return DetailWords(title: S("insight_nights_title"), lines: [line], source: S("insight_src_lows"),
                           discuss: level == .attention ? S("insight_nights_discuss") : nil)
    case .carbDays(let higher, let lower, let split, let days):
        let line = S("insight_carbdays_body", split, higher, lower, days)
        return DetailWords(title: S("insight_carbdays_title"), lines: [line], source: S("insight_src_carbdays"),
                           discuss: level == .attention ? S("insight_carbdays_discuss") : nil)
    case .meterAgreement(let checks, let agree, let difference):
        let bias: String
        if difference > 2 { bias = S("insight_meter_higher", difference) }
        else if difference < -2 { bias = S("insight_meter_lower", -difference) }
        else { bias = S("insight_meter_same") }
        return DetailWords(title: S("insight_meter_title"), lines: [S("insight_meter_body", agree, checks), bias],
                           source: S("insight_src_meter"), note: S("insight_meter_note"),
                           discuss: level == .good ? nil : S("insight_meter_discuss"))
    case .rotation(let site, let count, let total, let longActing):
        let type = longActing ? t("Long-acting", "طويل المفعول", "طويل المفعول") : t("Rapid-acting", "سريع المفعول", "سريع المفعول")
        let line = S("insight_rotation_body", insightSite(site), count, total, type)
        return DetailWords(title: S("insight_rotation_title"), lines: [line], source: S("insight_src_rotation"),
                           discuss: S("insight_rotation_discuss"))
    case .targets, .weekOverWeek, .carbResponse, .lowsStory:
        return nil
    }
}

private func insightColor(_ level: SukoonCore.Level) -> Color {
    switch level {
    case .good: Look.range
    case .info: Look.sub
    case .attention: Look.amber
    case .urgent: Look.red
    }
}

private func insightHour(_ hour: Int) -> String { time(minute: min(max(hour, 0), 23) * 60) }

private func signedInsight(_ value: Int) -> String { value < 0 ? "−\(-value)" : "+\(value)" }

private func insightSlot(_ slot: MealSlot) -> String {
    switch slot {
    case .breakfast: S("meal_breakfast")
    case .lunch: S("meal_lunch")
    case .dinner: S("meal_dinner")
    case .late: S("meal_late")
    }
}

private func overnightDrift(_ drift: Int) -> String {
    if drift > 0 {
        return t("Your glucose rises about \(drift) overnight without logged food or rapid insulin.",
                 "السكر بيطلع حوالي \(drift) بالليل من غير أكل أو أنسولين سريع متسجّل.",
                 "يرتفع الغلوكوز بنحو \(drift) ليلًا في غياب طعام أو أنسولين سريع مسجّل.")
    }
    return t("Your glucose falls about \(abs(drift)) overnight without logged food or rapid insulin.",
             "السكر بينزل حوالي \(abs(drift)) بالليل من غير أكل أو أنسولين سريع متسجّل.",
             "ينخفض الغلوكوز بنحو \(abs(drift)) ليلًا في غياب طعام أو أنسولين سريع مسجّل.")
}

private func basalComparison(_ unlogged: Int, _ logged: Int) -> String {
    t("Glucose averaged \(unlogged) over 24 hours when no long-acting insulin was logged, and \(logged) when it was logged.",
      "متوسط السكر في ٢٤ ساعة كان \(unlogged) لما الأنسولين طويل المفعول ما اتسجّلش، و\(logged) لما اتسجّل.",
      "بلغ متوسط الغلوكوز خلال ٢٤ ساعة \(unlogged) عند غياب سجل للأنسولين طويل المفعول، و\(logged) عند تسجيله.")
}

private func insightSite(_ site: InjectionSite) -> String {
    let name = String(describing: site).lowercased().filter { $0.isLetter }
    switch name {
    case "abdomenleft", "leftabdomen": return t("Left abdomen", "شمال البطن", "يسار البطن")
    case "abdomenright", "rightabdomen": return t("Right abdomen", "يمين البطن", "يمين البطن")
    case "thighleft", "leftthigh": return t("Left thigh", "الفخذ الشمال", "الفخذ الأيسر")
    case "thighright", "rightthigh": return t("Right thigh", "الفخذ اليمين", "الفخذ الأيمن")
    case "armleft", "leftarm", "upperarmleft", "leftupperarm": return t("Left upper arm", "العضد الشمال", "العضد الأيسر")
    case "armright", "rightarm", "upperarmright", "rightupperarm": return t("Right upper arm", "العضد اليمين", "العضد الأيمن")
    case "buttockleft", "leftbuttock", "gluteleft", "leftglute": return t("Left buttock", "المقعدة من الشمال", "الألية اليسرى")
    case "buttockright", "rightbuttock", "gluteright", "rightglute": return t("Right buttock", "المقعدة من اليمين", "الألية اليمنى")
    default: return t("One injection site", "مكان حقن واحد", "موضع حقن واحد")
    }
}
