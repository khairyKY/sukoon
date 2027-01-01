import SukoonCore
import SwiftUI

// Beta: suggested rapid doses. The maths and every limit are in Core/Dose.swift, tested against Android's own answers.
// A number shows only after you've just said that all the rapid insulin is in this iPhone's logbook.

extension AppModel {
    private var mineToDose: Bool { own && !logbookBroken }
    var glucoseNow: FingerPricks.Current? {
        mineToDose && !source.isMadeUp ? DoseGate.current(feed.readings, mine, now: now) : nil
    }

    func doseAnswer(carbs: Double?, meal: LogEntry?) -> DoseAnswer? {
        DoseGate.answer(prefs.dose, carbs: carbs, meal: meal, own: mineToDose, madeUp: source.isMadeUp, readings: feed.readings, entries: mine, action: prefs.insulin, confirmed: allLogged,
                        change: Modes.doseChange(modes, now: now, mealAt: carbs == nil ? nil : meal?.at ?? now, afterWorkoutCutPercent: prefs.afterWorkoutCut), now: now)
    }
    /// Why no number may show at all now.
    var doseHold: DoseAnswer? {
        DoseGate.hold(prefs.dose.sanitized(), own: mineToDose, madeUp: source.isMadeUp, readings: feed.readings, entries: mine, action: prefs.insulin, confirmed: allLogged, now: now)
    }
    func sayAllLogged() {
        look()
        allLogged = InsulinConfirmed(at: now, entries: mine, action: prefs.insulin)
    }

    /// The rapid insulin a meal had: how much, and when the last of it was taken.
    func hadInsulin(_ meal: LogEntry) -> (units: Double, at: Date, doses: [LogEntry])? {
        guard meal.kind == .carb, !meal.treatment, !source.isMadeUp else { return nil }
        let doses = MealChange.doses(for: meal, mine)
        return doses.map(\.at).max().map { (doses.reduce(0) { $0 + ($1.value ?? 0) }, $0, doses) }
    }
    /// A meal whose carbs changed after its insulin; nil when it makes no difference.
    func mealGap(_ meal: LogEntry, planned: Double) -> MealGap? {
        look()
        guard let had = hadInsulin(meal) else { return nil }
        let s = prefs.dose.sanitized(), slot = InsightEngine.slotFor(hour: Calendar.current.component(.hour, from: meal.at))
        return MealChange.assess(planned: planned, eaten: meal.value ?? 0, dose: had.units, doseAt: had.at, mealAt: meal.at, now: now, 
                                 // Ate less and no ratio set: what you took for the planned carbs says how much each unit was for. A top-up never comes from that.
                                 ratio: s[slot] ?? ((meal.value ?? 0) < planned && had.units > 0 ? planned / had.units : nil), factor: s.correctionFactor,
                                 glucose: glucoseNow?.mgDl, action: prefs.insulin, step: s.step, lowSince2h: DoseGate.lowAt(feed.readings, mine, now: now) != nil)
    }
    func watchMeal(until: Date) {
        prefs.mealWatchStart = Date()
        prefs.mealWatchUntil = min(until, Date().addingTimeInterval(5 * 3600))
        tick()
    }

    /// Reads the last 30 days of meals. It changes nothing: every learned number waits for your own Use.
    func learn() async {
        guard mineToDose, !source.isMadeUp, let since = prefs.learnFrom else { learned = nil; return }
        let who = person?.id
        guard let readings = try? await readings(days: 30), who == person?.id else { return }
        // Insulin from just before that day may be missing, so its first meals don't count either.
        let action = prefs.insulin.sanitized(), from = since.addingTimeInterval(Double(action.durationMinutes * 60)), events = mine, factor = prefs.dose.sanitized().correctionFactor
        let report = await Task.detached(priority: .utility) { RatioLearner.report(readings, events, factor: factor, action: action, from: from) }.value
        if who == person?.id, own { learned = report }
    }
}

func mealName(_ slot: MealSlot) -> String {
    switch slot {
    case .breakfast: S("meal_breakfast")
    case .lunch: S("meal_lunch")
    case .dinner: S("meal_dinner")
    case .late: S("meal_late")
    }
}
private func units(_ x: Double) -> String { "\(amount(x)) \(LogEntry.Kind.insulin.unit)" }

// MARK: the dose line

/// Under the amounts while you add a meal or insulin: the suggestion with its maths, or why there is none.
struct DoseLine: View {
    @EnvironmentObject private var app: AppModel
    let carbs: Double?
    let meal: LogEntry?
    /// A reason of the entry's own, before anything is worked out.
    var why: String?
    let use: (Double) -> Void

    var body: some View {
        if let why { DoseReason(text: why) }
        else if let answer = app.doseAnswer(carbs: carbs, meal: meal) {
            switch answer {
            case .blocked(let block): DoseBlocked(block: block)
            case .advice(.suggestion(let s)): suggestion(s)
            case .advice(let wait): DoseWait(advice: wait)
            }
        } else { DoseReason(text: t("Add how much 1 unit covers or lowers to get a suggestion: You, Insulin & doses.", "اكتب الوحدة بتغطي قد إيه أو بتنزّل قد إيه عشان يطلعلك اقتراح: حسابي، الأنسولين والجرعات.", "أدخل ما تغطيه الوحدة أو ما تخفضه ليظهر اقتراح: حسابي، الأنسولين والجرعات.")) }
    }

