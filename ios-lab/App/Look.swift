import Charts
import SukoonCore
import SwiftUI
import UIKit

enum Level {
    case veryLow, low, inRange, high
    init(_ mgDl: Int) { self = mgDl < AlarmSettings.urgentLow ? .veryLow : mgDl < 70 ? .low : mgDl > TargetRange.high ? .high : .inRange }
    var isLow: Bool { self == .veryLow || self == .low }
    var color: Color { isLow ? Look.red : self == .high ? Look.amber : Look.range }

    func words(_ trend: Int?) -> String {
        let level = switch self {
        case .veryLow: t("Very low", "السكر واطي جدًا", "منخفض جدًا")
        case .low: t("Low", "السكر واطي", "منخفض")
        case .inRange: t("In range", "السكر في المعدل", "ضمن النطاق")
        case .high: t("High", "السكر عالي", "مرتفع")
        }
        let way: String? = switch trend {
        case -2: t("falling fast", "بينزل بسرعة", "ينخفض بسرعة")
        case -1: t("falling", "بينزل", "ينخفض")
        case 0: t("steady", "ثابت")
        case 1: t("rising", "بيطلع", "يرتفع")
        case 2: t("rising fast", "بيطلع بسرعة", "يرتفع بسرعة")
        default: nil
        }
        guard let way else { return level }
        return self == .inRange || trend != 0 ? t("\(level) and \(way)", "\(level) و\(way)") : level
    }
}

// MARK: colours and type

/// You → Appearance → Colour: Android's six themes. Glucose colours never change with them.
enum Theme: String, CaseIterable, Codable {
    case sage = "SAGE", rose = "ROSE", tide = "TIDE", dusk = "DUSK", lagoon = "LAGOON", slate = "SLATE"
    static var current: Theme { Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .sage }

    /// accent, light, deep, mist, mist at night, paper, paper at night, card at night, sand, sand at night
    var tones: [Int] {
        switch self {
        case .sage: [0x3E7A63, 0x8FD0B2, 0x2E5C4A, 0xDCE8E0, 0x26453A, 0xF4F1EA, 0x16201C, 0x26352F, 0xE7E2D8, 0x33413B]
        case .rose: [0xA44C78, 0xE3A3C4, 0x7C3459, 0xF0D9E7, 0x4A2B3C, 0xF7F0F2, 0x1B1218, 0x2F232A, 0xECE1E5, 0x3A2C33]
        case .tide: [0x3A6E93, 0x8DB9D9, 0x29506E, 0xD3E3EF, 0x243A4D, 0xF1F3F4, 0x111922, 0x212C38, 0xE1E6EA, 0x2A3540]
        case .dusk: [0x675CA6, 0xB0A8E0, 0x4B4285, 0xE0DCF2, 0x332E50, 0xF3F2F6, 0x15141E, 0x262433, 0xE4E2EC, 0x2E2C3C]
        case .lagoon: [0x237A85, 0x7CC3CC, 0x1B5C64, 0xCBE5E8, 0x21434A, 0xF1F4F3, 0x10191C, 0x202E31, 0xE1E8E7, 0x2A3638]
        case .slate: [0x56687A, 0xA7B8C8, 0x3E4D5C, 0xDCE3E9, 0x2F3A44, 0xF2F3F4, 0x14171B, 0x24292F, 0xE3E5E8, 0x2D3238]
        }
    }
    var name: String { S("colour_\(rawValue.lowercased())") }
}

