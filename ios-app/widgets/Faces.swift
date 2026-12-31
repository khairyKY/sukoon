import SwiftUI
import WidgetKit

// The widgets' looks, ported from the Android app (GlucoseWidget.kt) and web/widget/sukoon-widget.js.

enum Look: String, CaseIterable { case quiet, colour, now, card, graph, ring }
enum Size { case small, medium, large, inline, circular, rectangular }

/// What there is to show: a reading, or the reason there isn't one.
enum Content {
    case glucose(Glucose)
    case message(KeyPath<Words, String>)
}

extension Color {
    init(_ hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct Palette {
    let night: Bool
    var surface: Color { night ? Color(0x10201B) : Color(0xFBF9F4) }
    var text: Color { night ? Color(0xE4DFD4) : Color(0x2B2822) }
    var muted: Color { night ? Color(0xA6B1AA) : Color(0x5E6B64) }
    var line: Color { night ? Color(0x82BBA0) : Color(0x3E7A63) }
    static let high = Color(0xC88A3E), low = Color(0xC9564B), inRange = Color(0x3E7A63), old = Color(0xA39A8B)

    /// Small coloured words: a step darker by day and lighter by night than the lines, so they stay readable.
    func tone(_ level: Level?) -> Color {
        switch level {
        case .veryLow, .low: night ? Color(0xF0A097) : Color(0xA23F35)
        case .high: night ? Color(0xE5B877) : Color(0x8A5A1E)
        case .inRange: night ? Color(0xA8D3BE) : Color(0x2E5C4A)
        case nil: muted
        }
    }
    func number(_ level: Level?) -> Color { level == .inRange ? text : tone(level) }
}

extension Look {
    func surface(_ content: Content, _ palette: Palette) -> Color {
        switch self {
        case .now: return Color(0x1E2B26)
        case .colour:
            guard case .glucose(let g) = content else { return Palette.old }
            switch g.level {
            case .veryLow, .low: return Palette.low
            case .high: return Palette.high
            case .inRange: return Palette.inRange
            case nil: return Palette.old
            }
        default: return palette.surface
        }
    }
}

/// One Home Screen widget, without its background.
struct Face: View {
    let look: Look
    let size: Size
    let content: Content
    let words: Words
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(night: scheme == .dark || look == .now)
        Group {
            switch content {
            case .message(let text):
                Text(words[keyPath: text]).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center)
                    .foregroundStyle(look == .colour ? .white : palette.muted)
            case .glucose(let g):
                GeometryReader { space in
                    HomeFace(look: look, size: size, g: g, words: words, palette: palette, space: space.size)
                        .frame(width: space.size.width, height: space.size.height)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(g, words))
            }
        }
        .speaking(words)
    }
}

/// VoiceOver: the time of the reading comes with it, and an old number is called the last one.
private func spoken(_ g: Glucose, _ words: Words) -> String {
    let time = clock(g.latest.at)
    guard g.level != nil else { return "\(words.state(nil)), \(words.last(g.latest.value)), \(time)" }
    return [String(g.latest.value), g.latest.trend.map(words.trend), words.state(g.level), time].compactMap { $0 }.joined(separator: ", ")
}

func clock(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_GB")
    f.dateFormat = "HH:mm"
    return f.string(from: date)
}

extension View {
    /// The app's language, whatever the phone's is; digits stay 0-9 as in the app.
    func speaking(_ words: Words) -> some View {
        environment(\.layoutDirection, words.ar ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: words.ar ? "ar_EG@numbers=latn" : "en_GB"))
    }
}

