import SukoonCore
import SwiftUI

/// The glucose graph, its range summary, and the readings behind it.
struct TrendsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.layoutDirection) private var direction
    private var locale: Locale { wordsLocale }
    @State private var hours = 3
    @State private var selectedDay: Date?
    @State private var loaded: Load?

    /// Identifies whose readings belong in the selected window.
    private struct Window: Hashable {
        let source: Source
        let account: UUID?
        let person: UUID?
        let hours: Int
        let day: Date?
    }

    /// Reloads history when the window changes or the live feed catches up.
    private struct Request: Equatable {
        let window: Window
        let latest: Date?
        let count: Int
        let offline: Bool
    }

    /// Keeps the last result and any refresh failure for its window.
    private struct Load {
        let window: Window
        let readings: [Reading]
        let failed: Bool
    }

    private let ranges = [3, 6, 12, 24, 168, 336]

    private var window: Window {
        Window(source: app.source, account: app.me, person: app.person?.id,
               hours: hours, day: app.own ? selectedDay : nil)
    }

    var body: some View {
        let wanted = window
        let end = wanted.day.flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0) } ?? app.now
        let start = end.addingTimeInterval(-Double(wanted.hours) * 3_600)
        let result = loaded.flatMap { $0.window == wanted ? $0 : nil }
        let part = visibleReadings(result, from: start, to: end, past: wanted.day != nil)
        let failed = result?.failed == true || (app.source == .cloud && app.offline)
        let connecting = app.source == .cloud && app.person == nil && !app.loaded
        let request = Request(window: wanted, latest: app.feed.readings.last?.at,
                              count: app.feed.readings.count, offline: app.offline)

        Page(title: S("graph_title")) {
            notices
            if let latest = part.last { header(latest) }
            if app.own { dayBar }
            chart(part, from: start, to: end, loading: result == nil || connecting, failed: failed)
                .id(wanted)
            Chips(options: ranges.map { ($0, rangeLabel($0)) }, chosen: $hours)
            if !part.isEmpty {
                GraphRangeStats(readings: part, hours: hours, range: rangeLabel(hours),
                                targetHigh: app.prefs.targetHigh, coverage: coverage(part, from: start, to: end))
                GraphReadings(readings: part, now: app.now).id(wanted)
            }
        }
        .task(id: request) { await read(wanted, from: start) }
        .onChange(of: app.person?.id) { selectedDay = nil }
        .onChange(of: app.source) { selectedDay = nil }
        .onChange(of: app.me) { selectedDay = nil }
    }

    @ViewBuilder private var notices: some View {
        if app.source.isMadeUp {
            Notice(S("graph_demo_chip"), fill: Look.lowCard, ink: Look.red)
        } else if !app.own, let person = app.person {
            Notice(person.name)
        }
        if app.own && app.logbookBroken {
            Notice(t("Couldn't read your logbook.", "مقدرناش نقرا سجلّك.", "تعذّرت قراءة سجلك."))
        }
    }

    private func header(_ reading: Reading) -> some View {
        let age = max(0, Int(app.now.timeIntervalSince(reading.at) / 60))
        let when = age == 0 ? S("graph_just_now") : SP("graph_min_ago", age, age)
        let trend = reading.trend.flatMap { TrendDirection(code: $0) }
        let latestTrend = app.feed.readings.last?.at == reading.at ? app.feed.trend(now: app.now) : nil
        let direction = trend ?? latestTrend.flatMap { TrendDirection(code: $0) }
        let stale = app.now.timeIntervalSince(reading.at) > Feed.freshFor
        let details = [S("home_unit_mgdl"), direction.map(graphTrendWord), when]
            .compactMap { $0 }.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 2) {
            GraphValue(mgDl: reading.mgDl, trend: direction?.code, large: true, muted: stale)
            Text(details).font(.footnote).foregroundStyle(Look.sub)
        }
        .accessibilityElement(children: .combine)
    }

    private var dayBar: some View {
        HStack {
            dayButton(previous: true)
            Spacer(minLength: 8)
            Text(selectedDay.map { graphDay($0, now: app.now) } ?? S("graph_today"))
                .font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            Spacer(minLength: 8)
            dayButton(previous: false)
        }
    }

    private func dayButton(previous: Bool) -> some View {
        let enabled = previous || selectedDay != nil
        let angle = previous == (direction == .leftToRight) ? 0.0 : 180.0
        let label = previous
            ? t("Previous day", "اليوم اللي قبله", "اليوم السابق")
            : t("Next day", "اليوم اللي بعده", "اليوم التالي")

        return RoundButton(icon: "ic_back", label: label) { moveDay(previous ? -1 : 1) }
            .environment(\.layoutDirection, .leftToRight)
            .rotationEffect(.degrees(angle))
            .disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }

    private func moveDay(_ step: Int) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: app.now)
        guard let next = calendar.date(byAdding: .day, value: step, to: selectedDay ?? today) else { return }
        selectedDay = next < today ? next : nil
        if selectedDay != nil { hours = 24 }
    }

    private func chart(_ part: [Reading], from: Date, to: Date, loading: Bool, failed: Bool) -> some View {
        let error = t("Can't reach Sukoon. Check the internet.", "مش قادر أوصل لسكون. اتأكد من النت.", "تعذّر الوصول إلى سكون. تحقّق من الإنترنت.")
        return Card {
            if part.isEmpty {
                ZStack {
                    if loading && !failed { ProgressView().tint(Look.green) }
                    else { Text(failed ? error : S("graph_empty")).font(.subheadline).foregroundStyle(Look.sub) }
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 240)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if failed { Notice(error, fill: Look.notice, ink: Look.noticeInk) }
                    SmallNote(S("graph_tap_hint"))
                    GlucoseChart(readings: part, from: from, to: to, pricks: app.pricks, axes: true)
                        .frame(height: 240)
                    GraphLogStrip(entries: app.mine, from: from, to: to)
                }
            }
        }
    }

    private func rangeLabel(_ hours: Int) -> String {
        hours <= 24 ? S("graph_range_hours", hours) : S("graph_range_days", hours / 24)
    }

    private func read(_ wanted: Window, from: Date) async {
        // Longer requests allow for the history cache and the time elapsed since the last clock tick.
        let span = app.now.timeIntervalSince(from) + 600
        let days = wanted.day == nil && wanted.hours <= 24 ? 1 : max(2, Int(ceil(span / 86_400)))
        do {
            let readings = try await app.readings(days: days)
            guard !Task.isCancelled, window == wanted else { return }
            loaded = Load(window: wanted, readings: readings, failed: false)
        } catch {
            guard !Task.isCancelled, window == wanted else { return }
            let kept = loaded.flatMap { $0.window == wanted ? $0.readings : nil } ?? []
            loaded = Load(window: wanted, readings: kept, failed: true)
        }
    }

    private func visibleReadings(_ result: Load?, from: Date, to: Date, past: Bool) -> [Reading] {
        guard let result else { return [] }
        let visible = (result.readings + app.feed.readings).lazy.filter {
            $0.at >= from && (past ? $0.at < to : $0.at <= to)
        }
        let byTime = Dictionary(visible.map { ($0.at, $0) }, uniquingKeysWith: { _, live in live })
        return byTime.values.sorted { $0.at < $1.at }
    }

    private func coverage(_ part: [Reading], from: Date, to: Date) -> String? {
        guard let first = part.first, to.timeIntervalSince(first.at) < to.timeIntervalSince(from) * 0.9 else { return nil }
        let date = day(first.at)
        let clock = time(first.at)
        return t("Readings here start \(date), \(clock).", "القرايات هنا بتبدأ \(date)، \(clock).", "تبدأ القراءات هنا \(date)، \(clock).")
    }
}

