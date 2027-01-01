import Foundation
import SukoonCore
import SwiftUI

/// The guide hub or one topic. The supplied PlaceView needs a .guide destination for links from other screens.
struct GuideView: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("lang") private var language = ""
    @State private var document: GuideDocument?
    @State private var readFailed = false
    @State private var query = ""

    let topic: String

    var body: some View {
        Group {
            if let document, let selected = document.topic(topic) {
                article(selected, in: document)
            } else {
                Page(title: S("help_title")) {
                    if readFailed { readNotice }
                    if let document { hub(document) }
                }
            }
        }
        .task(id: guideLanguage) { load() }
    }

    private var guideLanguage: String {
        let tag = language.replacingOccurrences(of: "_", with: "-").lowercased()
        if tag == "ar-001" { return "ar-001" }
        if tag == "ar" || tag.hasPrefix("ar-") { return "ar" }
        return tag.isEmpty && arabic ? "ar" : "en"
    }

    private var readNotice: some View {
        if let document, document.language == "en", guideLanguage != "en" {
            return Notice(t("Couldn't open the guide in this language. Showing English.", "الدليل ما فتحش باللغة دي. هنعرضه بالإنجليزي.", "تعذّر فتح الدليل بهذه اللغة. يُعرض بالإنجليزية."))
        }
        return Notice(t("Couldn't open the guide.", "الدليل ما فتحش.", "تعذّر فتح الدليل."))
    }

    private func load() {
        let language = guideLanguage
        do {
            document = try GuideDocument.read(language)
            readFailed = false
        } catch {
            document = language == "en" ? nil : try? GuideDocument.read("en")
            readFailed = true
        }
    }

    @ViewBuilder private func hub(_ guide: GuideDocument) -> some View {
        searchField
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            GuideGettingStarted(steps: guide.start, eyebrow: S("guide_start_here"))
            ForEach(Array(guide.groups.enumerated()), id: \.offset) { _, group in
                topicList(group.topics ?? [], title: group.title)
            }
        } else {
            let found = guide.search(trimmed)
            if found.isEmpty {
                SmallNote(S("guide_no_results", trimmed))
            } else {
                topicList(found)
            }
        }
    }

    private var searchField: some View {
        Rows {
            HStack(spacing: 10) {
                Icon("ic_search", 18).foregroundStyle(Look.sub)
                TextField(S("guide_search"), text: $query).font(.subheadline).submitLabel(.search)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
        }
    }

    @ViewBuilder private func topicList(_ topics: [GuideTopic], title: String? = nil) -> some View {
        if !topics.isEmpty {
            Rows(title: title) {
                ForEach(topics) { item in
                    NavigationLink {
                        GuideView(topic: item.id)
                    } label: {
                        IconRow(icon: item.asset, title: item.title, sub: item.preview) {
                            Icon("ic_chevron", 16).flipsForRightToLeftLayoutDirection(true)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func article(_ item: GuideTopic, in guide: GuideDocument) -> some View {
        Page(title: "") {
            articleHeader(item)
            if let drawing = item.drawing { Drawing(drawing) }
            if readFailed { readNotice }
            ForEach(Array((item.sections ?? []).enumerated()), id: \.offset) { _, section in
                if let heading = section.heading, !heading.isEmpty { Eyebrow(heading) }
                steps(section.steps ?? [])
            }
            tips(item.tips ?? [])
            fixes(item.fixes ?? [])
            related((item.related ?? []).compactMap { guide.topic($0) })
        }
    }

    private func articleHeader(_ item: GuideTopic) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Icon(item.asset)
                    .foregroundStyle(Look.green)
                    .frame(width: 52, height: 52)
                    .background(Look.mist, in: .rect(cornerRadius: 16))
                Text(item.title).font(Look.serif(30, .title)).accessibilityAddTraits(.isHeader)
            }
            if let purpose = item.purpose, !purpose.isEmpty {
                Text(purpose).font(.subheadline).foregroundStyle(Look.sub)
            }
        }
        .padding(.horizontal, 4)
    }

    private func steps(_ steps: [GuideStep]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                stepRow(step, number: index + 1, continues: index < steps.count - 1)
            }
        }
    }

    private func stepRow(_ step: GuideStep, number: Int, continues: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number.formatted())
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Look.green)
                .frame(minWidth: 30, minHeight: 30)
                .background(Look.mist, in: .circle)
            VStack(alignment: .leading, spacing: 8) {
                Text(step.text).font(.body).padding(.top, 4)
                if let path = step.path, !path.isEmpty {
                    HStack(spacing: 8) {
                        Text(path).font(.footnote.weight(.medium)).foregroundStyle(Look.green)
                        if let link = step.link { openButton(link) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Look.mist, in: .rect(cornerRadius: 12))
                } else if let link = step.link {
                    openButton(link)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, continues ? 14 : 0)
        .background(alignment: .leading) {
            if continues {
                Rectangle().fill(Look.green.opacity(0.35))
                    .frame(width: 2).padding(.top, 30).padding(.horizontal, 14)
            }
        }
    }

    @ViewBuilder private func openButton(_ link: String) -> some View {
        if place(for: link) == .help {
            NavigationLink {
                HelpView()
            } label: {
                Pill(S("guide_open"), on: true)
            }
            .buttonStyle(.plain)
        } else if let open = action(for: link) {
            Button(action: open) { Pill(S("guide_open"), on: true) }
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func tips(_ tips: [String]) -> some View {
        if !tips.isEmpty {
            Eyebrow(S("guide_good_to_know"))
            ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                Card {
                    HStack(alignment: .top, spacing: 10) {
                        Icon("ic_sparkle", 16).foregroundStyle(Look.green)
                        Text(tip).font(.subheadline)
                    }
                }
            }
        }
    }

    @ViewBuilder private func fixes(_ fixes: [GuideFix]) -> some View {
        if !fixes.isEmpty {
            Card(title: S("guide_if_not"), fill: Look.notice) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(fixes.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.problem).font(.subheadline.weight(.semibold))
                            Text(item.fix).font(.subheadline)
                        }
                        .foregroundStyle(Look.noticeInk)
                    }
                }
            }
        }
    }

    @ViewBuilder private func related(_ topics: [GuideTopic]) -> some View {
        if !topics.isEmpty {
            Eyebrow(S("guide_related"))
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(topics) { item in
                        NavigationLink {
                            GuideView(topic: item.id)
                        } label: {
                            HStack(spacing: 6) {
                                Icon(item.asset, 15).foregroundStyle(Look.green)
                                Text(item.title).font(.subheadline.weight(.semibold))
                            }
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(Look.card, in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func action(for link: String) -> (() -> Void)? {
        if let destination = place(for: link) {
            switch destination {
            case .sensor, .alarms, .people, .goals, .appearance, .sensorTest, .log:
                return { app.open(destination) }
            default:
                return nil
            }
        }
        switch link {
        case "now": return { app.tab = .now }
        case "today": return { app.tab = .now; app.sheet = .today }
        case "entry_carb": return { app.tab = .now; app.sheet = .add(.carb) }
        case "entry_insulin": return { app.tab = .now; app.sheet = .add(.insulin) }
        case "entry_fingerstick": return { showTrends(.logbook); app.sheet = .add(.fingerstick) }
        case "trends_graph": return { showTrends(.graph) }
        case "trends_logbook": return { showTrends(.logbook) }
        case "trends_insights": return { showTrends(.insights) }
        case "trends_report": return { showTrends(.report) }
        case "trends_ask": return { showTrends(.ask) }
        default: return nil
        }
    }

    private func showTrends(_ part: TrendsPart) {
        app.trends = part
        app.tab = .trends
    }
}

/// Resolves guide links that name pages under You.
func place(for link: String) -> Place? {
    switch link {
    case "sensor", "sensor_start": return .sensor
    case "sensor_test": return .sensorTest
    case "alarms": return .alarms
    case "people": return .people
    case "insulin": return .insulin
    case "reminders": return .reminders
    case "meter": return .meter
    case "supplies": return .supplies
    case "clinic": return .clinic
    case "fitness", "goals": return .goals
    case "apps": return .apps
    case "reports", "backup": return .backup
    case "appearance": return .appearance
    case "widgets": return .widgets
    case "help": return .help
    case "profile": return .profile
    case "lock": return .lock
    case "health": return .health
    case "log": return .log
    default: return nil
    }
}

/// The guide's groups, start steps and search.
private struct GuideDocument {
    let language: String
    let start: [GuideSetupStep]
    let groups: [GuideGroup]

    private var topics: [GuideTopic] { groups.flatMap { $0.topics ?? [] } }

    func topic(_ id: String) -> GuideTopic? { topics.first { $0.id == id } }

    func search(_ query: String) -> [GuideTopic] {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map { String($0) }
        guard !words.isEmpty else { return [] }
        return topics.filter { item in
            let text = item.searchable
            return words.allSatisfy { text.contains($0) }
        }
    }

    static func read(_ language: String) throws -> Self {
        let name = "guide-\(language)"
        let bundle = Bundle.main
        let file = bundle.url(forResource: name, withExtension: "json", subdirectory: "Guide")
            ?? bundle.url(forResource: name, withExtension: "json")
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        let data = try Data(contentsOf: file)
        let content = try JSONDecoder().decode(GuideFile.self, from: Data(latin(String(decoding: data, as: UTF8.self)).utf8))
        return Self(language: language, start: content.start ?? [], groups: content.groups ?? [])
    }
}

/// The top level of a bundled guide file.
private struct GuideFile: Decodable {
    let start: [GuideSetupStep]?
    let groups: [GuideGroup]?
}

/// A heading and its topics.
private struct GuideGroup: Decodable {
    let title: String
    let topics: [GuideTopic]?
}

/// A topic with its card summary, instructions and related links.
private struct GuideTopic: Decodable, Identifiable {
    let id: String
    let icon: String?
    let title: String
    let purpose: String?
    let summary: String?
    let sections: [GuideSection]?
    let tips: [String]?
    let fixes: [GuideFix]?
    let related: [String]?

    private enum CodingKeys: String, CodingKey {
        case id, icon, title, summary, sections, tips, fixes, related
        case purpose = "for"
    }

    var preview: String {
        if let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return summary }
        return purpose ?? ""
    }

    /// Technical topics have none, and a drawing never stands in for a step.
    var drawing: String? {
        switch id {
        case "share": "people"
        case "mfp": "walk"
        case "running", "learning", "sites", "range", "calibration", "libre": nil
        default: id
        }
    }

    var asset: String {
        switch icon {
        case "ic_sensor", "ic_drop", "ic_sync", "ic_help", "ic_bell", "ic_phone", "ic_food",
             "ic_insulin", "ic_sparkle", "ic_clock", "ic_eye", "ic_doc", "ic_contrast",
             "ic_people", "ic_link", "ic_lock", "ic_walk", "ic_box", "ic_clinic", "ic_mic":
            return icon ?? "ic_help"
        default:
            return "ic_help"
        }
    }

    var searchable: String {
        var lines = [title, purpose ?? "", preview]
        for section in sections ?? [] {
            if let heading = section.heading { lines.append(heading) }
            for step in section.steps ?? [] {
                lines.append(step.text)
                if let path = step.path { lines.append(path) }
            }
        }
        lines.append(contentsOf: tips ?? [])
        for fix in fixes ?? [] {
            lines.append(fix.problem)
            lines.append(fix.fix)
        }
        return lines.joined(separator: " ").lowercased()
    }
}

/// One numbered section.
private struct GuideSection: Decodable {
    let heading: String?
    let steps: [GuideStep]?
}

/// One instruction with an optional path and link.
private struct GuideStep: Decodable {
    let text: String
    let path: String?
    let link: String?
}

/// A problem and what to check.
private struct GuideFix: Decodable {
    let problem: String
    let fix: String
}

/// A setup step that opens a page under You.
struct GuideSetupStep: Decodable {
    static let alarmsOpened = "guide.alarmsOpened"
    static let startDismissed = "guide.startDismissed"
    static let finishDismissed = "guide.finishDismissed"

    let title: String
    let link: String

    static var iPhone: [Self] {
        [
            Self(title: t("Bring in your readings", "هات قرايات السكر", "اجلب قراءاتك"), link: "sensor"),
            Self(title: t("Open Alarms & sounds", "افتح التنبيهات والأصوات", "افتح المنبّهات والأصوات"), link: "alarms"),
            Self(title: t("Add an emergency contact", "ضيف حد للطوارئ", "أضف جهة اتصال للطوارئ"), link: "people")
        ]
    }

    @MainActor static func hasReadings(_ app: AppModel) -> Bool {
        app.own && !app.source.isMadeUp && !app.offline && app.feed.isFresh(now: app.now)
    }
}

/// The first setup list, shared by Help and the guide.
struct GuideGettingStarted: View {
    @EnvironmentObject private var app: AppModel
    let steps: [GuideSetupStep]
    let eyebrow: String

    var body: some View {
        let items = steps.filter { ["sensor", "alarms", "help", "people"].contains($0.link) }
        let done = items.map { completed($0.link) }
        let finished = !done.isEmpty && done.allSatisfy { $0 }
        Group {
            if app.own, !items.isEmpty, !finished, !app.prefs.seen.contains(GuideSetupStep.startDismissed) {
                GuideChecklist(eyebrow: eyebrow, title: S("guide_start_title"), steps: items, done: done, onStep: open) {
                    app.prefs.seen.insert(GuideSetupStep.startDismissed)
                }
            }
        }
        .onChange(of: finished, initial: true) { _, finished in
            if app.own, finished { app.prefs.seen.insert(GuideSetupStep.startDismissed) }
        }
    }

    private func completed(_ link: String) -> Bool {
        switch link {
        case "sensor": return GuideSetupStep.hasReadings(app)
        case "alarms", "help": return app.prefs.seen.contains(GuideSetupStep.alarmsOpened)
        case "people": return !app.prefs.contacts.isEmpty
        default: return false
        }
    }

    private func open(_ link: String) {
        guard let destination = place(for: link == "help" ? "alarms" : link) else { return }
        if destination == .alarms { app.prefs.seen.insert(GuideSetupStep.alarmsOpened) }
        app.open(destination)
    }
}

/// Setup progress and the pages for each step.
struct GuideChecklist: View {
    let eyebrow: String
    let title: String
    let steps: [GuideSetupStep]
    let done: [Bool]
    let onStep: (String) -> Void
    let onDismiss: () -> Void

    private var count: Int { done.filter { $0 }.count }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: eyebrow) { Text(S("guide_progress", count, steps.count)) }
                Text(title).font(Look.serif(24)).accessibilityAddTraits(.isHeader)
                progress
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    item(step, at: index)
                }
                Button(action: onDismiss) { Pill(S("start_dismiss")) }
                    .buttonStyle(.plain)
            }
        }
    }

    private var progress: some View {
        let fraction = CGFloat(count) / CGFloat(max(steps.count, 1))
        return GeometryReader { geometry in
            Capsule().fill(Look.green)
                .frame(width: geometry.size.width * fraction)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 4)
        .background(Look.sand, in: .capsule)
        .accessibilityHidden(true)
    }

    private func item(_ step: GuideSetupStep, at index: Int) -> some View {
        let checked = done.indices.contains(index) && done[index]
        let next = done.firstIndex(of: false) == index
        return Button { onStep(step.link) } label: {
            HStack(spacing: 12) {
                badge(index + 1, checked: checked, next: next)
                Text(step.title)
                    .font(.subheadline.weight(next ? .semibold : .regular))
                    .strikethrough(checked)
                    .foregroundStyle(checked ? Look.sub : Look.ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !checked {
                    Icon("ic_chevron", 16).flipsForRightToLeftLayoutDirection(true).foregroundStyle(Look.sub)
                }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(checked ? t("Done", "تم", "تم") : t("To do", "لسه", "متبقٍ"))
    }

    private func badge(_ number: Int, checked: Bool, next: Bool) -> some View {
        ZStack {
            Circle().fill(checked ? Look.mist : Look.card)
            if checked {
                Icon("ic_check", 14).foregroundStyle(Look.green)
            } else {
                Circle().strokeBorder(next ? Look.green : Look.line, lineWidth: 1.5)
                Text(number.formatted()).font(.footnote.weight(.semibold))
                    .foregroundStyle(next ? Look.green : Look.sub)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}
