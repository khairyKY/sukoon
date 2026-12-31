import SukoonCore
import SwiftUI

/// You → Glucose meter.
@MainActor
struct MeterView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var link = MeterLink.shared

    private var state: MeterState { link.state }
    private var searching: Bool { state.phase == .searching }

    var body: some View {
        Page(title: S("meter_title"), bar: false) {
            if app.source.isMadeUp {
                Notice(t("Sample data. Meter sync is off.", "دي بيانات للتجربة. مزامنة الجهاز مقفولة.", "هذه بيانات تجريبية. مزامنة الجهاز متوقفة."))
            } else if app.signedIn != true || app.me == nil {
                Notice(t("Sign in to sync a meter.", "سجّل دخولك عشان تزامن الجهاز.", "سجّل الدخول لمزامنة الجهاز."))
            } else if !app.own {
                Notice(t("Switch to your own readings to sync a meter.", "ارجع لقراياتك عشان تزامن الجهاز.", "انتقل إلى قراءاتك لمزامنة الجهاز."))
            } else {
                meter
            }
        }
        .onAppear { link.start(app) }
    }

    @ViewBuilder private var meter: some View {
        if let address = state.address {
            paired(address)
            found
            if !recent.isEmpty { recentRows(recent) }
        }
        pairing
            .padding(.top, state.address == nil ? 0 : 14)
        if let error = state.error {
            Notice(S(error), fill: Look.notice, ink: Look.noticeInk)
        }
        if app.logbookBroken {
            Notice(t("Couldn't read your logbook.", "سجلّك ما اتقراش.", "تعذّرت قراءة سجلك."), fill: Look.notice, ink: Look.noticeInk)
        } else if link.saveFailed {
            Notice(t("Couldn't save the finger-pricks. Try Sync now.", "القياسات ما اتحفظتش. جرّب تزامن دلوقتي.", "تعذّر حفظ قياسات الوخز. جرّب المزامنة الآن."), fill: Look.notice, ink: Look.noticeInk)
        }
    }

    private func paired(_ address: String) -> some View {
        let name = state.name ?? S("meter_title")
        let suffix = String(address.suffix(5))
        return Card {
            Text("\(name) · \(suffix)").font(.body.weight(.semibold))
            Text(status).font(.subheadline).foregroundStyle(Look.sub).padding(.top, 2)
            Flow {
                Button { link.syncNow() } label: { Pill(S("meter_sync_now"), on: true) }
                Button { link.forget() } label: { Pill(S("meter_forget")) }
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
        }
    }

    private var status: String {
        switch state.phase {
        case .pairing:
            return t("Pairing: type the 6 digits from the meter's screen when the iPhone asks",
                     "جاري الربط. اكتب الـ٦ أرقام اللي على شاشة الجهاز لما الآيفون يطلبها",
                     "جارٍ الاقتران. أدخل الأرقام الستة من شاشة الجهاز عندما يطلبها الآيفون")
        case .syncing:
            return S("meter_syncing")
        default:
            if let at = state.lastSync { return S("meter_synced", time(at), state.imported) }
            return S("meter_waiting")
        }
    }

    private var found: some View {
        Card(title: S("meter_found_title")) {
            finding(S("meter_found_service"), state.hasService, "0x1808")
            let count = state.onMeter.map { grouped(Double($0)) }
            finding(S("meter_found_count"), count.map { _ in true }, count ?? "–")
            Text(S(state.hasService == false ? "meter_no_service_body" : "meter_found_note"))
                .font(.footnote)
                .foregroundStyle(state.hasService == false ? Look.noticeInk : Look.sub)
                .padding(.top, 6)
        }
    }

    private func finding(_ label: String, _ ok: Bool?, _ value: String) -> some View {
        HStack(spacing: 10) {
            Group {
                if let ok {
                    Icon(ok ? "ic_check" : "ic_close", 16)
                        .foregroundStyle(ok ? Look.green : Look.noticeInk)
                } else {
                    Text("·").foregroundStyle(Look.green)
                }
            }
            .frame(width: 20)
            .accessibilityHidden(true)
            Text(label).font(.body)
            Spacer(minLength: 0)
            Text(value).font(.footnote).foregroundStyle(Look.sub)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityValue(findingStatus(ok))
    }

    private func findingStatus(_ ok: Bool?) -> String {
        switch ok {
        case true?: return t("Found", "موجود", "موجود")
        case false?: return t("Unavailable", "مش موجود", "غير متاح")
        case nil: return t("Unknown", "لسه مش معروف", "غير معروف")
        }
    }

    private var recent: [LogEntry] {
        let since = app.now.addingTimeInterval(-2 * 86_400)
        let entries = app.mine.reversed().lazy.filter {
            $0.kind == .fingerstick && $0.value != nil && $0.at >= since
        }
        return Array(entries.prefix(5))
    }

    private func recentRows(_ entries: [LogEntry]) -> some View {
        Rows(title: S("meter_recent")) {
            ForEach(entries) { entry in
                if let value = entry.value {
                    HStack(spacing: 12) {
                        Text(time(entry.at)).font(.subheadline).foregroundStyle(Look.sub)
                        Text(grouped(value.rounded(.toNearestOrEven))).font(Look.figure(22))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var pairing: some View {
        Titled(title: S(state.address == nil ? "meter_pair_title" : "meter_pair_other")) {
            step(1, S("meter_step_1"))
            step(2, t("Tap Find meter, pick it, then type the 6 digits from its screen when the iPhone asks",
                      "دوس على «دوّر على الجهاز»، اختاره، واكتب الـ٦ أرقام اللي على شاشته لما الآيفون يطلبها",
                      "اضغط على «البحث عن جهاز»، واختره، ثم أدخل الأرقام الستة من شاشته عندما يطلبها الآيفون"))
            Button(S(searching ? "meter_searching" : "meter_find")) { link.search() }
                .buttonStyle(BigButton(fill: Look.card, ink: Look.green, height: 50))
                .overlay { Capsule().strokeBorder(Look.green, lineWidth: 1.5).allowsHitTesting(false) }
                .disabled(searching)
                .padding(.top, 5)
            ForEach(state.found, id: \.address) { meter in
                Rows {
                    Button { link.pair(meter) } label: {
                        Row(title: meter.name) {
                            Text(S("meter_pair")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if searching && state.found.isEmpty { SmallNote(S("meter_searching_hint")) }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Tag(grouped(Double(number)))
            Text(text).font(.subheadline).padding(.top, 4)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}