enum Look {
    private static var c: [Int] { Theme.current.tones }
    static let ink = both(0x1E2B26, 0xF0ECE3), sub = both(0x5E6B64, 0xA6B1AA), line = both(0xE4DFD4, 0x3A4842)
    static let red = both(0xA23F35, 0xF0A096), amber = both(0x8A5A1E, 0xE3B478), range = both(0x2E5C4A, 0x8FD0B2)
    static let lowCard = both(0xF6DFDB, 0x4A2723), notice = both(0xF1E2CC, 0x46351D), noticeInk = both(0x6E4615, 0xF1E2CC)
    static let violet = both(0x675CA6, 0xB0A8E0), leaf = both(0x4A7D3A, 0x9CCB8B), berry = both(0xA23F55, 0xF0A0B0)
    static var paper: Color { both(c[5], c[6]) }
    static var card: Color { both(0xFFFFFF, c[7]) }
    static var sand: Color { both(c[8], c[9]) }
    /// The theme's own colour, for text and icons, and its wash behind them.
    static var green: Color { both(c[2], c[1]) }
    static var mist: Color { both(c[3], c[4]) }
    /// Under white text, the same day and night.
    static var greenFill: Color { Color(uiColor: hex(c[2])) }
    static var plusFill: Color { Color(uiColor: hex(c[0])) }
    static let redFill = Color(uiColor: hex(0xA23F35)), sampleFill = Color(uiColor: hex(0x4B4285)), amberFill = Color(uiColor: hex(0xC88A3E)), rangeFill = Color(uiColor: hex(0x3E7A63))

    static func hex(_ v: Int) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    static func both(_ day: Int, _ night: Int) -> Color { Color(uiColor: UIColor { hex($0.userInterfaceStyle == .dark ? night : day) }) }
    /// One fixed colour that lightens at night, for the coloured tiles.
    static func tint(_ v: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let day = hex(v)
            guard traits.userInterfaceStyle == .dark else { return day }
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            day.getRed(&r, green: &g, blue: &b, alpha: nil)
            return UIColor(red: r + (1 - r) * 0.45, green: g + (1 - g) * 0.45, blue: b + (1 - b) * 0.45, alpha: 1)
        })
    }

    /// Newsreader Light, the number's own type.
    static func number(_ size: CGFloat) -> Font {
        let weight = 0x7767_6874, optical = 0x6F70_737A // 'wght', 'opsz'
        let descriptor = UIFontDescriptor(fontAttributes: [.name: "Newsreader16pt-Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [weight: 300, optical: 72]])
        return Font(UIFont(descriptor: descriptor, size: size))
    }
    /// Titles and figures: Android's serif. It has no Arabic letters, so Arabic gets the phone's own, bold.
    static func serif(_ size: CGFloat, _ style: Font.TextStyle = .title2) -> Font {
        arabic ? .system(style, weight: .bold) : .custom("Newsreader16pt-Regular", size: size, relativeTo: style)
    }
    /// Figures keep the serif in every language.
    static func figure(_ size: CGFloat) -> Font { .custom("Newsreader16pt-Regular", size: size, relativeTo: .title2) }
}

// MARK: motion. The list is in the vault: "iPhone app - motion list". A glucose number or a dose never moves.

enum Motion {
    static var reduced: Bool { UIAccessibility.isReduceMotionEnabled }
    /// A choice, a switch, something opening in place.
    static var option: Animation { reduced ? .easeOut(duration: 0.15) : .snappy(duration: 0.28) }
    /// A step to the next page of the same sheet.
    static var step: Animation { reduced ? .easeOut(duration: 0.15) : .smooth(duration: 0.35) }
    static var next: AnyTransition { reduced ? .opacity : .push(from: .trailing) }
}

/// Gives a little under the finger.
struct Pressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.97 : 1).animation(Motion.option, value: configuration.isPressed)
    }
}

extension EnvironmentValues { @Entry var zoom: Namespace.ID? }
/// The card a page grows out of, and the page.
private struct ZoomFrom: ViewModifier {
    @Environment(\.zoom) private var zoom
    let place: Place
    func body(content: Content) -> some View {
        if let zoom { content.matchedTransitionSource(id: place, in: zoom) { $0.clipShape(.rect(cornerRadius: 26)) } } else { content }
    }
}
extension View {
    /// Pages without a bar of their own at the top: what scrolls up goes under paper, never behind the clock.
    func clearClock() -> some View { overlay(alignment: .top) { Color.clear.frame(height: 0).background(Look.paper, ignoresSafeAreaEdges: .top) } }
}
extension View { func zooms(to place: Place) -> some View { modifier(ZoomFrom(place: place)) } }