    private func suggestion(_ s: DoseAdvice.Suggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(S("dose_suggested")).font(.footnote.weight(.semibold)).foregroundStyle(Look.green)
                    HStack(alignment: .firstTextBaseline, spacing: 4) { Text(amount(s.units)).font(Look.number(44)); Text(LogEntry.Kind.insulin.unit).foregroundStyle(Look.sub) }
                }
                .accessibilityElement(children: .combine)
                Spacer()
                if s.units > 0 {
                    Button(S("dose_use")) {
                        app.look() // the answer as of this moment, not of when it was drawn
                        if app.doseAnswer(carbs: carbs, meal: meal)?.suggestion?.units == s.units { use(s.units) }
                    }
                    .font(.body.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 24).frame(minHeight: 48).background(Look.greenFill, in: .capsule).buttonStyle(.plain)
                }
            }
            VStack(spacing: 5) { ForEach(Array(maths(s).enumerated()), id: \.offset) { _, line in row(line) } }
            if s.mealUnits == nil, let carbs, carbs > 0 {
                Text(t("No ratio set for \(mealName(s.slot)), so these carbs aren't counted.", "مفيش نسبة متسجّلة لـ\(mealName(s.slot))، فالكارب ده مش محسوب.", "لا توجد نسبة لـ\(mealName(s.slot))، لذا لا تُحسب هذه الكربوهيدرات.")).font(.footnote.weight(.semibold)).foregroundStyle(Look.noticeInk)
            }
            if let hours = basalHours { Text(S("basal_caution", hours)).font(.footnote).foregroundStyle(Look.noticeInk) }
            Text(S("dose_warning")).font(.footnote).foregroundStyle(Look.sub)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 20)).overlay(RoundedRectangle(cornerRadius: 20).stroke(Look.plusFill, lineWidth: 1.5))
    }

    private func maths(_ s: DoseAdvice.Suggestion) -> [(String, String, String)] {
        var out: [(String, String, String)] = []
        if let change = s.change {
            let said = switch change.reason {
            case .afterWorkout: S("dose_mode_after_workout", change.mealCutPercent)
            case .inWorkout: S("dose_mode_in_workout")
            case .suhoor: S("dose_mode_suhoor", change.mealCutPercent)
            }
            out.append((S("dose_r_mode"), said, ""))
        }
        if let m = s.mealUnits, let c = s.carbs, let r = s.ratio { out.append((S("dose_r_meal"), S("dose_r_meal_how", amount(c), amount(r), mealName(s.slot)), signed(m))) }
        if let c = s.correctionUnits, let g = s.glucose, let f = s.factor { out.append((S("dose_r_corr"), S("dose_r_corr_how", g, s.target, amount(f)), signed(c))) }
        if s.onBoardUsed >= 0.05 { out.append((S("dose_r_iob"), S("dose_r_iob_how"), "")) }
        out.append(s.capped ? (S("dose_r_capped"), S("dose_r_capped_how"), units(s.units)) : (S("dose_r_round"), S("dose_r_round_how"), units(s.units)))
        return out
    }
    private func signed(_ x: Double) -> String { "\(x < -0.05 ? "−" : "")\(String(format: "%.1f", abs(x)))" }
    private func row(_ line: (String, String, String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(line.0).foregroundStyle(Look.sub)
            Text(line.1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(line.2).fontWeight(.semibold).monospacedDigit()
        }
        .font(.footnote).accessibilityElement(children: .combine)
    }
    /// Android says it from 26 hours on.
    private var basalHours: Int? {
        app.mine.last { $0.kind == .basal }.map { Int(app.now.timeIntervalSince($0.at) / 3600) }.flatMap { $0 >= 26 ? $0 : nil }
    }
}

private struct DoseReason: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) { Icon("ic_insulin", 18).foregroundStyle(Look.sub); Text(text).font(.subheadline) }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 18)).accessibilityElement(children: .combine)
    }
}

/// A low now, or one just treated.
private struct DoseWait: View {
    let advice: DoseAdvice
    var body: some View {
        let low: Bool, title: String, text: String
        switch advice {
        case .treatLowFirst(let g): (low, title, text) = (true, S("dose_low_title"), S("dose_low_body", g))
        case .afterLow(let at, let until): (low, title, text) = (false, S("dose_after_low_title"), S("dose_after_low_body", time(at), time(until)))
        case .suggestion: (low, title, text) = (false, "", "")
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.semibold)).foregroundStyle(low ? Look.red : Look.noticeInk)
            Text(text).font(.subheadline)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(low ? Look.lowCard : Look.notice, in: .rect(cornerRadius: 20)).accessibilityElement(children: .combine)
    }
}