/// Marks logged meals and insulin along the graph's time axis.
private struct GraphLogStrip: View {
    let entries: [LogEntry]
    let from: Date
    let to: Date

    var body: some View {
        let marks = entries.filter { entry in
            guard entry.at >= from, entry.at <= to else { return false }
            return (entry.kind == .carb && !entry.treatment) || entry.kind == .insulin || entry.kind == .basal
        }
        if !marks.isEmpty {
            HStack(spacing: 6) {
                GeometryReader { plot in
                    let span = to.timeIntervalSince(from)
                    let inset = min(9, plot.size.width / 2)
                    let width = plot.size.width - 2 * inset
                    ForEach(marks) { entry in
                        let fraction = CGFloat(entry.at.timeIntervalSince(from) / span)
                        mark(entry).position(x: inset + width * fraction, y: entry.kind == .carb ? 9 : 27)
                    }
                }
                // Leave room for the chart's trailing glucose labels.
                Text(verbatim: "180").font(.caption2).hidden().accessibilityHidden(true)
            }
            .frame(height: 36)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func mark(_ entry: LogEntry) -> some View {
        let meal = entry.kind == .carb
        let label = meal ? t("Meal", "وجبة", "وجبة") : t("Insulin", "أنسولين", "أنسولين")
        return ZStack {
            Icon(meal ? "ic_food" : "ic_insulin", 12).foregroundStyle(meal ? Look.green : Look.violet)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) · \(time(entry.at))")
    }
}

/// Shows the five standard glucose bands and the selected window's metrics.
private struct GraphRangeStats: View {
    private var locale: Locale { wordsLocale }
    let readings: [Reading]
    let hours: Int
    let range: String
    let targetHigh: Int
    let coverage: String?

    private typealias Bracket = GlucoseMetrics.RangeBracket

    var body: some View {
        let samples = readings.map { GlucoseSample(timestamp: $0.at, glucoseMgDl: $0.mgDl) }
        let shares = GlucoseMetrics.timeInRange(samples)
        let mean = GlucoseMetrics.mean(samples)

        Card(note: coverage) {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(S("graph_tir_title", range))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(percent(shares[.inRange, default: 0])).font(Look.figure(34))
                    Text(S("graph_in_range")).font(.subheadline).foregroundStyle(Look.sub)
                }
                if targetHigh < TargetRange.defaultHigh {
                    let yours = GlucoseMetrics.timeInRange(samples, high: targetHigh)
                    Text(S("graph_in_your_range", targetHigh, percent(yours[.inRange, default: 0])))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
                }
                bar(shares)
                legend(shares)
                Text(averageLine(mean)).font(.subheadline)
                if hours >= 24 { SmallNote(S("graph_gmi_note")) }
            }
        }
    }

