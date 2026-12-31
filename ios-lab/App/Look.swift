import Charts
import SukoonCore
import SwiftUI
import UIKit

// MARK: words

/// "en", "ar" (Egyptian) or "ar-001" (Standard Arabic). Until someone chooses, the phone's own.
var language: String {
    if let chosen = UserDefaults.standard.string(forKey: "lang"), !chosen.isEmpty { return chosen }
    guard Locale.preferredLanguages.first?.hasPrefix("ar") == true else { return "en" }
    return Locale.current.region?.identifier == "EG" ? "ar" : "ar-001"
}
var arabic: Bool { language != "en" }
/// The languages side by side, so none is forgotten. Standard Arabic is left out where it reads the same.
func t(_ english: String, _ egyptian: String, _ standard: String? = nil) -> String {
    switch language {
    case "en": english
    case "ar-001": standard ?? egyptian
    default: egyptian
    }
}
let languages = [("en", "English"), ("ar", "عربي مصري"), ("ar-001", "العربية الفصحى")]

struct LanguageMenu<Label: View>: View {
    @AppStorage("lang") private var lang = ""
    var changed: () -> Void = {}
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            Picker(t("Language", "اللغة"), selection: Binding(get: { language }, set: { lang = $0; changed() })) {
                ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.inline)
        } label: { label }
    }
}

func amount(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) }

private let clock: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm"
    return f
}()
func time(_ date: Date) -> String { clock.string(from: date) }
func ago(_ date: Date, _ now: Date) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    if minutes < 1 { return t("just now", "دلوقتي", "الآن") }
    return minutes < 120 ? t("\(minutes) min ago", "من \(minutes) دقيقة", "منذ \(minutes) دقيقة") : t("\(minutes / 60) h ago", "من \(minutes / 60) ساعة", "منذ \(minutes / 60) ساعة")
}

enum Level {
    case veryLow, low, inRange, high
    init(_ mgDl: Int) { self = mgDl < AlarmSettings.urgentLow ? .veryLow : mgDl < 70 ? .low : mgDl > 180 ? .high : .inRange }
    var isLow: Bool { self == .veryLow || self == .low }
    var color: Color { isLow ? Look.red : self == .high ? Look.amber : Look.green }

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

enum Look {
    static let ink = both(0x1E2B26, 0xF0ECE3), sub = both(0x5E6B64, 0xA6B1AA), line = both(0xE4DFD4, 0x3A4842)
    static let paper = both(0xF4F1EA, 0x16201C), card = both(0xFFFFFF, 0x26352F), sand = both(0xE7E2D8, 0x33413B)
    static let green = both(0x2E5C4A, 0x8FD0B2), red = both(0xA23F35, 0xF0A096), amber = both(0x8A5A1E, 0xE3B478)
    static let lowCard = both(0xF0DAD5, 0x4A2723), notice = both(0xF1E2CC, 0x46351D), noticeInk = both(0x6E4615, 0xF1E2CC)
    /// Under white text, the same day and night.
    static let greenFill = Color(uiColor: hex(0x2E5C4A)), plusFill = Color(uiColor: hex(0x3E7A63)), redFill = Color(uiColor: hex(0xA23F35)), sampleFill = Color(uiColor: hex(0x4B4285))

    private static func hex(_ v: Int) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    private static func both(_ day: Int, _ night: Int) -> Color { Color(uiColor: UIColor { hex($0.userInterfaceStyle == .dark ? night : day) }) }

    /// Newsreader Light, the number's own type.
    static func number(_ size: CGFloat) -> Font {
        let weight = 0x7767_6874, optical = 0x6F70_737A // 'wght', 'opsz'
        let descriptor = UIFontDescriptor(fontAttributes: [.name: "Newsreader16pt-Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [weight: 300, optical: 72]])
        return Font(UIFont(descriptor: descriptor, size: size))
    }
}

// MARK: pieces

/// A tab or a pushed screen: large title, paper background, room for the floating bar.
struct Page<Content: View>: View {
    let title: String
    var bar = true
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 18) { content }.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, bar ? 110 : 32)
        }
        .background(Look.paper)
        .foregroundStyle(Look.ink)
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.large)
    }
}

struct Titled<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Look.sub).padding(.horizontal, 16).accessibilityAddTraits(.isHeader) }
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
            VStack(alignment: .leading, spacing: 0) { content }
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
                Button { chosen = value } label: {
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
            RectangleMark(xStart: .value("", from), xEnd: .value("", to), yStart: .value("", 70), yEnd: .value("", 180)).foregroundStyle(Look.green.opacity(0.13))
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                ForEach(line, id: \.at) { LineMark(x: .value("Time", $0.at), y: .value("mg/dL", $0.mgDl), series: .value("", i)) }
                    .foregroundStyle(Look.green).lineStyle(StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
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
                    AxisValueLabel { if let d = mark.as(Date.self) { Text(to.timeIntervalSince(from) > 90_000 ? d.formatted(.dateTime.day().month(.abbreviated)) : time(d)) } }
                }
            }
        }
        .chartYAxis { if axes { AxisMarks(values: [70, 180]) { mark in AxisValueLabel { Text(verbatim: "\(mark.as(Int.self) ?? 0)") } } } }
        .chartXSelection(value: axes ? $touched : .constant(nil))
        .environment(\.layoutDirection, .leftToRight)
        .overlay { if points.isEmpty { Text(t("No readings here", "مفيش قرايات هنا", "لا توجد قراءات هنا")).font(.subheadline).foregroundStyle(Look.sub) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Glucose graph", "رسم السكر", "رسم الغلوكوز"))
        .accessibilityValue(Summary(points).map { _ in "\(points.map(\.mgDl).min()!) – \(points.map(\.mgDl).max()!) mg/dL" } ?? "")
    }
}
