import SukoonCore
import SwiftUI

/// The name of an injection site or fingertip stored in the logbook.
func siteName(_ raw: String) -> String {
    switch raw {
    case "ABDOMEN_LEFT": S("site_abdomen_left")
    case "ABDOMEN_RIGHT": S("site_abdomen_right")
    case "THIGH_LEFT": S("site_thigh_left")
    case "THIGH_RIGHT": S("site_thigh_right")
    case "ARM_LEFT": S("site_arm_left")
    case "ARM_RIGHT": S("site_arm_right")
    case "BUTTOCK_LEFT": S("site_buttock_left")
    case "BUTTOCK_RIGHT": S("site_buttock_right")
    case "LEFT_INDEX": S("finger_left_index")
    case "LEFT_MIDDLE": S("finger_left_middle")
    case "LEFT_RING": S("finger_left_ring")
    case "LEFT_PINKY": S("finger_left_pinky")
    case "LEFT_THUMB": S("finger_left_thumb")
    case "RIGHT_INDEX": S("finger_right_index")
    case "RIGHT_MIDDLE": S("finger_right_middle")
    case "RIGHT_RING": S("finger_right_ring")
    case "RIGHT_PINKY": S("finger_right_pinky")
    case "RIGHT_THUMB": S("finger_right_thumb")
    default: t("Unknown spot", "مكان مش معروف", "موضع غير معروف")
    }
}

func siteName(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let name: String = siteName(raw)
    return name
}

/// The app an imported entry came from.
func sourceName(_ source: String) -> String {
    switch source {
    case _ where source.hasPrefix("com.myfitnesspal"): "MyFitnessPal"
    case "com.samsung.android.app.health": "Samsung Health"
    case "com.google.android.apps.fitness": "Google Fit"
    case _ where source.hasPrefix("com.apple.health"): "Apple Health"
    default: source
    }
}

/// The front and back injection sites, with optional counts for each spot.
struct BodyMap: View {
    let selected: String?
    let suggested: String?
    var heat: [String: Int] = [:]
    let pick: ((String) -> Void)?

    private static let frontZones = [
        MapZone("ABDOMEN_LEFT", 37, 74, 21, 30), MapZone("ABDOMEN_RIGHT", 62, 74, 21, 30),
        MapZone("THIGH_LEFT", 38, 120, 19, 40), MapZone("THIGH_RIGHT", 63, 120, 19, 40),
    ]
    private static let backZones = [
        MapZone("ARM_LEFT", 18, 46, 13, 32), MapZone("ARM_RIGHT", 89, 46, 13, 32),
        MapZone("BUTTOCK_LEFT", 37, 98, 21, 22), MapZone("BUTTOCK_RIGHT", 62, 98, 21, 22),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            figure(front: true)
            figure(front: false)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func figure(front: Bool) -> some View {
        VStack(spacing: 2) {
            SiteDiagram(
                size: CGSize(width: 120, height: 220), idealWidth: 120 * 210.0 / 220,
                zones: front ? Self.frontZones : Self.backZones,
                selected: selected, suggested: suggested, heat: heat, pick: pick
            ) { scale in
                silhouette(front: front, scale: scale)
                    .overlay(alignment: .top) { mapSides() }
            }
            Text(front ? S("site_front") : S("site_back"))
                .font(.footnote.weight(.semibold)).foregroundStyle(Look.sub)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func silhouette(front: Bool, scale: CGFloat) -> some View {
        Canvas { context, _ in
            let wash = Look.ink.opacity(0.10)
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale)
            }
            func part(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) {
                let path = Path(roundedRect: rect(x, y, w, h), cornerRadius: radius * scale)
                context.fill(path, with: .color(wash))
            }
            context.fill(Path(ellipseIn: rect(46, 4, 28, 28)), with: .color(wash))
            part(54, 30, 12, 8, 0)
            part(33, 36, 54, 80, 16)
            part(17, 40, 15, 72, 7.5)
            part(88, 40, 15, 72, 7.5)
            part(36, 108, 23, 104, 11)
            part(61, 108, 23, 104, 11)
            if front {
                let navel = Path(ellipseIn: rect(57.6, 86.6, 4.8, 4.8))
                context.fill(navel, with: .color(Look.ink.opacity(0.22)))
            }
        }
    }
}

/// Two palms with a selectable spot for each fingertip.
struct HandMap: View {
    let selected: String?
    let suggested: String?
    let pick: (String) -> Void