    private func bar(_ shares: [Bracket: Double]) -> some View {
        GeometryReader { plot in
            HStack(spacing: 0) {
                ForEach(Bracket.allCases, id: \.self) { band in
                    let share = shares[band, default: 0]
                    if share > 0 {
                        color(band).frame(width: plot.size.width * CGFloat(share / 100))
                    }
                }
            }
            .frame(width: plot.size.width, height: plot.size.height, alignment: .leading)
        }
        .frame(height: 12).background(Look.line).clipShape(.capsule)
        .environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
    }

    private func legend(_ shares: [Bracket: Double]) -> some View {
        Flow(gap: 10) {
            ForEach(Bracket.allCases, id: \.self) { band in
                HStack(spacing: 4) {
                    Circle().fill(color(band)).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(verbatim: "\(bounds(band))  \(percent(shares[band, default: 0]))")
                        .font(.footnote).foregroundStyle(Look.sub)
                }
            }
        }
    }

    private func averageLine(_ mean: Double) -> String {
        let average = S("graph_average", Int(mean.rounded()))
        guard hours >= 24 else { return average }
        let gmi = GlucoseMetrics.gmiPercent(mean)
        let value = gmi.formatted(.number.precision(.fractionLength(1)).locale(locale))
        return "\(average) · \(S("graph_gmi", value))"
    }

    private func percent(_ share: Double) -> String {
        let small = share > 0 && share < 0.5
        let fraction = (small ? 1 : share.rounded()) / 100
        let value = fraction.formatted(.percent.precision(.fractionLength(0)).locale(locale))
        return small ? "<" + value : value
    }

    private func bounds(_ band: Bracket) -> String {
        func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }
        switch band {
        case .veryLow: return "<\(number(54))"
        case .low: return "\(number(54))–\(number(69))"
        case .inRange: return "\(number(70))–\(number(180))"
        case .high: return "\(number(181))–\(number(250))"
        case .veryHigh: return ">\(number(250))"
        }
    }

    private func color(_ band: Bracket) -> Color {
        switch band {
        case .veryLow: return Look.berry
        case .low: return Look.red
        case .inRange: return Look.range
        case .high: return Look.amberFill
        case .veryHigh: return Look.amber
        }
    }
}