private struct DoseBlocked: View {
    let block: DoseBlock
    var body: some View {
        switch block {
        case .confirm(let doses, let gaps): ConfirmCard(doses: doses, gaps: gaps)
        case .notYours: DoseReason(text: t("No dose suggested: it needs your own readings and logbook.", "مفيش جرعة مقترحة: محتاجة قراياتك وسجلك إنت.", "لا جرعة مقترحة: تلزم قراءاتك وسجلك."))
        case .noReading: DoseReason(text: t("No dose suggested without a reading from the last 10 minutes. Do a finger-prick and log it.", "مفيش جرعة مقترحة من غير قراية في آخر ١٠ دقايق. قيس بصباعك وسجّلها.", "لا جرعة مقترحة دون قراءة في آخر ١٠ دقائق. قِس بوخز الإصبع وسجّلها."))
        case .alreadyDosed(let u, let at): DoseReason(text: t("This meal already has \(units(u)) (\(time(at))), so no second dose is suggested.", "الوجبة دي متسجّل معاها \(units(u)) (\(time(at)))، فمفيش جرعة تانية مقترحة.", "لهذه الوجبة \(units(u)) مسجّلة (\(time(at)))، فلا تُقترح جرعة ثانية."))
        case .mealTooOld: DoseReason(text: t("You ate over an hour ago. A full meal dose now could take you low, so none is suggested.", "إنت أكلت من أكتر من ساعة. جرعة الوجبة كاملة دلوقتي ممكن تنزّلك، فمفيش اقتراح.", "أكلتَ قبل أكثر من ساعة. قد تسبّب جرعة الوجبة الكاملة الآن هبوطًا، فلا اقتراح."))
        case .clock: DoseReason(text: t("A dose in the logbook is set in the future. Fix its time first.", "فيه جرعة في السجل وقتها لسه ماجاش. ظبّط وقتها الأول.", "في السجل جرعة بوقت لم يأتِ بعد. صحّح وقتها أولًا."))
        }
    }
}

/// The one question before any number: is every rapid dose still working in here?
struct ConfirmCard: View {
    @EnvironmentObject private var app: AppModel
    let doses: [LogEntry]
    let gaps: [DateInterval]
    @State private var adding = false

    var body: some View {
        let from = app.now.addingTimeInterval(-Double(app.prefs.insulin.sanitized().durationMinutes * 60))
        VStack(alignment: .leading, spacing: 10) {
            Text(t("Is this all your rapid insulin since \(time(from))?", "هو ده كل الأنسولين السريع من \(time(from))؟", "هل هذا كل أنسولينك السريع منذ \(time(from))؟")).font(.body.weight(.semibold))
            if doses.isEmpty { Text(t("None logged on this iPhone", "مفيش حاجة متسجّلة على الأيفون ده", "لا شيء مسجّل على هذا الآيفون")).font(.subheadline).foregroundStyle(Look.sub) }
            ForEach(doses) { dose in
                HStack { Icon("ic_insulin", 18).foregroundStyle(Look.violet); Text(time(dose.at)); Spacer(); Text(dose.valueText).fontWeight(.semibold) }.font(.subheadline).accessibilityElement(children: .combine)
            }
            Text(t("A dose logged only on the A23 isn't here. Missing one could mean too much insulin.", "الجرعة اللي متسجّلة على الـ A23 بس مش هنا. لو نسيت واحدة ممكن تاخد أنسولين زيادة.", "الجرعة المسجّلة على هاتف A23 فقط ليست هنا. نسيان واحدة قد يعني أنسولينًا زائدًا.")).font(.footnote).foregroundStyle(Look.sub)
            if !gaps.isEmpty {
                let holes = gaps.map { "\(time($0.start))–\(time($0.end))" }.joined(separator: t(", ", "، "))
                Text(t("There are no readings for \(holes). Say yes only if you weren't under 70 then.", "مفيش قرايات في \(holes). قول أيوه بس لو مكنتش تحت ٧٠ وقتها.", "لا قراءات في \(holes). أجب بنعم فقط إن لم تكن تحت ٧٠ حينها.")).font(.footnote.weight(.semibold)).foregroundStyle(Look.noticeInk)
            }
            HStack(spacing: 8) {
                Button(t("Yes, that's all", "أيوه، ده كله", "نعم، هذا كله"), action: app.sayAllLogged).buttonStyle(BigButton(height: 50))
                Button(t("Add one", "زوّد واحدة", "أضف واحدة")) { adding = true }.buttonStyle(BigButton(fill: Look.mist, ink: Look.green, height: 50))
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 20))
        .sheet(isPresented: $adding) { AnyView(EntryView(takenAt: app.now).environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)) }
    }
}

// MARK: on Now