/// How old the reading is. iOS counts this up by itself, so it stays true between refreshes.
struct Age: View {
    let at: Date
    let words: Words
    var body: some View {
        let ticking = Text(at, style: .relative)
        return (words.ar ? Text(verbatim: "من ") + ticking : ticking + Text(verbatim: " ago")).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// The number and its arrow; dashes and no arrow once old. Reads number, arrow in Arabic too.
struct Number: View {
    let g: Glucose
    let size: CGFloat
    let color: Color
    var body: some View {
        HStack(spacing: max(3, size * 0.08)) {
            Text(verbatim: g.stale ? "---" : String(g.latest.value)).font(.system(size: size, design: .serif))
            if !g.stale, let trend = g.latest.trend { Arrow(trend: trend).font(.system(size: size * 0.42, weight: .semibold)) }
        }
        .foregroundStyle(color)
        .lineLimit(1).minimumScaleFactor(0.6)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct Arrow: View {
    let trend: Int
    var body: some View { Image(systemName: ["arrow.down", "arrow.down.right", "arrow.right", "arrow.up.right", "arrow.up"][trend + 2]) }
}

/// The last 3 hours: the 70–180 band, the line, and dots for what was outside it. A gap over 20 minutes breaks the line.
struct Chart: View {
    let g: Glucose
    let line: Color
    var plain = false // Lock Screen: one colour
    var body: some View {
        Canvas { canvas, size in
            let stroke = min(size.height / 60 + 1.5, 3.5), margin = stroke * 2
            let top = Double(max(200, (g.graph.map(\.value).max() ?? 0) + 20)), bottom = 40.0
            func y(_ v: Int) -> CGFloat { size.height - (min(max(Double(v), bottom), top) - bottom) / (top - bottom) * (size.height - margin * 2) - margin }
            func x(_ at: Date) -> CGFloat { size.width - margin - g.now.timeIntervalSince(at) / Double(Glucose.graphHours * 3600) * (size.width - margin * 2) }
            canvas.fill(Path(CGRect(x: 0, y: y(180), width: size.width, height: y(70) - y(180))), with: .color(line.opacity(0.15)))
            var path = Path(), previous: Date?
            for r in g.graph {
                let point = CGPoint(x: x(r.at), y: y(r.value))
                if let previous, r.at.timeIntervalSince(previous) <= 20 * 60 { path.addLine(to: point) } else { path.move(to: point) }
                previous = r.at
            }
            canvas.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
            func dot(_ r: Reading, _ radius: CGFloat, _ color: Color) {
                canvas.fill(Path(ellipseIn: CGRect(x: x(r.at) - radius, y: y(r.value) - radius, width: radius * 2, height: radius * 2)), with: .color(color))
            }
            if !plain { for r in g.graph where r.value < 70 || r.value > 180 { dot(r, stroke * 0.9, r.value < 70 ? Palette.low : Palette.high) } }
            if let last = g.graph.last { dot(last, stroke * 1.8, g.stale ? line.opacity(0.4) : line) }
        }
        .environment(\.layoutDirection, .leftToRight)
        .opacity(g.stale ? 0.5 : 1)
    }
}

struct Ring: View {
    let percent: Int?
    let color: Color
    var body: some View {
        GeometryReader { space in
            let width = min(space.size.width, space.size.height) * 0.085
            ZStack {
                Circle().inset(by: width / 2).stroke(color.opacity(0.2), lineWidth: width)
                Circle().inset(by: width / 2).trim(from: 0, to: Double(percent ?? 0) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight) // from the top, clockwise, in Arabic too
    }
}

private struct HomeFace: View {
    let look: Look, size: Size, g: Glucose, words: Words, palette: Palette, space: CGSize

    private var small: Bool { size == .small }
    private var numberSize: CGFloat { small ? min(max(space.width * 0.32, 28), 66) : min(max(space.height * 0.36, 34), 70) }
    private var state: String { g.stale ? "\(words.state(nil)) · \(words.last(g.latest.value))" : words.state(g.level) }
    private func caption(_ size: CGFloat = 12) -> Font { .system(size: size, weight: .medium) }

    @ViewBuilder var body: some View {
        switch look {
        case .quiet: quiet
        case .colour: colour
        case .now: now
        case .card: card
        case .graph: graph
        case .ring: ring
        }
    }

    // A: quiet. Colour only out of range.
    @ViewBuilder private var quiet: some View {
        let stateText = Text(verbatim: state).font(.system(size: 12, weight: .bold)).foregroundStyle(palette.tone(g.level)).lineLimit(1).minimumScaleFactor(0.7)
        if small {
            VStack(alignment: .leading, spacing: 0) {
                Age(at: g.latest.at, words: words).font(caption()).foregroundStyle(palette.muted)
                Spacer(minLength: 0)
                Number(g: g, size: numberSize, color: palette.number(g.level))
                Spacer(minLength: 0)
                stateText
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    HStack(spacing: 5) { Circle().fill(palette.tone(g.level)).frame(width: 7, height: 7); stateText }
                    Spacer()
                    Age(at: g.latest.at, words: words).font(caption()).foregroundStyle(palette.muted).multilineTextAlignment(.trailing)
                }
                Spacer(minLength: 4)
                HStack(spacing: 16) {
                    Number(g: g, size: numberSize, color: palette.number(g.level)).fixedSize()
                    Chart(g: g, line: palette.line).frame(height: numberSize * 1.1)
                }
                Spacer(minLength: 4)
                Text(verbatim: words.unit).font(caption(12.5)).foregroundStyle(palette.muted)
            }
        }
    }

    // B: the range's colour is the tile, white on it; grey once old.
    private var colour: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: state).font(.system(size: 12, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                Age(at: g.latest.at, words: words).font(caption())
                Spacer(minLength: 0)
                Number(g: g, size: numberSize, color: .white)
                Spacer(minLength: 0)
                if g.level == .low || g.level == .veryLow {
                    Text(verbatim: words.fastCarbs).font(.system(size: 12.5, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !small {
                Ring(percent: g.inRangeToday, color: .white).overlay {
                    VStack(spacing: 0) {
                        Text(verbatim: g.inRangeToday.map { "\($0)%" } ?? "–").font(.system(size: 28, design: .serif))
                        Text(verbatim: words.inRange).font(.system(size: 11))
                    }
                }
            }
        }
        .foregroundStyle(.white)
    }

    // C: Now. Android's next step and log buttons need the logbook, which stays on the Android phone.
    private var now: some View {
        VStack(alignment: .leading, spacing: 4) {
            Number(g: g, size: numberSize, color: g.stale ? palette.muted : palette.text)
            Text(verbatim: state).font(.system(size: 12, weight: .bold)).foregroundStyle(palette.tone(g.level)).lineLimit(1).minimumScaleFactor(0.7)
            Age(at: g.latest.at, words: words).font(caption()).foregroundStyle(palette.muted)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var change: String? { g.stale ? words.last(g.latest.value) : g.delta.map { String(format: "%+d", locale: Locale(identifier: "en"), $0) } }

    // Number + graph.
    private var card: some View {
        let number = min(max(min(space.height * 0.24, space.width * (small ? 0.34 : 0.3)), 30), 76)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Number(g: g, size: number, color: palette.number(g.level))
                if !small {
                    Spacer()
                    VStack(alignment: .trailing) {
                        Age(at: g.latest.at, words: words).multilineTextAlignment(.trailing)
                        if let change { Text(verbatim: change).environment(\.layoutDirection, g.stale ? (words.ar ? .rightToLeft : .leftToRight) : .leftToRight) }
                    }.font(caption(size == .large ? 15 : 12)).foregroundStyle(palette.muted)
                }
            }
            if small { Age(at: g.latest.at, words: words).font(caption(11)).foregroundStyle(palette.muted) }
            Chart(g: g, line: palette.line)
            if size == .large {
                Text(verbatim: [g.inRangeToday.map(words.today), words.hours].compactMap { $0 }.joined(separator: " · ")).font(caption()).foregroundStyle(palette.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // Graph: the line takes the space.
    private var graph: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Number(g: g, size: 28, color: palette.number(g.level))
                Spacer()
                Age(at: g.latest.at, words: words).font(caption()).foregroundStyle(palette.muted).multilineTextAlignment(.trailing)
            }
            Chart(g: g, line: palette.line)
            Text(verbatim: words.hours).font(caption(11)).foregroundStyle(palette.muted)
        }
    }

    // Ring: today's time in range around the number.
    private var ring: some View {
        Ring(percent: g.inRangeToday, color: g.stale ? palette.muted.opacity(0.5) : palette.line).overlay {
            VStack(spacing: 1) {
                Number(g: g, size: min(space.width, space.height) * 0.26, color: palette.number(g.level))
                Age(at: g.latest.at, words: words).font(caption(10)).foregroundStyle(palette.muted).multilineTextAlignment(.center)
            }.padding(.horizontal, 18)
        }
    }
}

/// The Lock Screen: iOS draws it in one colour, so the words and the time carry it.
struct LockFace: View {
    let size: Size
    let content: Content
    let words: Words

    var body: some View {
        Group {
            switch content {
            case .message(let text):
                if size == .circular { Image(systemName: "drop") } else { Text(verbatim: words[keyPath: text]).font(.system(size: 13)).lineLimit(2) }
            case .glucose(let g):
                face(g).accessibilityElement(children: .ignore).accessibilityLabel(spoken(g, words))
            }
        }
        .speaking(words)
    }

    @ViewBuilder private func face(_ g: Glucose) -> some View {
        switch size {
        case .inline: // one line of plain text, no ticking: the reading's own time says how old it is
            Text(verbatim: "\(g.stale ? words.state(nil) : String(g.latest.value) + arrow(g)) · \(clock(g.latest.at))")
        case .circular:
            VStack(spacing: 0) {
                Text(verbatim: g.stale ? "---" : String(g.latest.value)).font(.system(size: 22, weight: .semibold, design: .serif)).minimumScaleFactor(0.7)
                HStack(spacing: 2) {
                    if !g.stale, let trend = g.latest.trend { Arrow(trend: trend).font(.system(size: 9, weight: .bold)) }
                    Text(verbatim: clock(g.latest.at)).font(.system(size: 11)).monospacedDigit()
                }.environment(\.layoutDirection, .leftToRight)
            }.lineLimit(1)
        default:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Number(g: g, size: 28, color: .primary)
                    Text(verbatim: words.state(g.level)).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Age(at: g.latest.at, words: words).font(.system(size: 11))
                }
                Chart(g: g, line: .primary, plain: true).frame(maxWidth: 70)
            }
        }
    }

    private func arrow(_ g: Glucose) -> String {
        g.latest.trend.map { " " + ["↓", "↘", "→", "↗", "↑"][$0 + 2] + "\u{FE0E}" } ?? ""
    }
}