// MARK: pieces

/// One of Android's line icons.
struct Icon: View {
    let name: String
    var size: CGFloat = 24
    init(_ name: String, _ size: CGFloat = 24) { self.name = name; self.size = size }
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    var body: some View { Image(name).resizable().scaledToFit().frame(width: size * min(scale, 1.5), height: size * min(scale, 1.5)).accessibilityHidden(true) }
}

/// A tab or a pushed screen: Android's serif title on paper, under the iPhone's own back button.
struct Page<Content: View, Trailing: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !title.isEmpty {
                    HStack(alignment: .lastTextBaseline) {
                        Text(title).font(Look.serif(36, .largeTitle)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        trailing
                    }
                    .padding(.horizontal, 4)
                }
                content
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 32)
            .background(alignment: .top) { BarFollows().frame(width: 1, height: 1).accessibilityHidden(true) }
        }
        .background(Look.paper)
        .foregroundStyle(Look.ink)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }
}
/// The glass bar shrinks with the scroll view it knows, and iOS doesn't find ours by itself (a stack with a path, or the strip above Trends). So tell it.
/// ponytail: a swipe back that is let go of leaves the bar following the page under it until the next page; fix if anyone notices.
private struct BarFollows: UIViewRepresentable {
    final class Anchor: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var scroll: UIScrollView?
            var next: UIResponder? = superview
            while let here = next, !(here is UITabBarController) {
                if scroll == nil { scroll = here as? UIScrollView }
                if let scroll, let page = here as? UIViewController { page.setContentScrollView(scroll, for: .bottom) }
                next = here.next
            }
        }
    }
    func makeUIView(context: Context) -> Anchor { let it = Anchor(); it.isUserInteractionEnabled = false; return it }
    func updateUIView(_ view: Anchor, context: Context) {}
}
extension Page where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) { self.init(title: title, content: content, trailing: { EmptyView() }) }
}

/// A sheet: close on one side, the title, and one button on the other.
struct Sheet<Content: View, Trailing: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                RoundButton(icon: "ic_close", label: S("entry_close")) { dismiss() }.frame(minWidth: 88, alignment: .leading)
                Spacer(minLength: 0)
                Text(title).font(Look.serif(26, .title2)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                trailing.frame(minWidth: 88, alignment: .trailing)
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 10)
            ScrollView { VStack(alignment: .leading, spacing: 12) { content }.padding(.horizontal, 16).padding(.bottom, 28) }.scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        }
        .foregroundStyle(Look.ink).background(Look.paper).tint(Look.green).presentationDragIndicator(.visible)
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
    }
}
extension Sheet where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) { self.init(title: title, content: content, trailing: { EmptyView() }) }
}

struct RoundButton: View {
    let icon: String
    let label: String
    var fill = Look.card
    var ink = Look.ink
    var size: CGFloat = 44
    let action: () -> Void
    var body: some View {
        Button(action: action) { Icon(icon, size * 0.48).foregroundStyle(ink).frame(width: size, height: size).background(fill, in: .circle).contentShape(.circle) }
            .buttonStyle(Pressed()).accessibilityLabel(label)
    }
}

/// The small word over a group, as on Android.
struct Eyebrow<Trailing: View>: View {
    @Environment(\.inCard) private var inCard
    let text: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(arabic ? text : text.uppercased()).font(.footnote.weight(.semibold)).kerning(arabic ? 0 : 0.8).foregroundStyle(Look.sub).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing.font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
        }
        .padding(.horizontal, inCard ? 0 : 4).padding(.top, 6)
    }
}
extension Eyebrow where Trailing == EmptyView { init(_ text: String) { self.init(text: text) { EmptyView() } } }