/// A meal without its insulin, a correction, or something learned. The number itself waits for the same question.
struct DoseNow: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        let s = app.prefs.dose.sanitized()
        if app.own, !app.source.isMadeUp, !app.logbookBroken {
            Group {
                if s.enabled {
                    if let meal = waiting(s) { card(S("home_meal_eyebrow"), S("home_meal_body", amount(meal.value ?? 0), time(meal.at)), meal) }
                    else if high(s) { card(S("home_correction_eyebrow"), nil, nil) }
                }
                if let nudge, !app.prefs.seen.contains(nudge.key) { learned(nudge) }
            }
            .task(id: app.prefs.learnFrom) { if app.learned == nil { await app.learn() } }
        }
    }

    private var nudge: RatioLearner.Nudge? { app.learned.flatMap { RatioLearner.nudge($0, app.prefs.dose.sanitized()) } }
    private var low: Date? { DoseGate.lowAt(app.feed.readings, app.mine, now: app.now) }
    private func fresh(_ g: FingerPricks.Current) -> TimeInterval { g.prick ? FingerPricks.fresh : Dose.fresh }

    private func waiting(_ s: DoseSettings) -> LogEntry? {
        guard let g = app.glucoseNow, let meal = app.mine.last(where: { $0.kind == .carb && !$0.treatment && !$0.summary && $0.at <= app.now }), let carbs = meal.value else { return nil }
        let since = meal.at.addingTimeInterval(meal.source != nil && !meal.timeSet ? -3 * 3600 : -3600)
        let dosed = app.mine.contains { $0.kind == .insulin && $0.at >= since }
        let slot = InsightEngine.slotFor(hour: Calendar.current.component(.hour, from: meal.at))
        return Dose.mealDose(s, carbs: carbs, mealAt: meal.at, insulinSince: dosed, glucose: g.mgDl, trend: g.trend, readingAt: g.at, now: app.now, onBoard: app.insulinWorking, slot: slot, lowAt: low,
                             change: Modes.doseChange(app.modes, now: app.now, mealAt: meal.at, afterWorkoutCutPercent: app.prefs.afterWorkoutCut), fresh: fresh(g)) == nil ? nil : meal
    }

    private func high(_ s: DoseSettings) -> Bool {
        guard let g = app.glucoseNow else { return false }
        return Dose.correction(s, glucose: g.mgDl, trend: g.trend, readingAt: g.at, now: app.now, top: TargetRange.high, onBoard: app.insulinWorking, lastCarbsAt: app.mine.last { $0.kind == .carb && ($0.value ?? 0) > 0 }?.at,
                               slot: .lunch, lowAt: low, change: Modes.doseChange(app.modes, now: app.now, mealAt: nil, afterWorkoutCutPercent: app.prefs.afterWorkoutCut),
                               lastInsulinAt: app.mine.last { $0.kind == .insulin }?.at, fresh: fresh(g)) != nil
    }

    @ViewBuilder private func card(_ title: String, _ text: String?, _ meal: LogEntry?) -> some View {
        let answer = app.doseAnswer(carbs: meal?.value, meal: meal)
        switch answer {
        case .advice(.suggestion(let s))? where s.units > 0:
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Look.green)
                HStack {
                    Text(units(s.units)).font(Look.serif(32))
                    Spacer()
                    Button(S("home_correction_log")) { open(meal) }.font(.body.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 20).frame(minHeight: 46).background(Look.greenFill, in: .capsule).buttonStyle(.plain)
                }
                if meal == nil { Button(S("home_correction_taken")) { app.sheet = .add(.insulin) }.font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).frame(minHeight: 44) }
                Text(text ?? corrected(s)).font(.footnote).foregroundStyle(Look.sub)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 26)).overlay(RoundedRectangle(cornerRadius: 26).stroke(Look.plusFill, lineWidth: 1.5))
        case .blocked(.confirm(let doses, let gaps))?:
            VStack(alignment: .leading, spacing: 7) {
                Eyebrow(title)
                if let text { SmallNote(text) }
                ConfirmCard(doses: doses, gaps: gaps)
            }
        default: EmptyView()
        }
    }
    private func corrected(_ s: DoseAdvice.Suggestion) -> String {
        S("home_correction_body", s.glucose ?? 0, s.target, amount(s.factor ?? 0)) + (s.onBoardUsed >= 0.05 ? " " + S("home_correction_less_working", String(format: "%.1f", s.onBoardUsed)) : "")
    }
    private func open(_ meal: LogEntry?) { app.sheet = meal.map(AppSheet.insulinFor) ?? .add(.insulin) }

    private func learned(_ n: RatioLearner.Nudge) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(S("nudge_eyebrow")).font(.footnote.weight(.semibold)).foregroundStyle(Look.green)
            Text(n.slot.map { S("nudge_ratio", mealName($0), amount(n.value)) } ?? S("nudge_factor", amount(n.value))).font(.body.weight(.semibold))
            HStack(spacing: 20) {
                Button(S("nudge_look")) { app.open(.learning) }
                Button(S("nudge_not_now")) { app.prefs.seen.insert(n.key) }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).frame(minHeight: 44)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.mist, in: .rect(cornerRadius: 26))
    }
}

// MARK: a meal changed after its insulin

struct MealChangedView: View {
    @EnvironmentObject private var app: AppModel
    let meal: LogEntry
    let planned: Double
    @State private var gap: MealGap?

