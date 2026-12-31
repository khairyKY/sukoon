import SukoonCore
import SwiftUI
import UIKit

/// Theme, colour, language, clock, and shortcuts for Now and widgets.
struct AppearanceView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.layoutDirection) private var direction
    @AppStorage("look") private var look = ""
    @AppStorage("theme") private var theme = Theme.sage.rawValue
    @AppStorage("lang") private var lang = ""
    @AppStorage("clock") private var clock = ""

    var body: some View {
        Page(title: t("Appearance", "الشكل", "المظهر"), bar: false) {
            themeChoices
            colours
            languageRows
            clockChoices
            shortcuts
        }
        .tint(Look.green)
        .onAppear { applyLook() }
        .onChange(of: look) { _, _ in applyLook() }
        .onChange(of: theme) { _, _ in app.objectWillChange.send() }
        .onChange(of: clock) { _, _ in app.objectWillChange.send() }
    }

    private var themeChoices: some View {
        let options = [
            ("", t("Like the phone", "زي التليفون", "مثل الهاتف")),
            ("light", t("Light", "فاتح", "فاتح")),
            ("dark", t("Dark", "غامق", "داكن"))
        ]
        return Card(title: t("Theme", "الوضع", "السمة")) {
            Pills(options: options, chosen: $look)
        }
    }

    private var colours: some View {
        let note = t(
            "In range, high and low keep their colours in every theme.",
            "ألوان السكر في المعدل والعالي والواطي بتفضل زي ما هي مع كل لون.",
            "تبقى ألوان الغلوكوز ضمن النطاق والمرتفع والمنخفض كما هي في كل سمة."
        )
        return Card(title: t("Colour", "اللون", "اللون"), note: note) {
            Flow(gap: 6) {
                ForEach(Theme.allCases, id: \.self) { colour in colourChoice(colour) }
            }
        }
    }

    private func colourChoice(_ colour: Theme) -> some View {
        let selected = (Theme(rawValue: theme) ?? .sage) == colour
        return Button {
            theme = colour.rawValue
        } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(Look.both(colour.tones[0], colour.tones[1]))
                    .frame(width: 30, height: 30)
                    .padding(4)
                    .overlay {
                        if selected { Circle().strokeBorder(Look.ink, lineWidth: 2) }
                    }
                Text(colour.name).font(.footnote.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Look.ink : Look.sub)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var languageRows: some View {
        let selected = lang.isEmpty ? language : lang
        return Rows(title: t("Language", "اللغة", "اللغة")) {
            ForEach(languages, id: \.0) { code, name in
                Button {
                    guard code != selected else { return }
                    lang = code
                    Task { await app.shareWithWidgets() }
                } label: {
                    Row(title: name) {
                        if selected == code { Icon("ic_check", 18).foregroundStyle(Look.green) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == code ? .isSelected : [])
            }
        }
    }

    private var clockChoices: some View {
        let options = [
            ("", t("Follows your phone", "زي التليفون", "مثل الهاتف")),
            ("24", t("24-hour", "٢٤ ساعة", "٢٤ ساعة")),
            ("12", t("12-hour", "١٢ ساعة", "١٢ ساعة"))
        ]
        return Card(title: t("Clock", "الساعة", "الوقت")) {
            Pills(options: options, chosen: $clock)
        }
    }

    private var shortcuts: some View {
        Rows {
            NavigationLink(value: Place.widgets) {
                IconRow(
                    icon: "ic_box",
                    title: t("Home Screen widgets", "ويدجت الشاشة الرئيسية", "أدوات الشاشة الرئيسية"),
                    sub: t("Make a widget", "اعمل ويدجت", "أضف أداة")
                ) { chevron }
            }
            Button { app.sheet = .arrange } label: {
                IconRow(
                    icon: "ic_modes",
                    title: t("Arrange Now", "رتّب دلوقتي", "رتّب شاشة الآن"),
                    sub: t("What shows, and in what order", "إيه اللي يظهر وبأي ترتيب", "ما يظهر وبأي ترتيب")
                ) { chevron }
            }
        }
        .buttonStyle(.plain)
    }

    private var chevron: some View {
        Icon("ic_chevron", 14).scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
    }

    private func applyLook() {
        let style: UIUserInterfaceStyle = switch look {
        case "light": .light
        case "dark": .dark
        default: .unspecified
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }
}
