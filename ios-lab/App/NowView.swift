import SukoonCore
import SwiftUI

/// Now: one number, one next step, then what you chose to keep under it. The same order as Android.
struct NowView: View {
    @EnvironmentObject private var app: AppModel
    @State private var answered: Bool?

    private var last: Reading? { app.feed.readings.last }
    private var fresh: Bool { app.feed.isFresh(now: app.now) }
    private var level: Level? { fresh ? last.map { Level($0.mgDl) } : nil }
    private var trend: Int? { app.feed.trend(now: app.now) }
    private var sample: Bool { app.source.isMadeUp }
    private var layout: NowLayout { NowLayout.decode(app.prefs.nowLayout) }

    var body: some View {
        Page(title: "") {
            header
            if app.people.count > 1, !sample {
                Chips(options: app.people.map { ($0.id, $0.own ? t("Me", "أنا") : $0.name) }, chosen: Binding(get: { app.person?.id ?? UUID() }, set: { id in app.people.first { $0.id == id }.map(app.choose) }))
            }
            if app.own { chips }
            if app.source == .fakeSensor { Notice(t("Practice sensor. Not your glucose.", "سينسور تدريب. دي مش قرايات سكرك.", "مستشعر تدريب. ليست قراءات سكرك."), fill: Look.sampleFill, ink: .white) }
            else if sample { Notice(t("Sample data. Not your glucose.", "بيانات تجريبية. دي مش قرايات سكرك.", "بيانات تجريبية. ليست قراءات سكرك."), fill: Look.sampleFill, ink: .white) }
            else if app.own { a23Notice() }
            if app.offline { Notice(t("Can't reach Sukoon. Check the internet.", "مش قادر أوصل لسكون. اتأكد من النت.", "تعذّر الوصول إلى سكون. تحقّق من الإنترنت."), fill: Look.lowCard, ink: Look.red) }
            hero.padding(.vertical, 6)
            if let level, level.isLow {
                if app.own { LowCard(level: level) } else { theirLow(level) }
            } else {
                if fresh, app.alarmState.activeSince[.goingLow] != nil, !app.own { Notice(t("Heading low.", "نازل ناحية الهبوط.", "يتجه نحو الهبوط."), fill: Look.notice, ink: Look.noticeInk) }
                others
                if app.own { arranged } else {
                    graph
                    SmallNote(t("Sounds only while Sukoon is open here. Keep their emergency contacts set for when it isn't.", "بيرن بس وسكون مفتوح هنا. خلّي جهات الطوارئ عندهم متظبطة للباقي.", "يرنّ فقط وسكون مفتوح هنا. أبقِ جهات الطوارئ مضبوطة لديهم لما عدا ذلك."))
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar).clearClock()
        .refreshable { await app.reload() }
        .onChange(of: app.person?.id) { answered = nil }
        .onChange(of: level?.isLow) { answered = nil }
    }

    // MARK: the bar

    private var header: some View {
        HStack(spacing: 8) {
            SukoonMark(size: 28)
            Text(S("app_name")).font(Look.serif(22, .title3)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if app.own {
                Button { app.sheet = .today } label: {
                    // Large text: the picture alone, rather than half a word.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) { Icon("ic_modes", 19); Text(S("today_title")).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize() }
                        Icon("ic_modes", 19)
                    }
                    .padding(.horizontal, 13).frame(minHeight: 44).background(Look.card, in: .capsule).contentShape(.capsule)
                }
                .accessibilityLabel(S("today_title"))
                RoundButton(icon: "ic_food", label: S("home_add_food")) { app.sheet = .add(.carb) }.disabled(app.logbookBroken)
                RoundButton(icon: "ic_insulin", label: S("home_add_insulin")) { app.sheet = .add(.insulin) }.disabled(app.logbookBroken)
            }
        }
        .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// What's on. Things due always show; the rest can be turned off in Arrange Now.
    @ViewBuilder private var chips: some View {
        let list = StatusChip.all(app).filter { $0.attention || $0.always || layout.shows($0.goal ? .goal : .chips) }
        if !list.isEmpty {
            Flow {
                ForEach(list) { chip in
                    Button { chip.action?() } label: { Tag(chip.text, fill: chip.attention ? Look.notice : Look.mist, ink: chip.attention ? Look.noticeInk : Look.green) }
                        .buttonStyle(.plain).allowsHitTesting(chip.action != nil).accessibilityRemoveTraits(chip.action == nil ? .isButton : [])
                }
            }
        }
    }

    // MARK: the number

    private var hero: some View {
        VStack(spacing: 2) {
            if let level { Tag(level.pill, fill: level.isLow ? Look.lowCard : level == .high ? Look.notice : Look.range.opacity(0.14), ink: level.color) }
            else if last != nil { Tag(S("home_pill_signal_lost"), fill: Look.sand, ink: Look.sub) }
            HStack(spacing: 8) {
                Text(verbatim: fresh ? "\(last!.mgDl)" : "–").font(Look.number(120)).kerning(-3).lineLimit(1).minimumScaleFactor(0.6)
                TrendArrow(trend: trend, size: 34)
            }
            .transaction { $0.animation = nil } // the number and its arrow change at once
            .environment(\.layoutDirection, .leftToRight)
            .foregroundStyle(level == .high || level?.isLow == true ? level!.color : Look.ink)
            Text(caption).font(.subheadline).foregroundStyle(Look.sub).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        guard let last else {
            return app.loaded || sample ? t("No readings in the last day", "مفيش قرايات في آخر يوم", "لا توجد قراءات في آخر يوم") : t("Loading…", "بيحمّل…", "جارٍ التحميل…")
        }
        guard fresh else { return t("The last was \(last.mgDl), \(ago(last.at, app.now)).", "آخر قراية \(last.mgDl)، \(ago(last.at, app.now)).", "آخر قراءة \(last.mgDl)، \(ago(last.at, app.now)).") }
        let way: String? = last.trend == Reading.fingerPrick ? t("finger-prick", "قياس صباع", "وخز الإصبع") : trend.map(trendWord)
        return ([sample ? t("sample", "تجريبي") : S("home_unit_mgdl")] + [way].compactMap { $0 } + [ago(last.at, app.now)]).joined(separator: " · ")
    }

    // MARK: what you keep under it

    @ViewBuilder private var arranged: some View {
        ForEach(layout.order.filter(layout.shows), id: \.self) { part in
            switch part {
            case .next: if let brief = app.brief { NextCard(brief: brief) }
            case .graph: graph
            case .stats: stats
            case .dose: DoseNow()
            default: EmptyView()
            }
        }
    }

    private var graph: some View {
        Card(title: S("home_last_3_hours")) {
            GlucoseChart(readings: app.feed.readings, from: app.now.addingTimeInterval(-3 * 3600), to: app.now, pricks: sample ? [] : app.pricks).frame(height: 120)
        }
    }

    private var stats: some View {
        let chosen = app.prefs.homeStats.compactMap(HomeStat.init(rawValue:))
        let values = todayStats(app.mine, readings: app.feed.readings, now: app.now).merging(app.own ? Health.shared.today : [:]) { a, _ in a }
        return VStack(alignment: .leading, spacing: 7) {
            Eyebrow(text: S("home_today")) { Button(S("home_choose_stats")) { app.sheet = .stats } }
            LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: chosen.count > 2 ? min(chosen.count, 4) : 2), spacing: 8) {
                ForEach(chosen, id: \.self) { stat in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(stat.label).font(.caption).foregroundStyle(Look.sub).lineLimit(1).minimumScaleFactor(0.75)
                        Text(values[stat].map(stat.text) ?? "—").font(Look.figure(24)).lineLimit(1).minimumScaleFactor(0.6)
                        Text(stat.unit).font(.caption).foregroundStyle(Look.sub).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 20)).accessibilityElement(children: .combine)
                }
            }
            SmallNote(sample ? t("Your own logbook stays out of sample data.", "سجلّك بعيد عن البيانات التجريبية.", "سجلك منفصل عن البيانات التجريبية.")
                : t("Only what's in this iPhone's logbook. What you log on the A23 isn't counted here.", "ده اللي في سجل الأيفون ده بس. اللي بتسجّله على الـ A23 مش محسوب هنا.", "ما في سجل هذا الآيفون فقط. ما تسجّله على الـ A23 غير محسوب هنا."))
        }
    }