    var body: some View {
        let mustAnswer = gap.map { $0.ateLess && ($0.ahead ?? 0) < 70 } ?? false
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let gap {
                    Text(S(gap.ateLess ? "meal_changed_less" : "meal_changed_more")).font(Look.serif(26)).accessibilityAddTraits(.isHeader)
                    amounts(gap)
                    if gap.ateLess { less(gap) } else { more(gap) }
                }
            }
            .padding(20).padding(.top, 10)
        }
        .foregroundStyle(Look.ink).background(Look.paper).tint(Look.green).presentationDetents([.large]).interactiveDismissDisabled(mustAnswer)
        .onAppear { if gap == nil { gap = app.mealGap(meal, planned: planned); if gap == nil { app.sheet = nil } } }
    }

    private func amounts(_ g: MealGap) -> some View {
        Card {
            VStack(spacing: 12) {
                bar(S("meal_changed_planned"), g.planned, g, Look.sub)
                bar(S("meal_changed_ate"), g.eaten, g, Look.green)
                HStack { Text(S("meal_changed_insulin")).foregroundStyle(Look.sub); Spacer(); Text(S("meal_changed_insulin_line", amount(g.dose), time(g.doseAt))).fontWeight(.semibold) }.font(.subheadline)
            }
        }
    }
    private func bar(_ name: String, _ grams: Double, _ g: MealGap, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(name).foregroundStyle(Look.sub); Spacer(); Text("\(amount(grams)) \(LogEntry.Kind.carb.unit)").fontWeight(.semibold) }.font(.subheadline)
            GeometryReader { box in
                Capsule().fill(Look.ink.opacity(0.1))
                Capsule().fill(color).frame(width: max(8, box.size.width * grams / max(g.planned, g.eaten, 1)))
            }
            .frame(height: 10).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func less(_ g: MealGap) -> some View {
        let low = (g.ahead ?? 100) < 70, near = g.ahead.map { $0 < app.prefs.dose.sanitized().target } ?? false, grams = g.coverCarbs ?? 15
        VStack(alignment: .leading, spacing: 6) {
            Text(g.ahead.map { S("meal_changed_ahead", max($0, 40), time(g.by)) } ?? S("meal_changed_ahead_unknown")).font(.body.weight(.semibold)).foregroundStyle(low ? Look.red : Look.noticeInk)
            Text(S("meal_changed_extra", amount((g.stillActing * 2).rounded() / 2), grams)).font(.subheadline)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(low ? Look.lowCard : Look.notice, in: .rect(cornerRadius: 20))
        let eat = Button(S("meal_changed_eat", grams)) { app.watchMeal(until: g.by); app.sheet = .again(LogEntry(at: Date(), kind: .carb, value: Double(grams), treatment: true)) }
        let watch = Button(S("meal_changed_watch")) { app.watchMeal(until: g.by); app.sheet = nil }
        if low || near || g.ahead == nil {
            eat.buttonStyle(BigButton())
            HStack(spacing: 8) {
                Button(S("meal_changed_later")) { app.watchMeal(until: g.by); app.sheet = nil }.buttonStyle(BigButton(fill: Look.mist, ink: Look.green, height: 50))
                watch.buttonStyle(BigButton(fill: Look.mist, ink: Look.green, height: 50))
            }
        } else {
            watch.buttonStyle(BigButton())
            eat.buttonStyle(BigButton(fill: Look.mist, ink: Look.green, height: 50))
        }
        SmallNote(t("The low alarm goes to \(Modes.MEAL_WATCH_LOW) until \(time(g.by)), and a reminder to check comes at 30 and 60 minutes. Your A23 doesn't know about this meal, so keep an eye on it yourself.",
                    "تنبيه الهبوط هيبقى على \(Modes.MEAL_WATCH_LOW) لحد \(time(g.by))، وهيجيلك تذكير تبص بعد ٣٠ و٦٠ دقيقة. الـ A23 مايعرفش بالوجبة دي، فخلّي بالك إنت.",
                    "يصبح منبّه الانخفاض عند \(Modes.MEAL_WATCH_LOW) حتى \(time(g.by))، ويصلك تذكير بالفحص بعد ٣٠ و٦٠ دقيقة. لا يعلم هاتف A23 بهذه الوجبة، فانتبه بنفسك."))
    }

    @ViewBuilder private func more(_ g: MealGap) -> some View {
        let hold = app.doseHold
        if app.prefs.dose.enabled, let extra = g.topUpUnits.map({ min($0, app.prefs.dose.sanitized().maxDose) }) {
            switch hold {
            case nil:
                Text(S("meal_changed_topup_line", amount(extra)))
                Button(S("meal_changed_topup", amount(extra))) {
                    app.look()
                    if app.doseHold == nil, app.mealGap(meal, planned: planned)?.topUpUnits == g.topUpUnits { app.sheet = .topUp(meal, extra) } else { gap = app.mealGap(meal, planned: planned) }
                }
                .buttonStyle(BigButton())
            case .blocked(let block)?: DoseBlocked(block: block)
            case .advice(let wait)?: DoseWait(advice: wait)
            }
            Button(S("meal_changed_not_now")) { app.sheet = nil }.buttonStyle(BigButton(fill: Look.mist, ink: Look.green, height: 50))
        } else {
            Text(S("meal_changed_topup_late"))
            Button(S("meal_changed_ok")) { app.sheet = nil }.buttonStyle(BigButton(fill: Look.mist, ink: Look.green, height: 50))
        }
    }
}

/// Deleting a meal that had insulin: was it taken? A dose you took stays in the logbook, and counts.
private struct TookInsulin: ViewModifier {
    @EnvironmentObject private var app: AppModel
    @Binding var meal: LogEntry?
    let done: (Bool) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(S("meal_delete_title"), isPresented: Binding(get: { meal != nil }, set: { if !$0 { meal = nil } }), titleVisibility: .visible, presenting: meal) { meal in
            Button(S("meal_delete_keep")) {
                guard app.delete(meal) else { done(false); return }
                var none = meal
                none.value = 0
                if let planned = meal.value, app.mealGap(none, planned: planned) != nil { app.sheet = .mealChanged(none, planned: planned) }
                done(true)
            }
            Button(S("meal_delete_both"), role: .destructive) {
                let doses = app.hadInsulin(meal)?.doses ?? []
                done(app.delete(meal) && doses.allSatisfy(app.delete))
            }
            Button(S("sensor_cancel"), role: .cancel) {}
        } message: { meal in
            Text(S("meal_delete_body", amount(app.hadInsulin(meal)?.units ?? 0)))
        }
    }
}
extension View {
    func tookInsulin(_ meal: Binding<LogEntry?>, _ done: @escaping (Bool) -> Void) -> some View { modifier(TookInsulin(meal: meal, done: done)) }
}

// MARK: You → Insulin & doses → Suggest my rapid dose