/// A small rounded label: "1.4 u active".
struct Tag: View {
    let text: String
    var icon: String?
    var fill = Look.mist
    var ink = Look.green
    init(_ text: String, icon: String? = nil, fill: Color = Look.mist, ink: Color = Look.green) { self.text = text; self.icon = icon; self.fill = fill; self.ink = ink }
    var body: some View {
        HStack(spacing: 5) { if let icon { Icon(icon, 14) }; Text(text) }
            .font(.footnote.weight(.semibold)).lineLimit(1).foregroundStyle(ink).padding(.horizontal, 12).frame(minHeight: 28).background(fill, in: .capsule)
    }
}

/// Lays its views out like words: as many as fit, then a new line.
struct Flow: Layout {
    var gap: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, in: proposal.width ?? .infinity).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = place(subviews, in: bounds.width + 1) // the same width, rounded, must not wrap differently
        for (view, at) in zip(subviews, laid.at) { view.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), proposal: ProposedViewSize(width: min(view.sizeThatFits(.unspecified).width, bounds.width), height: nil)) }
    }
    private func place(_ views: Subviews, in width: CGFloat) -> (size: CGSize, at: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0, at: [CGPoint] = []
        for view in views {
            let one = view.sizeThatFits(.unspecified)
            if x > 0, x + one.width > width { x = 0; y += row + gap; row = 0 }
            at.append(CGPoint(x: x, y: y))
            x += min(one.width, width) + gap
            widest = max(widest, x - gap)
            row = max(row, one.height)
        }
        return (CGSize(width: widest, height: y + row), at)
    }
}

/// A row that opens something: icon in a wash, words, and a chevron.
struct IconRow<Trailing: View>: View {
    let icon: String
    let title: String
    var sub: String?
    var tint = Look.green
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            Icon(icon, 20).foregroundStyle(tint).frame(width: 36, height: 36).background(tint.opacity(0.13), in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold))
                if let sub, !sub.isEmpty { Text(sub).font(.subheadline).foregroundStyle(Look.sub) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            trailing.foregroundStyle(Look.sub)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 64).contentShape(.rect)
    }
}

/// A switch row, in the theme's colour.
struct Switch: View {
    let title: String
    var sub: String?
    @Binding var on: Bool
    init(_ title: String, sub: String? = nil, on: Binding<Bool>) { self.title = title; self.sub = sub; _on = on }
    var body: some View {
        Toggle(isOn: $on.animation(Motion.option)) { VStack(alignment: .leading, spacing: 2) { Text(title); if let sub { Text(sub).font(.subheadline).foregroundStyle(Look.sub) } } }
            .tint(Look.plusFill).padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: sub == nil ? 52 : 62)
    }
}

/// Minus, a value, plus.
struct Stepped: View {
    let title: String
    var sub: String?
    let value: String
    let less: () -> Void
    let more: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) { Text(title); if let sub { Text(sub).font(.subheadline).foregroundStyle(Look.sub) } }
            Spacer(minLength: 0)
            RoundButton(icon: "ic_minus", label: S("food_less"), fill: Look.mist, ink: Look.green, action: less)
            Text(value).font(.body.weight(.semibold)).monospacedDigit().multilineTextAlignment(.center).frame(minWidth: 58)
            RoundButton(icon: "ic_plus", label: S("food_more"), fill: Look.mist, ink: Look.green, action: more)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 62)
    }
}

/// One of Sukoon's own drawings, on its own cream paper by day and by night.
struct Drawing: View {
    let name: String
    var height: CGFloat = 210
    init(_ name: String, height: CGFloat = 210) { self.name = name; self.height = height }
    var body: some View {
        if let picture = UIImage(named: name + ".jpg") {
            Image(uiImage: picture).resizable().scaledToFit().frame(height: height).frame(maxWidth: .infinity)
                .background(Color(red: 0.965, green: 0.941, blue: 0.91), in: .rect(cornerRadius: 26)).clipShape(.rect(cornerRadius: 26)).accessibilityHidden(true)
        }
    }
}