    // MARK: someone you follow

    private func theirLow(_ level: Level) -> some View {
        Card(fill: Look.lowCard) {
            Text(level == .veryLow ? t("Call them now", "اتصل دلوقتي", "اتصل الآن") : t("They're low", "السكر عندهم واطي", "سكرهم منخفض")).font(Look.serif(24)).padding(.bottom, 12)
            if answered == true { Text(t("Sent to \(app.person?.name ?? "")", "اتبعت لـ\(app.person?.name ?? "")", "أُرسل إلى \(app.person?.name ?? "")")) }
            else {
                if app.person?.feed == nil { Button(t("I'm on it", "هتصرّف", "سأتولى الأمر")) { let id = app.person?.id; Task { let sent = await app.answerOnIt(urgent: level == .veryLow); if app.person?.id == id { answered = sent } } }.buttonStyle(BigButton(fill: Look.redFill)) }
                if answered == false { Text(t("Couldn't send it. Check your internet, or call.", "مبعتش. شوف النت عندك، أو اتصل.", "تعذّر الإرسال. تحقّق من الإنترنت لديك، أو اتصل.")).font(.subheadline).foregroundStyle(Look.red).padding(.top, 8) }
            }
        }
    }

    @ViewBuilder private var others: some View {
        let said = Dictionary(app.onIt.filter { $0.follower != app.me }.map { ($0.follower, $0) }, uniquingKeysWith: { a, _ in a }).values.sorted { $0.at > $1.at }
        if let newest = said.first, let at = CloudFeed.date(newest.at) {
            let names = said.map { $0.name ?? "…" }.joined(separator: t(", ", "، "))
            Notice(t("\(names) \(said.count > 1 ? "are" : "is") on it · \(ago(at, app.now))", "\(names): «هتصرّف» · \(ago(at, app.now))", "\(names): «سأتولى الأمر» · \(ago(at, app.now))"))
        }
    }
}