struct DoseView: View {
    @EnvironmentObject private var app: AppModel
    @State private var starting = false
    private var s: DoseSettings { app.prefs.dose }
    private var child: Bool { (app.prefs.profile.ageYears ?? 99) < 18 }

    var body: some View {
        Page(title: S("dose_switch"), bar: false) {
            Rows {
                Switch(S("dose_switch"), sub: S(s.enabled ? "dose_warning" : child && app.prefs.parentPin == nil ? "dose_off_child" : "dose_off_body"), on: $app.prefs.dose.enabled)
                    .disabled(child && app.prefs.parentPin == nil && !s.enabled)
                if child, app.prefs.parentPin == nil { NavigationLink(value: Place.lock) { Row(title: S("lock_title")) { Chevron() } }.buttonStyle(.plain) }
                NavigationLink(value: Place.learning) { Row(title: S("learn_title_long"), sub: learning) { Chevron() } }.buttonStyle(.plain)
            }
            if s.enabled {
                Notice(t("Before every number, Sukoon asks if all your rapid insulin is logged on this iPhone. What's only on the A23 isn't counted.",
                         "قبل أي رقم، سكون هيسألك كل الأنسولين السريع متسجّل على الأيفون ده ولا لأ. اللي على الـ A23 بس مش محسوب.",
                         "قبل أي رقم، يسألك سكون هل سُجّل كل أنسولينك السريع على هذا الآيفون. ما سُجّل على A23 فقط لا يُحسب."))
                Rows(title: S("dose_ratio_label"), note: S("dose_empty_hint")) {
                    ForEach(MealSlot.allCases, id: \.self) { slot in
                        NumberRow(title: mealName(slot), before: "1 :", unit: LogEntry.Kind.carb.unit, range: 1...150, value: Binding(get: { s[slot] }, set: { app.prefs.dose[slot] = $0 }))
                    }
                }
                Rows(title: t("Corrections", "التصحيح")) {
                    NumberRow(title: S("dose_factor_label"), before: "", unit: S("home_unit_mgdl"), range: 1...400, value: $app.prefs.dose.correctionFactor)
                    Stepped(title: S("dose_target_label"), value: "\(s.target)", less: { app.prefs.dose.target = max(80, s.target - 5) }, more: { app.prefs.dose.target = min(180, s.target + 5) })
                }
                starts
                Rows(title: t("Limits", "الحدود")) {
                    Stepped(title: S("dose_max_label"), value: units(s.maxDose), less: { app.prefs.dose.maxDose = max(1, s.maxDose - 1) }, more: { app.prefs.dose.maxDose = min(50, s.maxDose + 1) })
                    Switch(t("My pen does half units", "القلم بتاعي بيدي نص وحدة", "قلمي يعطي نصف وحدة"), on: Binding(get: { s.step == 0.5 }, set: { app.prefs.dose.step = $0 ? 0.5 : 1 }))
                    Stepped(title: t("Meal after a workout", "الوجبة بعد التمرين", "الوجبة بعد التمرين"), sub: t("Less insulin for 2 hours after", "أنسولين أقل لمدة ساعتين بعده", "أنسولين أقل لساعتين بعده"), value: "−\(app.prefs.afterWorkoutCut)%",
                            less: { app.prefs.afterWorkoutCut = Modes.afterWorkoutCut(app.prefs.afterWorkoutCut - 5) }, more: { app.prefs.afterWorkoutCut = Modes.afterWorkoutCut(app.prefs.afterWorkoutCut + 5) })
                }
                Card(title: S("dose_after_low_label"), note: S("dose_after_low_hint")) { Pills(options: [60, 90, 120, 180].map { ($0, choiceLength($0)) }, chosen: $app.prefs.dose.afterLowMinutes) }
            }
        }
        .task { await app.learn() }
    }

    private var learning: String {
        guard app.prefs.learnFrom != nil else { return t("Off", "مقفول", "متوقف") }
        guard let report = app.learned else { return S("learn_loading") }
        let clean = report.meals.filter { $0.verdict == .clean }.count
        return SP("learn_row_summary", clean, clean, report.learned.count)
    }

    @ViewBuilder private var starts: some View {
        if !starting { Button { starting = true } label: { Pill(S("dose_suggest")) }.buttonStyle(.plain) }
        else if let p = StartingPoints.suggest(app.prefs.learnFrom.flatMap { from in DoseFormulas(app.mine.filter { $0.at >= from }) }, app.prefs.profile) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    let daily = amount(p.dailyUnits ?? 0)
                    let from = switch p.source {
                    case .logbook: S("dose_suggest_logbook", DoseFormulas(app.mine.filter { $0.at >= app.prefs.learnFrom ?? .distantFuture })?.completeDays ?? 0, daily)
                    case .weight: S("dose_suggest_weight", amount(app.prefs.profile.weightKg ?? 0), daily)
                    case .common: S("dose_suggest_common")
                    }
                    SmallNote(from)
                    Text(S("dose_suggest_values", amount(p.ratio), amount(p.factor))).font(.body.weight(.semibold))
                    SmallNote(S("dose_suggest_check"))
                    Flow {
                        Button { fill(p, all: false) } label: { Pill(S("dose_suggest_empty"), on: true) }
                        Button { fill(p, all: true) } label: { Pill(S("dose_suggest_all")) }
                    }
                    .buttonStyle(.plain)
                }
            }
        } else { Notice(S("dose_suggest_young")) }
    }
    private func fill(_ p: StartingRatios, all: Bool) {
        var next = s
        for slot in MealSlot.allCases where all || next[slot] == nil { next[slot] = p.ratio }
        if all || next.correctionFactor == nil { next.correctionFactor = p.factor }
        app.prefs.dose = next
        starting = false
    }
}

