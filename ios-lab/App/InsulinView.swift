import SukoonCore
import SwiftUI

/// Sets rapid insulin timing and shows where injections were logged.
struct InsulinView: View {
    @EnvironmentObject private var app: AppModel
    @State private var kind: PenKind = .rapid
    @State private var editing: Timing?
    @State private var customMinutes = 0

    /// The timing value being edited.
    private enum Timing: Hashable, Identifiable {
        case duration, peak

        var id: Self { self }
        var title: String { self == .duration ? S("insulin_duration") : S("insulin_peak") }
    }

    private var action: InsulinAction { app.prefs.insulin.sanitized() }
    private var events: [LogEntry] {
        guard app.own, !app.logbookBroken, !app.source.isMadeUp else { return [] }
        return app.mine.filter { $0.at <= app.now }
    }

    var body: some View {
        Page(title: t("Insulin & doses", "الأنسولين والجرعات", "الأنسولين والجرعات"), bar: false) {
            if app.source.isMadeUp { Notice(t("Sample data", "بيانات للتجربة", "بيانات تجريبية")) }
            timingCard
            Rows {
                NavigationLink(value: Place.dose) {
                    IconRow(icon: "ic_insulin", title: S("dose_switch"), sub: app.prefs.dose.enabled ? S("dose_warning") : t("Off", "مقفول", "متوقف")) {
                        HStack(spacing: 8) { Tag(S("dose_beta")); Icon("ic_chevron", 16).scaleEffect(x: arabic ? -1 : 1) }
                    }
                }
                .buttonStyle(.plain)
            }
            remindersLink
            sitesCard
        }
        .sheet(item: $editing, content: timingSheet)
    }

    private var timingCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SmallNote(S("insulin_body"))
                timingChoices(.duration, presets: [180, 240, 300, 360])
                timingChoices(.peak, presets: [55, 65, 75])
                SmallNote(S("insulin_peak_hint"))
            }
        }
    }

    private func timingChoices(_ timing: Timing, presets: [Int]) -> some View {
        let current = timing == .duration ? action.durationMinutes : action.peakMinutes
        let binding = Binding(get: { current }, set: { set($0, for: timing) })
        let values = presets.contains(current) ? presets : (presets + [current]).sorted()
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Eyebrow(timing.title)
                Button {
                    customMinutes = current
                    editing = timing
                } label: {
                    Icon("ic_clock", 18).foregroundStyle(Look.green).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(timing.title)
            }
            Pills(options: values.map { ($0, choiceLength($0)) }, chosen: binding)
        }
    }

    private func timingSheet(_ timing: Timing) -> some View {
        let limits = timing == .duration ? 180...480 : 35...min(120, action.durationMinutes / 2 - 15)
        let step = timing == .duration ? 60 : 1
        return Sheet(title: timing.title) {
            Rows {
                Stepped(title: timing.title, value: choiceLength(customMinutes),
                        less: { customMinutes = max(limits.lowerBound, customMinutes - step) },
                        more: { customMinutes = min(limits.upperBound, customMinutes + step) })
            }
            Button(S("entry_save")) {
                set(customMinutes, for: timing)
                editing = nil
            }
            .buttonStyle(BigButton())
        }
    }

    private func set(_ minutes: Int, for timing: Timing) {
        var next = action
        switch timing {
        case .duration: next.durationMinutes = minutes
        case .peak: next.peakMinutes = minutes
        }
        app.prefs.insulin = next.sanitized()
    }

    private var remindersLink: some View {
        Rows {
            NavigationLink {
                RemindersView()
            } label: {
                IconRow(icon: "ic_bell", title: S("you_reminders"),
                        sub: S("reminder_basal_setting")) { Icon("ic_chevron", 16) }
            }
            .buttonStyle(.plain)
        }
    }

    private var sitesCard: some View {
        let history = events
        let since = app.now.addingTimeInterval(-30 * 86_400)
        let counts = InjectionSites.counts(history, type: kind.type, since: since)
        let total = counts.values.reduce(0, +)
        return Card(title: t("Injection sites", "أماكن الحقن", "مواضع الحقن")) {
            VStack(alignment: .leading, spacing: 12) {
                Pills(options: [(PenKind.rapid, S("supply_rapid")), (.long, S("supply_long"))], chosen: $kind)
                if app.logbookBroken {
                    Notice(t("Couldn’t read the logbook.", "السجل ما اتقراش.", "تعذّرت قراءة السجل."))
                } else if total == 0 {
                    SmallNote(S("sites_empty"))
                } else {
                    siteHistory(history, counts: counts, total: total)
                }
            }
        }
    }

    private func siteHistory(_ history: [LogEntry], counts: [InjectionSite: Int], total: Int) -> some View {
        let heat = Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) })
        let crowded = InjectionSites.crowded(history.filter { $0.kind == kind.type }, now: app.now)
        return VStack(alignment: .leading, spacing: 8) {
            BodyMap(selected: nil, suggested: nil, heat: heat, pick: nil)
                .frame(maxWidth: .infinity)
            Text(SP("sites_doses", total, total)).font(.subheadline)
            if let next = InjectionSites.next(history, type: kind.type) {
                Text(S("site_next", siteName(next))).font(.subheadline)
            }
            if let crowded {
                Notice(S("sites_crowded", siteName(crowded.site), crowded.count, crowded.total),
                       fill: Look.notice, ink: Look.noticeInk)
            }
            SmallNote(S("sites_speed"))
        }
    }

    private func siteName(_ site: InjectionSite) -> String {
        switch site {
        case .abdomenLeft: t("Left belly", "البطن شمال", "يسار البطن")
        case .abdomenRight: t("Right belly", "البطن يمين", "يمين البطن")
        case .thighLeft: t("Left thigh", "الفخذ الشمال", "الفخذ الأيسر")
        case .thighRight: t("Right thigh", "الفخذ اليمين", "الفخذ الأيمن")
        case .armLeft: t("Left arm", "الدراع الشمال", "الذراع الأيسر")
        case .armRight: t("Right arm", "الدراع اليمين", "الذراع الأيمن")
        case .buttockLeft: t("Left buttock", "الأرداف شمال", "الإلية اليسرى")
        case .buttockRight: t("Right buttock", "الأرداف يمين", "الإلية اليمنى")
        }
    }
}