/// Shows the latest reading in each five-minute bucket, grouped by local day.
private struct GraphReadings: View {
    let readings: [Reading]
    let now: Date
    @State private var limit = 60

    var body: some View {
        let page = readingPage()
        let rows = page.days.reduce(0) { $0 + $1.rows.count }
        let height = min(420, CGFloat(rows) * 50 + CGFloat(page.days.count) * 44)

        Titled(title: S("graph_readings")) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(page.days, id: \.date) { group in
                            Section {
                                ForEach(group.rows, id: \.key) { row in readingRow(row) }
                            } header: {
                                Eyebrow(graphDay(group.date, now: now))
                                    .padding(.horizontal, 12).frame(minHeight: 44).background(Look.card)
                            }
                        }
                    }
                }
                .frame(height: height).background(Look.card, in: .rect(cornerRadius: 26))
                .clipShape(.rect(cornerRadius: 26))
                if page.more {
                    Button { limit += 60 } label: {
                        Pill(t("Show more", "اعرض أكتر", "عرض المزيد"))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func readingPage() -> (days: [ReadingDay], more: Bool) {
        var newest: [Reading] = []
        var lastBucket: Double?
        for reading in readings.reversed() {
            let bucket = floor(reading.at.timeIntervalSince1970 / 300)
            guard bucket != lastBucket else { continue }
            lastBucket = bucket
            newest.append(reading)
            if newest.count > limit { break }
        }

        let more = newest.count > limit
        var days = GraphMath.readingDays(Array(newest.reversed()))
        if more, let oldest = days.popLast(), oldest.rows.count > 1 {
            days.append(ReadingDay(date: oldest.date, rows: Array(oldest.rows.dropLast())))
        }
        return (days, more)
    }

    private func readingRow(_ row: ReadingRowText) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(time(row.time)).font(.subheadline).foregroundStyle(Look.sub).monospacedDigit()
                GraphValue(mgDl: row.mgDl, trend: row.trend)
                Spacer(minLength: 0)
                if let delta = row.delta {
                    Text(verbatim: delta > 0 ? "+\(delta)" : "\(delta)")
                        .font(.footnote).foregroundStyle(Look.sub)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 49)
            Rectangle().fill(Look.line).frame(height: 1).padding(.leading, 16)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Keeps the glucose figure and its directional arrow together in either language.
private struct GraphValue: View {
    private var locale: Locale { wordsLocale }
    let mgDl: Int
    let trend: Int?
    var large = false
    var muted = false

    var body: some View {
        let level = Level(mgDl)
        let color = muted ? Look.sub : level == .inRange ? Look.ink : level.color
        let direction = trend.flatMap { TrendDirection(code: $0) }
        let number = mgDl.formatted(.number.locale(locale))

        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: number).font(large ? Look.figure(56) : .body.weight(.semibold))
            if let direction {
                Text(verbatim: arrow(direction)).font(large ? .title : .body).accessibilityHidden(true)
            }
        }
        .foregroundStyle(color)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(!large && direction != nil ? "\(number) · \(direction.map(graphTrendWord) ?? "")" : number)
    }

    private func arrow(_ trend: TrendDirection) -> String {
        switch trend {
        case .fallingFast: return "↓"
        case .falling: return "↘"
        case .steady: return "→"
        case .rising: return "↗"
        case .risingFast: return "↑"
        }
    }
}

private func graphTrendWord(_ trend: TrendDirection) -> String {
    switch trend {
    case .fallingFast: return S("home_trend_falling_fast")
    case .falling: return S("home_trend_falling")
    case .steady: return S("home_trend_steady")
    case .rising, .risingFast: return S("home_trend_rising")
    }
}

private func graphDay(_ date: Date, now: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDate(date, inSameDayAs: now) { return S("graph_today") }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
       calendar.isDate(date, inSameDayAs: yesterday) { return S("graph_yesterday") }
    return day(date)
}
