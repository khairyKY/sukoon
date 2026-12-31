import SwiftUI
import WidgetKit

@main
struct SukoonWidgets: WidgetBundle {
    var body: some Widget {
        QuietWidget()
        ColourWidget()
        CardWidget()
        GraphWidget()
        RingWidget()
        NowWidget()
        LockWidget()
        LiveWidget()
    }
}

struct QuietWidget: Widget { var body: some WidgetConfiguration { home(.quiet, "Quiet", [.systemSmall, .systemMedium]) } }
struct ColourWidget: Widget { var body: some WidgetConfiguration { home(.colour, "Colour", [.systemSmall, .systemMedium]) } }
struct CardWidget: Widget { var body: some WidgetConfiguration { home(.card, "Number + graph", [.systemSmall, .systemMedium, .systemLarge]) } }
struct GraphWidget: Widget { var body: some WidgetConfiguration { home(.graph, "Graph", [.systemMedium]) } }
struct RingWidget: Widget { var body: some WidgetConfiguration { home(.ring, "Ring", [.systemSmall]) } }
struct NowWidget: Widget { var body: some WidgetConfiguration { home(.now, "Now", [.systemSmall]) } }

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lock", provider: Provider()) { entry in
            Sized { LockFace(size: $0, content: entry.content, words: entry.words) }.containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Lock Screen")
        .description("Not an alarm: it can be minutes behind.")
        .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}

func home(_ look: Look, _ name: LocalizedStringKey, _ families: [WidgetFamily]) -> some WidgetConfiguration {
    StaticConfiguration(kind: look.rawValue, provider: Provider()) { entry in
        Sized { Face(look: look, size: $0, content: entry.content, words: entry.words) }
            .containerBackground(for: .widget) { Backdrop(look: look, content: entry.content) }
    }
    .configurationDisplayName(name)
    .description("Not an alarm: it can be minutes behind.")
    .supportedFamilies(families)
}

private struct Backdrop: View {
    let look: Look, content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View { look.surface(content, Palette(night: scheme == .dark)) }
}

private struct Sized<Inside: View>: View {
    @ViewBuilder let inside: (Size) -> Inside
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .systemMedium: inside(.medium)
        case .systemLarge: inside(.large)
        case .accessoryInline: inside(.inline)
        case .accessoryCircular: inside(.circular)
        case .accessoryRectangular: inside(.rectangular)
        default: inside(.small)
        }
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let content: Content
    let words: Words
}

struct Provider: TimelineProvider {
    private var phoneLanguage: String { Locale.preferredLanguages.first ?? "en" }

    func placeholder(in context: Context) -> Entry {
        let now = Date()
        return Entry(date: now, content: .glucose(Glucose(Sample.steady(now), now: now)!), words: Words(phoneLanguage)) // iOS blurs it out
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) } // the widget gallery
        Task { completion(await entries()[0]) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // iOS decides when this really happens; opening the app always refreshes.
        Task { completion(Timeline(entries: await entries(), policy: .after(Date().addingTimeInterval(15 * 60)))) }
    }

    private func entries() async -> [Entry] {
        let answer = await Feed.load(), now = Date(), words = Words(Store.link()?.lang ?? phoneLanguage)
        switch answer {
        case .failure(let why): return [Entry(date: now, content: .message(why.words), words: words)]
        case .success(let readings):
            let moments = Glucose.moments(readings, now: now)
            return moments.map { at in
                Entry(date: at, content: Glucose(readings, now: at).map(Content.glucose) ?? .message(\.noReadings), words: words)
            }
        }
    }
}