struct SmallNote: View {
    @Environment(\.inCard) private var inCard
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.footnote).foregroundStyle(Look.sub).padding(.horizontal, inCard ? 0 : 4).frame(maxWidth: .infinity, alignment: .leading) }
}
extension EnvironmentValues { @Entry var inCard = false }

struct Titled<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Eyebrow(title) }
            content
            if let note { Text(note).font(.footnote).foregroundStyle(Look.sub).padding(.horizontal, 16) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Card<Content: View>: View {
    var title: String?
    var note: String?
    var fill = Look.card
    @ViewBuilder let content: Content

    var body: some View {
        Titled(title: title, note: note) {
            VStack(alignment: .leading, spacing: 0) { content }.environment(\.inCard, true)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(fill, in: .rect(cornerRadius: 26))
        }
    }
}

/// Rows in one card, with a line between them.
struct Rows<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        Titled(title: title, note: note) {
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        if i > 0 { Rectangle().fill(Look.line).frame(height: 1).padding(.leading, 16) }
                        row
                    }
                }
            }
            .background(Look.card, in: .rect(cornerRadius: 26)).clipShape(.rect(cornerRadius: 26))
        }
    }
}

struct Row<Trailing: View>: View {
    let title: String
    var sub: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                if let sub { Text(sub).font(.subheadline).foregroundStyle(Look.sub) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            trailing.foregroundStyle(Look.sub)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: sub == nil ? 50 : 62).contentShape(.rect)
    }
}
extension Row where Trailing == Text {
    init(_ title: String, _ value: String, sub: String? = nil, color: Color? = nil) {
        self.init(title: title, sub: sub) { Text(value).foregroundStyle(color ?? Look.sub) }
    }
}

struct Chevron: View {
    var value = ""
    var body: some View { HStack(spacing: 6) { Text(value); Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)) } }
}

struct Notice: View {
    let text: String
    var fill = Look.sand
    var ink = Look.ink
    init(_ text: String, fill: Color = Look.sand, ink: Color = Look.ink) { self.text = text; self.fill = fill; self.ink = ink }
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            .padding(.horizontal, 16).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading).background(fill, in: .rect(cornerRadius: 18))
    }
}
/// On every screen that could be mistaken for the real alarm.
func a23Notice() -> Notice { Notice(t("Testing. Your A23 is still the real low alarm.", "ده لسه تجربة. الـ A23 هو اللي بينبّهك بجد لو السكر وطي.", "ما زال هذا تجربة. الـ A23 هو منبّه الهبوط الفعلي.")) }

struct BigButton: ButtonStyle {
    var fill: Color = Look.greenFill
    var ink: Color = .white
    var height: CGFloat = 54
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold)).multilineTextAlignment(.center).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: height).background(fill, in: .capsule).foregroundStyle(ink)
            .opacity(enabled ? configuration.isPressed ? 0.75 : 1 : 0.4)
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.97 : 1).animation(Motion.option, value: configuration.isPressed)
    }
}

struct Chips<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var chosen: Value
    var body: some View {
        ViewThatFits(in: .horizontal) { row; ScrollView(.horizontal) { row }.scrollIndicators(.hidden) }
    }
    private var row: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.0) { value, label in
                Button { withAnimation(Motion.option) { chosen = value } } label: {
                    Text(label).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
                        .background(value == chosen ? Look.greenFill : Look.card, in: .capsule).foregroundStyle(value == chosen ? .white : Look.ink)
                }
                .accessibilityAddTraits(value == chosen ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
    }
}