extension Level {
    var pill: String { isLow ? S("home_pill_low") : self == .high ? S("home_pill_high") : S("home_pill_in_range") }
}

func trendWord(_ trend: Int) -> String {
    switch trend {
    case ...(-2): S("home_trend_falling_fast")
    case -1: S("home_trend_falling")
    case 0: S("home_trend_steady")
    default: S("home_trend_rising")
    }
}

/// Android's mark: a crescent and a small ring on dark green.
struct SukoonMark: View {
    let size: CGFloat
    var body: some View {
        Canvas { g, box in
            let w = box.width * 23 / 36, c = CGPoint(x: box.width / 2, y: box.height / 2), r = w * 20 / 46
            func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
            g.fill(disc(c.x, c.y, r), with: .color(Color(uiColor: Look.hex(0xF4F1EA))))
            g.fill(disc(c.x + w * 5 / 23, c.y - w * 4 / 23, r), with: .color(Color(uiColor: Look.hex(0x16201C))))
            g.stroke(disc(c.x + w * 3.5 / 23, c.y + w / 23, w * 5 / 46), with: .color(Color(uiColor: Look.hex(0x8FD0B2))), lineWidth: box.width / 30)
        }
        .frame(width: size, height: size).background(Color(uiColor: Look.hex(0x16201C))).clipShape(.rect(cornerRadius: size / 3.6)).accessibilityHidden(true)
    }
}

/// The message and the one thing to do now, as one card.
struct NextCard: View {
    @EnvironmentObject private var app: AppModel
    let brief: Brief
    var body: some View {
        let words = brief.words
        if !words.title.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(arabic ? S("home_next_step") : S("home_next_step").uppercased()).font(.caption.weight(.semibold)).kerning(arabic ? 0 : 0.8).foregroundStyle(Look.green)
                Text(words.title).font(Look.serif(22, .title3))
                Text(words.body).font(.subheadline).foregroundStyle(Look.sub)
                if let step = brief.step {
                    Text(step.words).font(.body.weight(.semibold)).padding(.top, 6)
                    if step == .logMeal { Button(S("home_add_food")) { app.sheet = .add(.carb) }.font(.body.weight(.semibold)).foregroundStyle(Look.green).frame(minHeight: 44) }
                } else { Text(S("home_nothing_to_do")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).padding(.top, 4) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: 26))
        }
    }
}

struct LowCard: View {
    @EnvironmentObject private var app: AppModel
    let level: Level