/// A number typed in its row. Empty means not set; one outside the range isn't kept, and says so.
private struct NumberRow: View {
    let title: String, before: String, unit: String
    let range: ClosedRange<Double>
    @Binding var value: Double?
    @State private var text = ""
    @FocusState private var typing: Bool

    /// "1,000" is a thousand in one country and one in another: more than two places is never taken.
    private var typed: Double? {
        let plain = latin(text).replacingOccurrences(of: "٫", with: ".").replacingOccurrences(of: ",", with: ".")
        return plain.split(separator: ".", omittingEmptySubsequences: false).dropFirst().allSatisfy { $0.count <= 2 } ? Double(plain) : nil
    }
    private var wrong: Bool { !text.isEmpty && !(typed.map(range.contains) ?? false) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(before).foregroundStyle(Look.sub)
                    TextField("—", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($typing).font(.body.weight(.semibold)).frame(width: 62, height: 44).accessibilityLabel(title)
                }
                .environment(\.layoutDirection, .leftToRight)
                Text(unit).font(.subheadline).foregroundStyle(Look.sub)
            }
            if wrong { Text(t("Between \(amount(range.lowerBound)) and \(amount(range.upperBound)). Not saved.", "بين \(amount(range.lowerBound)) و\(amount(range.upperBound)). متحفظش.", "بين \(amount(range.lowerBound)) و\(amount(range.upperBound)). لم يُحفظ.")).font(.footnote).foregroundStyle(Look.red) }
        }
        .padding(.horizontal, 16).padding(.vertical, 4).frame(minHeight: 52)
        .onAppear { text = value.map(amount) ?? "" }
        .onChange(of: text) { if typing { value = wrong ? nil : typed } } // while it's wrong there is no number: an old one must not stay in use unseen
        .onChange(of: value) { if !typing { text = value.map(amount) ?? "" } }
        .toolbar { if typing { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button(t("Done", "تم")) { typing = false } } } }
    }
}

// MARK: Learning

struct LearningView: View {
    @EnvironmentObject private var app: AppModel
    @State private var all: MealSlot?
    @State private var open: RatioLearner.Verdict?
    private var s: DoseSettings { app.prefs.dose }

    var body: some View {
        Page(title: S("learn_title"), bar: false) {
            whole
            if app.prefs.learnFrom != nil {
                if let report = app.learned {
                    SmallNote(report.factor.map { S(report.factorEstimated ? "learn_factor_estimated" : "learn_factor", amount($0)) } ?? S("learn_no_factor"))
                    fit(report.fit)
                    ForEach(MealSlot.allCases, id: \.self) { slot($0, report) }
                    leftOut(report.meals.filter { $0.verdict != .clean })
                    if let file = csv(report) { ShareLink(item: file) { Pill(S("learn_export")) } }
                } else { SmallNote(S("learn_loading")) }
            }
            howTo
        }
        .task(id: [app.prefs.learnFrom?.timeIntervalSince1970, s.correctionFactor]) {
            try? await Task.sleep(for: .milliseconds(600)) // the factor may still be being changed
            if !Task.isCancelled { await app.learn() }
        }
    }

    /// Only from the day this logbook is whole: a dose missing from it would teach the wrong ratio.
    private var whole: some View {
        Rows(note: t("Meals from before don't count. A dose logged only on the A23 would teach Sukoon the wrong ratio.", "الوجبات اللي قبل كده مش بتتحسب. جرعة متسجّلة على الـ A23 بس هتعلّم سكون نسبة غلط.", "الوجبات السابقة لا تُحسب. جرعة مسجّلة على A23 فقط تعلّم سكون نسبة خاطئة.")) {
            Switch(t("I log every meal and dose on this iPhone", "بسجّل كل وجبة وجرعة على الأيفون ده", "أسجّل كل وجبة وجرعة على هذا الآيفون"), on: Binding(get: { app.prefs.learnFrom != nil }, set: { app.learned = nil; app.prefs.learnFrom = $0 ? app.now : nil }))
            if let from = app.prefs.learnFrom {
                DatePicker(t("Since", "من يوم", "منذ"), selection: Binding(get: { from }, set: { app.learned = nil; app.prefs.learnFrom = $0 }), in: ...app.now).padding(.horizontal, 16).frame(minHeight: 52)
            }
        }
    }

    private func fit(_ fit: RatioLearner.Fit?) -> some View {
        Card(title: S("learn_fit_title")) {
            VStack(alignment: .leading, spacing: 8) {
                if let fit {
                    SmallNote(S("learn_fit_body", fit.meals, fit.corrections))
                    use(S("learn_fit_factor", amount(fit.factor)), s.correctionFactor, fit.factor, ratio: false) { app.prefs.dose.correctionFactor = $0 }
                    ForEach(MealSlot.allCases.filter { fit.ratios[$0] != nil }, id: \.self) { slot in
                        use("\(mealName(slot)) · 1 : \(amount(fit.ratios[slot]!))", s[slot], fit.ratios[slot]!, ratio: true) { app.prefs.dose[slot] = $0 }
                    }
                    SmallNote(S("learn_fit_note"))
                } else { SmallNote(S("learn_fit_none")) }
            }
        }
    }