    private static let leftWidth: CGFloat = 199.2
    private static let rightWidth: CGFloat = 217.4
    private static let rightAt = leftWidth + 20
    private static let width = rightAt + rightWidth
    private static let height: CGFloat = 316
    private static let sideInset: CGFloat = 36
    private static let topInset: CGFloat = 36

    private static let zones = [
        tip("LEFT_MIDDLE", 98.2, 11.6), tip("RIGHT_MIDDLE", 101.3, 10, right: true),
        tip("LEFT_RING", 138.1, 38.4), tip("RIGHT_RING", 59.3, 37.1, right: true),
        tip("LEFT_PINKY", 184.6, 94.9), tip("RIGHT_PINKY", 11.6, 89.6, right: true),
        tip("LEFT_INDEX", 66.1, 19.2), tip("RIGHT_INDEX", 141.9, 19.2, right: true),
        tip("LEFT_THUMB", 13.9, 120.2), tip("RIGHT_THUMB", 206.6, 133.5, right: true),
    ]

    private static func tip(_ raw: String, _ x: CGFloat, _ y: CGFloat, right: Bool = false) -> MapZone {
        let origin = sideInset + (right ? rightAt : 0)
        return MapZone(raw, origin + x - 11, topInset + y - 11, 22, 22)
    }

    var body: some View {
        let size = CGSize(width: Self.width + 2 * Self.sideInset, height: Self.height + Self.topInset)
        SiteDiagram(
            size: size, idealWidth: size.width * 170 / Self.height, zones: Self.zones,
            selected: selected, suggested: suggested, fingertips: true, pick: pick
        ) { scale in
            palms(scale)
        }
        .frame(maxWidth: .infinity)
    }

    private func palms(_ scale: CGFloat) -> some View {
        let w = Self.width * scale
        let h = Self.height * scale
        let left = Self.leftWidth * scale
        let right = Self.rightWidth * scale
        return ZStack(alignment: .topLeading) {
            palm("hand_palm_left", width: left, height: h)
                .position(x: left / 2, y: h / 2)
            palm("hand_palm_right", width: right, height: h)
                .position(x: Self.rightAt * scale + right / 2, y: h / 2)
        }
        .frame(width: w, height: h)
        .overlay(alignment: .bottom) { mapSides() }
        .position(x: Self.sideInset * scale + w / 2, y: Self.topInset * scale + h / 2)
    }

    private func palm(_ icon: String, width: CGFloat, height: CGFloat) -> some View {
        Look.ink.opacity(0.9)
            .frame(width: width, height: height)
            .mask { Icon(icon, height).environment(\.dynamicTypeSize, .large) }
    }
}

private func mapSides() -> some View {
    HStack {
        Text(S("site_l"))
        Spacer(minLength: 0)
        Text(S("site_r"))
    }
    .font(.footnote.weight(.bold)).foregroundStyle(Look.sub)
    .padding(.horizontal, 4).accessibilityHidden(true)
}

/// A logbook spot and its bounds in the drawing.
private struct MapZone: Identifiable {
    let id: String
    let rect: CGRect

    init(_ id: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        self.id = id
        rect = CGRect(x: x, y: y, width: w, height: h)
    }

    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    func distance(to point: CGPoint, fromCenter: Bool) -> CGFloat {
        let dx = abs(point.x - rect.midX)
        let dy = abs(point.y - rect.midY)
        let x = fromCenter ? dx : max(0, dx - rect.width / 2)
        let y = fromCenter ? dy : max(0, dy - rect.height / 2)
        return (x * x + y * y).squareRoot()
    }