    var body: some View {
        let brief = app.brief
        let again = app.treatedAt.map { $0.addingTimeInterval(15 * 60) }.flatMap { $0 > app.now ? $0 : nil }
        VStack(alignment: .leading, spacing: 12) {
            Text(again != nil ? S("home_headline_treated") : stillLow(brief) ? S("home_headline_still_low") : S("home_headline_going_low"))
                .font(Look.serif(28, .title)).foregroundStyle(Look.red).frame(maxWidth: .infinity)
            Card(fill: Look.lowCard) {
                Text(arabic ? S("home_do_this_now") : S("home_do_this_now").uppercased()).font(.caption.weight(.semibold)).kerning(arabic ? 0 : 0.8).foregroundStyle(Look.red).padding(.bottom, 4)
                if again != nil { Text(S("home_treated_action", time(app.treatedAt!), time(again!))) }
                else if stillLow(brief) { Text(S("home_low_again_action")) }
                else { Text("\(S("home_low_action_prefix")) \(Text(S("home_low_action_bold")).bold()) \(S("home_low_action_suffix"))") }
                if case .low(let insulin, _, let breakFast)? = brief {
                    if breakFast { Text(S("home_low_break_fast")).bold().foregroundStyle(Look.red).padding(.top, 8) }
                    if insulin > 0 { Text(S("home_low_insulin", String(format: "%.1f", insulin))).font(.subheadline).foregroundStyle(Look.sub).padding(.top, 8) }
                }
            }
            if !app.source.isMadeUp { // sample data gets the look, without buttons that quiet a real alarm
                if let again { Button(SP("home_treated_wait", max(1, Int((again.timeIntervalSince(app.now) / 60).rounded(.up))))) {}.buttonStyle(BigButton(fill: Look.sand, ink: Look.sub)).disabled(true) }
                else { Button(S("home_btn_treated"), action: app.treated).buttonStyle(BigButton(fill: Look.redFill)) }
                HStack(spacing: 8) {
                    Button(S("home_btn_log_carbs")) { app.sheet = .add(.carb) }.buttonStyle(BigButton(fill: Look.card, ink: Look.ink, height: 50)).disabled(app.logbookBroken)
                    if again == nil { Button(S("home_btn_snooze_for", choiceLength(level == .veryLow ? 5 : app.snoozeMinutes(.low, own: app.own))), action: app.snooze).buttonStyle(BigButton(fill: Look.card, ink: Look.ink, height: 50)) }
                }
            }
        }
    }

    private func stillLow(_ brief: Brief?) -> Bool { if case .low(_, true, _)? = brief { true } else { false } }
}

/// Over everything while the app is open and you're under 55.
struct UrgentView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack {
            Spacer()
            Text(S("home_urgent_banner")).font(Look.serif(30, .largeTitle)).accessibilityAddTraits(.isHeader).padding(.bottom, 18)
            if let last = app.feed.readings.last {
                HStack(spacing: 10) {
                    Text(verbatim: "\(last.mgDl)").font(Look.number(168)).kerning(-4).lineLimit(1).minimumScaleFactor(0.6)
                    TrendArrow(trend: app.feed.trend(now: app.now), size: 42)
                }
                .environment(\.layoutDirection, .leftToRight)
                Text("\(S("home_unit_mgdl")) · \(ago(last.at, app.now))")
            }
            Text("\(S("home_urgent_action_prefix")) \(Text(S("home_urgent_action_bold")).bold()) \(S("home_urgent_action_suffix"))").font(.title2).padding(.top, 28)
            Spacer()
            Button(S("home_btn_treated"), action: app.treated).buttonStyle(BigButton(fill: .white, ink: Look.redFill, height: 62))
            Button(action: app.snooze) {
                Text(S("home_btn_snooze_for", length(5))).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 54).overlay(Capsule().stroke(.white, lineWidth: 2)).contentShape(.capsule)
            }
            .buttonStyle(.plain).padding(.top, 6)
            Text(t("Comes back in 5 minutes if you're still under 55 and Sukoon is open.", "هيرجع بعد ٥ دقايق لو لسه تحت ٥٥ وسكون مفتوح.", "سيعود بعد ٥ دقائق إذا كنت ما زلت تحت ٥٥ وكان سكون مفتوحًا.")).font(.subheadline).padding(.top, 6)
        }
        .multilineTextAlignment(.center).foregroundStyle(.white).padding(.horizontal, 28).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.redFill)
        .onAppear { SoundingNow.shared.urgentScreen = true }.onDisappear { SoundingNow.shared.urgentScreen = false }
    }
}