    /// One learned number, yours now, and Use: a step of at most 20% toward it.
    private func use(_ text: String, _ mine: Double?, _ learned: Double, ratio: Bool, _ set: @escaping (Double) -> Void) -> some View {
        let next = RatioLearner.step(mine, learned)
        return HStack {
            VStack(alignment: .leading) {
                Text(text).font(.subheadline.weight(.semibold))
                if let mine { Text(S(ratio ? "learn_you_use" : "learn_you_use_value", amount(mine))).font(.footnote).foregroundStyle(Look.sub) }
            }
            Spacer(minLength: 4)
            if next != mine { Button(S(ratio ? "learn_use" : "learn_use_value", amount(next))) { set(next) }.font(.subheadline.bold()).foregroundStyle(Look.green).frame(minHeight: 44) }
        }
        .padding(.horizontal, 12).padding(.vertical, 4).background(Look.mist, in: .rect(cornerRadius: 14))
    }

    private func slot(_ slot: MealSlot, _ report: RatioLearner.Report) -> some View {
        let clean = report.meals.filter { $0.slot == slot && $0.verdict == .clean }
        return Card(title: mealName(slot)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(0..<RatioLearner.minMeals, id: \.self) { i in Circle().fill(i < clean.count ? Look.plusFill : Look.line).frame(width: 9, height: 9) }
                    Text(SP("learn_clean", clean.count)).font(.footnote).foregroundStyle(Look.sub)
                }
                .accessibilityElement(children: .combine)
                if let l = report.learned.first(where: { $0.slot == slot }) {
                    use(S("learn_says", amount(l.ratio), amount(l.low), amount(l.high)), s[slot], l.ratio, ratio: true) { app.prefs.dose[slot] = $0 }
                } else if clean.count < RatioLearner.minMeals { SmallNote(SP("learn_more_needed", RatioLearner.minMeals - clean.count)) }
                ForEach(Array((all == slot ? clean : Array(clean.prefix(2))).enumerated()), id: \.offset) { _, m in meal(m) }
                if clean.count > 2 {
                    Button(all == slot ? S("learn_fewer") : SP("learn_all_meals", clean.count)) { all = all == slot ? nil : slot }.font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).frame(minHeight: 44)
                }
            }
        }
    }

    private func meal(_ m: RatioLearner.Meal) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(day(m.at)) · \(time(m.at))").font(.footnote).foregroundStyle(Look.sub)
                Text(S("learn_meal_row", amount(m.carbs), amount(m.insulin)) + (m.change4h.map { " · " + S("learn_change_4h", ($0 > 0 ? "+" : "") + "\($0)") } ?? "")).font(.subheadline)
            }
            Spacer(minLength: 4)
            if let ratio = m.ratio { Text("1 : \(amount(ratio))").font(.subheadline.weight(.semibold)) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func leftOut(_ meals: [RatioLearner.Meal]) -> some View {
        let groups = Dictionary(grouping: meals, by: \.verdict).sorted { $0.value.count == $1.value.count ? $0.key.rawValue < $1.key.rawValue : $0.value.count > $1.value.count }
        if !groups.isEmpty {
            Card(title: S("learn_left_out")) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(groups, id: \.key) { verdict, group in
                        Button { open = open == verdict ? nil : verdict } label: {
                            HStack { Text(why(verdict)).multilineTextAlignment(.leading); Spacer(); Text("\(group.count)").foregroundStyle(Look.sub) }.font(.subheadline).frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if open == verdict { ForEach(Array(group.enumerated()), id: \.offset) { _, m in meal(m) } }
                    }
                }
            }
        }
    }
    private func why(_ v: RatioLearner.Verdict) -> String {
        switch v {
        case .clean: S("learn_v_clean")
        case .tooSmall: S("learn_v_too_small")
        case .noInsulin: S("learn_v_no_insulin")
        case .noReadings: S("learn_v_no_readings")
        case .outOfRange: S("learn_v_out_of_range")
        case .ateAgain: S("learn_v_ate_again")
        case .moreInsulin: S("learn_v_more_insulin")
        case .stillWorking: S("learn_v_still_working")
        case .active: S("learn_v_active")
        case .rich: S("learn_v_rich")
        case .odd: S("learn_v_odd")
        }
    }

    private var howTo: some View {
        let hours = app.prefs.insulin.sanitized().durationMinutes / 60
        let steps = [(S("learn_how_1"), S("learn_how_1_body")), (S("learn_how_2"), S("learn_how_2_body")), (S("learn_how_3"), S("learn_how_3_body")), (S("learn_how_4"), S("learn_how_4_body")),
                     (S("learn_how_5"), SP("learn_how_5_body", hours)), (S("learn_how_6"), S("learn_how_6_body")), (S("learn_how_7"), S("learn_how_7_body"))]
        return VStack(alignment: .leading, spacing: 10) {
            Rows(title: S("learn_how_title"), note: S("learn_how_after")) { ForEach(steps, id: \.0) { title, body in Row(title: title, sub: body) { EmptyView() } } }
            Notice(S("learn_how_never"), fill: Look.notice, ink: Look.noticeInk)
        }
    }

    private func csv(_ report: RatioLearner.Report) -> URL? {
        let url = URL.temporaryDirectory.appending(path: "sukoon-learning.csv")
        return (try? RatioLearner.csv(report).write(to: url, atomically: true, encoding: .utf8)) == nil ? nil : url
    }
}