    func touchArea(scale: CGFloat) -> CGSize {
        CGSize(width: max(44, rect.width * scale), height: max(44, rect.height * scale))
    }
}

/// Draws the spots and resolves taps near their edges to the closest one.
private struct SiteDiagram<Picture: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let size: CGSize
    let idealWidth: CGFloat
    let zones: [MapZone]
    let selected: String?
    let suggested: String?
    var fingertips = false
    var heat: [String: Int] = [:]
    let pick: ((String) -> Void)?
    @ViewBuilder let picture: (CGFloat) -> Picture

    var body: some View {
        GeometryReader { box in
            let scale = box.size.width / size.width
            if let pick {
                drawing(scale)
                    .gesture(SpatialTapGesture().onEnded { tap in
                        if let raw = hit(tap.location, scale: scale) { pick(raw) }
                    })
            } else {
                drawing(scale)
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .frame(maxWidth: idealWidth)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func drawing(_ scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            picture(scale)
            ForEach(zones) { zone in
                marker(zone, scale: scale)
                    .position(x: zone.center.x * scale, y: zone.center.y * scale)
            }
        }
        .frame(width: size.width * scale, height: size.height * scale)
        .contentShape(.rect)
        .accessibilityRepresentation {
            ZStack(alignment: .topLeading) {
                ForEach(zones) { zone in accessibleSpot(zone, scale: scale) }
            }
            .frame(width: size.width * scale, height: size.height * scale)
            .accessibilityElement(children: .contain)
        }
    }

    private func hit(_ location: CGPoint, scale: CGFloat) -> String? {
        guard scale > 0 else { return nil }
        let point = CGPoint(x: location.x / scale, y: location.y / scale)
        let reach: CGFloat = fingertips ? 20 : 10
        var nearest: MapZone?
        var best = CGFloat.infinity
        for zone in zones {
            let distance = zone.distance(to: point, fromCenter: fingertips)
            let target = zone.touchArea(scale: scale)
            let dx = abs(point.x - zone.center.x) * scale
            let dy = abs(point.y - zone.center.y) * scale
            let inside = dx <= target.width / 2 && dy <= target.height / 2
            if distance < best && (inside || distance <= reach) {
                best = distance
                nearest = zone
            }
        }
        return nearest?.id
    }

    private func isNext(_ raw: String) -> Bool { selected == nil && suggested == raw }

    private func marker(_ zone: MapZone, scale: CGFloat) -> some View {
        let on = selected == zone.id
        let next = isNext(zone.id)
        let count = max(0, heat[zone.id] ?? 0)
        let peak = max(1, heat.values.max() ?? 0)
        let share = Double(count) / Double(peak)
        let fill: Color = switch (on, count > 0, next) {
        case (true, _, _): Look.plusFill
        case (_, true, _): Look.plusFill.opacity(0.15 + 0.7 * share)
        case (_, _, true): Look.plusFill.opacity(fingertips ? 0.18 : 0.14)
        default: Look.card.opacity(fingertips ? 0 : 0.6)
        }
        let dashUnit: CGFloat = fingertips ? 1 : scale
        let dash: [CGFloat] = on ? [] : [(next ? 4 : 3) * dashUnit, 3 * dashUnit]
        let stroke = StrokeStyle(lineWidth: on || next ? 2 : 1.2, dash: dash)
        let outline = on || next ? Look.green : Look.ink.opacity(fingertips ? 0.35 : 0.25)
        let radius: CGFloat = fingertips ? 11 : 8
        let shape = RoundedRectangle(cornerRadius: radius * scale, style: .circular)

        return shape.fill(fill)
            .overlay {
                if on || next || count == 0 { shape.stroke(outline, style: stroke) }
            }
            .frame(width: zone.rect.width * scale, height: zone.rect.height * scale)
            .overlay {
                if count > 0 {
                    let ink = colorScheme == .light && (on || share > 0.5) ? Look.card : Look.ink
                    Text(amount(Double(count))).font(.footnote.weight(.semibold))
                        .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
    }

    private func accessibleSpot(_ zone: MapZone, scale: CGFloat) -> some View {
        let target = zone.touchArea(scale: scale)
        let name = Text(siteName(zone.id)).frame(width: target.width, height: target.height)
        let count = heat.isEmpty ? nil : amount(Double(max(0, heat[zone.id] ?? 0)))
        let hint = isNext(zone.id) ? S("site_suggested") : nil
        let value = [count, hint].compactMap { $0 }.joined(separator: " · ")
        return Group {
            if let pick {
                Button { pick(zone.id) } label: { name.contentShape(.rect) }
                    .buttonStyle(.plain)
            } else {
                name
            }
        }
        .accessibilityLabel(siteName(zone.id))
        .accessibilityValue(value)
        .accessibilityAddTraits(selected == zone.id ? .isSelected : [])
        .position(x: zone.center.x * scale, y: zone.center.y * scale)
    }
}

/// An optional spot picker that folds down to one row.
struct WherePanel: View {
    /// The kind of spot the entry can record.
    enum Kind { case injection, finger }

    let kind: Kind
    @Binding var site: String?
    @Binding var open: Bool
    let suggested: String?
    let lastUsed: (String) -> Date?

    @EnvironmentObject private var app: AppModel
    @State private var tapped = false

    var body: some View {
        Group {
            if open { expanded } else { collapsed }
        }
        .sensoryFeedback(.selection, trigger: tapped)
    }

    private var title: String {
        switch kind {
        case .injection: S("site_where")
        case .finger: S("finger_where")
        }
    }

    private var dashedHint: String {
        switch kind {
        case .injection: S("site_dashed")
        case .finger:
            S("finger_dashed")
        }
    }

    private var collapsed: some View {
        let summary = (site ?? suggested).map(spotLabel) ?? S("site_optional")
        return Button { open = true } label: {
            HStack(spacing: 10) {
                Text(arabic ? title : title.uppercased())
                    .font(.footnote.weight(.semibold)).foregroundStyle(Look.sub)
                Text(summary)
                    .font(.subheadline.weight(site == nil ? .regular : .semibold))
                    .foregroundStyle(site == nil ? Look.sub : Look.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                Text(site == nil ? S("site_add") : S("site_change"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
            }
            .lineLimit(1).padding(.horizontal, 16).frame(minHeight: 52)
            .background(Look.card, in: .rect(cornerRadius: 26)).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var expanded: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: title) {
                    Button {
                        site = nil
                        open = false
                    } label: {
                        Text(S("site_skip")).padding(.horizontal, 4)
                            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                map
                if let shown = site ?? suggested { spotRow(shown) }
                if site == nil && suggested != nil { SmallNote(dashedHint) }
            }
        }
    }

    @ViewBuilder private var map: some View {
        switch kind {
        case .injection: BodyMap(selected: site, suggested: suggested, pick: choose)
        case .finger: HandMap(selected: site, suggested: suggested, pick: choose)
        }
    }

    private func choose(_ raw: String) {
        site = raw
        tapped.toggle()
        open = false
    }

    private func spotLabel(_ raw: String) -> String {
        site == nil ? S("site_next", siteName(raw)) : siteName(raw)
    }

    private func spotRow(_ raw: String) -> some View {
        let name = Text(spotLabel(raw)).fontWeight(.semibold)
        let last = Text(lastLabel(lastUsed(raw))).foregroundColor(Look.sub)
        return HStack(spacing: 8) {
            Circle().fill(Look.green.opacity(site == nil ? 0 : 1))
                .overlay { Circle().strokeBorder(Look.green, lineWidth: 1.5) }
                .frame(width: 10, height: 10).accessibilityHidden(true)
            Text("\(name) · \(last)").font(.subheadline).foregroundStyle(Look.ink)
        }
        .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Look.paper, in: .rect(cornerRadius: 12))
    }

    private func lastLabel(_ date: Date?) -> String {
        guard let date else { return S("site_not_lately") }
        let calendar = Calendar.current
        let then = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: app.now)
        guard let days = calendar.dateComponents([.day], from: then, to: today).day else {
            return S("site_not_lately")
        }
        if days <= 0 { return S("site_last_today") }
        if days == 1 { return S("site_last_yesterday") }
        return SP("site_last_days", days, days)
    }
}