struct TrendArrow: View {
    let trend: Int?
    let size: CGFloat
    var body: some View {
        if let trend {
            Image(systemName: "arrow.right").font(.system(size: size, weight: .light)).rotationEffect(.degrees(Double(-45 * trend))).accessibilityHidden(true)
        }
    }
}

struct GlucoseChart: View {
    let readings: [Reading]
    let from: Date
    let to: Date
    var pricks: [LogEntry] = []
    var axes = false
    @State private var touched: Date?

    var body: some View {
        let points = History.thinned(readings.filter { $0.at >= from && $0.at <= to }, to: 300)
        let top = max(220, (points.map(\.mgDl).max() ?? 0) + 20)
        let lines = History.stretches(points, gap: max(20 * 60, to.timeIntervalSince(from) / 300 * 3))
        Chart {
            RectangleMark(xStart: .value("", from), xEnd: .value("", to), yStart: .value("", 70), yEnd: .value("", 180)).foregroundStyle(Look.range.opacity(0.13))
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                ForEach(line, id: \.at) { LineMark(x: .value("Time", $0.at), y: .value("mg/dL", $0.mgDl), series: .value("", i)) }
                    .foregroundStyle(Look.range).lineStyle(StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
            }
            ForEach(points.filter { Level($0.mgDl) != .inRange }, id: \.at) {
                PointMark(x: .value("Time", $0.at), y: .value("mg/dL", $0.mgDl)).symbolSize(12).foregroundStyle(Level($0.mgDl).color)
            }
            // Finger-pricks as rings beside the line.
            ForEach(pricks.filter { $0.at >= from && $0.at <= to }) {
                PointMark(x: .value("Time", $0.at), y: .value("mg/dL", min($0.value ?? 0, Double(top)))).symbol(.circle.strokeBorder(lineWidth: 2)).symbolSize(70).foregroundStyle(Look.ink)
            }
            if let last = points.last {
                PointMark(x: .value("Time", last.at), y: .value("mg/dL", last.mgDl)).symbolSize(70).foregroundStyle(Level(last.mgDl).color)
            }
            if let touched, let at = History.nearest(points, to: touched, within: to.timeIntervalSince(from) / 40) {
                RuleMark(x: .value("Time", at.at)).foregroundStyle(Look.sub).annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                    Text("\(at.mgDl) · \(to.timeIntervalSince(from) > 90_000 ? at.at.formatted(.dateTime.day().month().hour().minute()) : time(at.at))")
                        .font(.subheadline.weight(.semibold)).padding(8).background(Look.sand, in: .rect(cornerRadius: 10))
                }
            }
        }
        .chartXScale(domain: from...to).chartYScale(domain: 40...top)
        .chartXAxis {
            if axes {
                AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                    AxisValueLabel(collisionResolution: .greedy) { if let d = mark.as(Date.self), (0.04...0.93).contains(d.timeIntervalSince(from) / to.timeIntervalSince(from)) { Text(to.timeIntervalSince(from) > 90_000 ? d.formatted(.dateTime.day().month(.abbreviated)) : time(d)) } }
                }
            }
        }
        .chartYAxis { if axes { AxisMarks(values: [70, 180]) { mark in AxisValueLabel { Text(verbatim: "\(mark.as(Int.self) ?? 0)") } } } }
        .chartXSelection(value: axes ? $touched : .constant(nil))
        .transaction { $0.animation = nil } // a line on its way to another would show glucose that never was
        .environment(\.layoutDirection, .leftToRight)
        .overlay { if points.isEmpty { Text(t("No readings here", "مفيش قرايات هنا", "لا توجد قراءات هنا")).font(.subheadline).foregroundStyle(Look.sub) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Glucose graph", "رسم السكر", "رسم الغلوكوز"))
        .accessibilityValue(Summary(points).map { _ in "\(points.map(\.mgDl).min()!) – \(points.map(\.mgDl).max()!) mg/dL" } ?? "")
    }
}
