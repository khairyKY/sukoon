import Security
import SukoonCore
import SwiftUI
import UIKit

/// App connections and data links under You.
@MainActor
struct AppsView: View {
    @ObservedObject private var feeds = Feeds.shared
    @State private var hasGeminiKey = !GeminiKey.value.isEmpty
    @State private var editingGemini = false
    @State private var showingWidgetLink = false

    var body: some View {
        Page(title: t("Apps & data", "الأبلكيشنات والبيانات", "التطبيقات والبيانات"), bar: false) {
            health
            gemini
            FeedAccountCard(service: .libre, feeds: feeds)
            FeedAccountCard(service: .dexcom, feeds: feeds)
            widget
        }
        .sheet(isPresented: $editingGemini) {
            GeminiKeySheet { hasGeminiKey = $0 }
        }
        .sheet(isPresented: $showingWidgetLink) {
            WidgetLinkSheet()
        }
    }

    private var health: some View {
        Rows(note: t("MyFitnessPal meals come through Apple Health.",
                     "وجبات MyFitnessPal بتيجي عن طريق Apple Health.",
                     "تصل وجبات MyFitnessPal عبر Apple Health.")) {
            NavigationLink(value: Place.health) {
                IconRow(icon: "ic_clinic", title: "Apple Health",
                        sub: t("Your iPhone’s shared health store", "بيانات الصحة المشتركة على الآيفون", "مخزن البيانات الصحية المشترك على الآيفون")) {
                    appsChevron
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var gemini: some View {
        Rows(note: t("No key? Photo and Say it stay hidden, and Ask shows how to add one.",
                     "من غير مفتاح، الصورة وقولها مش بيظهروا، واسأل بيقولك تضيفه إزاي.",
                     "من دون مفتاح، يختفي خيارا الصورة وقلها، ويعرض لك اسأل طريقة إضافته.")) {
            Button { editingGemini = true } label: {
                IconRow(icon: "ic_sparkle", title: t("AI assistant", "المساعد الذكي", "المساعد الذكي"),
                        sub: hasGeminiKey
                            ? t("Gemini key saved on this iPhone", "مفتاح Gemini محفوظ على الآيفون ده", "مفتاح Gemini محفوظ على هذا الآيفون")
                            : t("Add a Google AI key", "ضيف مفتاح Google AI", "أضف مفتاح Google AI")) {
                    appsChevron
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var widget: some View {
        Rows {
            Button { showingWidgetLink = true } label: {
                IconRow(icon: "ic_link", title: widgetTitle,
                        sub: t("For a laptop widget or watch face, no VPN",
                               "لويدجت على اللابتوب أو واجهة ساعة، من غير VPN",
                               "لودجت على الحاسوب أو واجهة ساعة، من دون VPN")) {
                    appsChevron
                }
            }
            .buttonStyle(.plain)
        }
    }
}

private var appsChevron: some View {
    Icon("ic_chevron", 16).rotationEffect(.degrees(arabic ? 180 : 0))
}

private var widgetTitle: String {
    t("Widget link (Nightscout)", "لينك الويدجت (Nightscout)", "رابط الويدجت (Nightscout)")
}

/// Edits and checks the key saved on this iPhone.
@MainActor
private struct GeminiKeySheet: View {
    let changed: (Bool) -> Void
    @State private var key = ""
    @State private var checking = false
    @State private var message: String?

    var body: some View {
        Sheet(title: t("Google AI key", "مفتاح Google AI", "مفتاح Google AI")) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    SecureField(t("Google AI key", "مفتاح Google AI", "مفتاح Google AI"), text: savedKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Look.sand, in: .rect(cornerRadius: 12))
                        .disabled(checking)
                    Button(checking ? S("ns_checking") : t("Check", "جرّب المفتاح", "تحقّق")) {
                        checking = true
                        message = nil
                        Task { await check() }
                    }
                    .buttonStyle(BigButton())
                    .disabled(checking || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Link(destination: URL(string: "https://aistudio.google.com/app/apikey")!) {
                        Text(t("Get a free key", "هات مفتاح مجاني", "احصل على مفتاح مجاني"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Look.green)
                            .frame(minHeight: 44)
                    }
                }
            }
            if let message { Notice(message) }
        }
        .onAppear { loadKey() }
    }

    private var savedKey: Binding<String> {
        Binding(get: { key }, set: { value in
            let expected = value.trimmingCharacters(in: .whitespacesAndNewlines)
            GeminiKey.value = value
            do {
                let saved = try readKey()
                key = saved == expected ? value : saved
                changed(!saved.isEmpty)
                message = saved == expected ? nil : saveError
            } catch {
                message = saveError
            }
        })
    }

    private func loadKey() {
        do {
            key = try readKey()
            changed(!key.isEmpty)
        } catch {
            message = t("Couldn't read the key.", "معرفناش نقرا المفتاح.", "تعذّرت قراءة المفتاح.")
        }
    }

    private func readKey() throws -> String {
        let value = GeminiKey.value
        if !value.isEmpty { return value }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.sukoon.app",
            kSecAttrAccount: "gemini",
        ]
        guard SecItemCopyMatching(query as CFDictionary, nil) == errSecItemNotFound else {
            throw Feeds.Problem.storageRead
        }
        return ""
    }

    private var saveError: String {
        t("Couldn't save the key.", "معرفناش نحفظ المفتاح.", "تعذّر حفظ المفتاح.")
    }

    private func check() async {
        defer { checking = false }
        do {
            let turn = ChatTurn(fromUser: true, text: "Reply with OK.")
            _ = try await Gemini.reply(turns: [turn], system: "Reply only with OK.", images: [])
            message = t("Gemini answered.", "Gemini رد.", "استجاب Gemini.")
        } catch {
            message = t("Couldn't check the key. Check your connection and key, then try again.",
                        "معرفناش نجرّب المفتاح. اتأكد من النت والمفتاح وجرّب تاني.",
                        "تعذّر التحقّق من المفتاح. تأكّد من الاتصال والمفتاح ثم أعد المحاولة.")
        }
    }
}

/// A LibreLinkUp or Dexcom sign-in card and the people it can show.
@MainActor
private struct FeedAccountCard: View {
    /// The two services use their own sign-in fields and messages.
    enum Service: Equatable { case libre, dexcom }

    let service: Service
    @ObservedObject var feeds: Feeds
    @State private var username = ""
    @State private var password = ""
    @State private var name = ""
    @State private var region = DexcomShare.Region.outsideUs
    @State private var busy = false
    @State private var message: String?
    @State private var viewing: Feeds.Someone?

    var body: some View {
        Card(title: title) {
            VStack(alignment: .leading, spacing: 10) {
                if let account { signedIn(account) } else { signIn }
                if let message { Notice(message) }
                if let problem { Notice(feedMessage(problem, dexcom: service == .dexcom)) }
            }
        }
        .task {
            if service == .libre { _ = await feeds.people() }
            else { await feeds.refreshDexcomLatest() }
        }
        .sheet(item: $viewing) { person in
            FollowReadingsSheet(person: person, feeds: feeds)
        }
    }

    private var title: String { service == .libre ? "LibreLinkUp" : "Dexcom" }
    private var account: String? {
        service == .libre ? feeds.libreAccount?.email : feeds.dexcomAccount?.username
    }
    private var problem: Error? {
        service == .libre ? feeds.libreProblem : feeds.dexcomProblem
    }
    private var canConnect: Bool {
        !busy && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var signIn: some View {
        Group {
            SmallNote(service == .libre ? S("llu_body") : S("dexcom_body"))
            if service == .dexcom {
                TextField(S("dexcom_name"), text: $name)
                    .textContentType(.name)
                    .modifier(AppsField())
            }
            TextField(service == .libre ? S("sharing_email") : S("dexcom_username"), text: $username)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .modifier(AppsField())
            SecureField(S("llu_password"), text: $password)
                .textContentType(.password)
                .modifier(AppsField())
            if service == .dexcom { regions }
            Button(busy ? S("llu_connecting") : S("llu_connect")) {
                busy = true
                message = nil
                Task { await connect() }
            }
            .buttonStyle(BigButton())
            .disabled(!canConnect)
        }
        .disabled(busy)
    }

    private var regions: some View {
        Pills(options: [
            (DexcomShare.Region.outsideUs, S("dexcom_region_world")),
            (DexcomShare.Region.us, S("dexcom_region_us")),
        ], chosen: $region)
    }

    private func signedIn(_ identity: String) -> some View {
        Group {
            SmallNote(S("sharing_signed_in_as", identity))
            Button {
                message = nil
                if service == .libre { feeds.signOutLibre() }
                else { feeds.signOutDexcom() }
            } label: {
                Pill(S("sharing_sign_out"))
            }
            .buttonStyle(.plain)
            .disabled(busy)

            if service == .libre, let connections = feeds.libreConnections {
                if connections.isEmpty { SmallNote(S("llu_nobody")) }
                else {
                    ForEach(connections, id: \.patientId) { connection in
                        personRow(.init(key: LibreLinkUp.idPrefix + connection.patientId, name: connection.name),
                                  latest: connection.latest)
                    }
                }
            }
            if service == .dexcom, let account = feeds.dexcomAccount {
                personRow(.init(key: DexcomShare.idPrefix + account.accountId, name: account.displayName),
                          latest: feeds.dexcomLatest)
            }
        }
    }

    private func personRow(_ person: Feeds.Someone, latest: Reading?) -> some View {
        Button { viewing = person } label: {
            Row(title: person.name.isEmpty ? title : person.name, sub: latest.map(feedReadingLine)) {
                appsChevron
            }
        }
        .buttonStyle(.plain)
        .background(Look.sand, in: .rect(cornerRadius: 12))
    }

    private func connect() async {
        defer { busy = false }
        do {
            switch service {
            case .libre:
                try await feeds.signInLibre(email: username, password: password)
                message = S("llu_connected", feeds.libreConnections?.count ?? 0)
            case .dexcom:
                try await feeds.signInDexcom(username: username, password: password, region: region, name: name)
                if let latest = feeds.dexcomLatest {
                    message = S("dexcom_connected", latest.mgDl) + " · " + time(latest.at)
                } else {
                    message = S("dexcom_connected_quiet")
                }
            }
            password = ""
        } catch is CancellationError {
            return
        } catch {
            message = feedMessage(error, dexcom: service == .dexcom)
        }
    }
}

/// The appearance shared by the sign-in fields.
private struct AppsField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Look.sand, in: .rect(cornerRadius: 12))
    }
}

/// A person's recent readings from their follow service.
@MainActor
private struct FollowReadingsSheet: View {
    @EnvironmentObject private var app: AppModel
    let person: Feeds.Someone
    @ObservedObject var feeds: Feeds
    @State private var readings: [Reading]?
    @State private var message: String?
    @State private var end = Date()

    private var start: Date { end.addingTimeInterval(-86_400) }
    private var dexcom: Bool { DexcomShare.owns(person.key) }

    var body: some View {
        Sheet(title: person.name.isEmpty ? (dexcom ? "Dexcom" : "LibreLinkUp") : person.name) {
            a23Notice()
            if let message { Notice(message) }
            else if let readings {
                Card {
                    if let latest = readings.last {
                        Text(feedReadingLine(latest))
                            .font(.subheadline)
                            .foregroundStyle(Look.sub)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    GlucoseChart(readings: readings, from: start, to: end, axes: true)
                        .frame(height: 190)
                }
            } else {
                SmallNote(t("Reading…", "بنجِيب القرايات…", "جارٍ جلب القراءات…"))
            }
        }
        .task {
            end = app.now
            do { readings = try await feeds.readings(person.key, since: start) }
            catch is CancellationError { return }
            catch { message = feedMessage(error, dexcom: dexcom) }
        }
    }
}

private func feedReadingLine(_ reading: Reading) -> String {
    "\(reading.mgDl) \(S("home_unit_mgdl")) · \(day(reading.at)) · \(time(reading.at))"
}

private func feedMessage(_ error: Error, dexcom: Bool) -> String {
    if let problem = error as? Feeds.Problem {
        switch problem {
        case .storageRead:
            return t("Couldn't read the saved account.", "معرفناش نقرا الحساب المحفوظ.", "تعذّرت قراءة الحساب المحفوظ.")
        case .storageWrite:
            return t("Couldn't save the account change.", "معرفناش نحفظ التغيير في الحساب.", "تعذّر حفظ التغيير في الحساب.")
        case .signedOut:
            return t("Sign in again to see these readings.", "سجّل دخول تاني عشان تشوف القرايات دي.", "سجّل الدخول مجددًا لعرض هذه القراءات.")
        case .busy:
            return S("llu_connecting")
        }
    }
    if let error = error as? LluException {
        switch error.problem {
        case .wrongLogin: return S("llu_wrong_login")
        case .acceptTerms: return S("llu_accept_terms")
        case .unreachable: return S("llu_unreachable")
        case .other: return S("llu_failed")
        }
    }
    if let error = error as? DexcomException {
        if error.wrongLogin { return S("dexcom_wrong_login") }
        if error.unreachable { return S("dexcom_unreachable") }
    }
    return dexcom ? S("dexcom_failed") : S("llu_failed")
}

/// The private Nightscout-format link for the signed-in Sukoon account.
@MainActor
private struct WidgetLinkSheet: View {
    /// A token belonging to the signed-in account.
    private struct TokenRow: Decodable { let token: String }

    @EnvironmentObject private var app: AppModel
    @State private var owner: UUID?
    @State private var token: String?
    @State private var busy = false
    @State private var message: String?
    private let address = "https://xfanobficweqlhklsllg.supabase.co/functions/v1/nightscout"

    var body: some View {
        Sheet(title: widgetTitle) {
            if let user = app.me {
                SmallNote(S("widget_link_body"))
                if owner == user {
                    if let token { details(token) }
                    Button {
                        busy = true
                        message = nil
                        Task { await make(for: user) }
                    } label: {
                        Text(token == nil ? S("widget_link_make") : S("widget_link_new"))
                    }
                    .buttonStyle(BigButton())
                    .disabled(busy)
                }
                if let message, owner == user { Notice(message) }
            } else {
                SmallNote(S("widget_link_sign_in"))
            }
        }
        .task(id: app.me) { await load(for: app.me) }
    }

    private func details(_ token: String) -> some View {
        let full = address + "/api/v1/entries/sgv.json?count=240&token=" + token
        return Group {
            Rows {
                copyRow(S("widget_link_address"), address)
                copyRow(S("widget_link_token"), token)
                copyRow(S("widget_link_full"), full)
            }
            SmallNote(S("widget_link_private"))
        }
    }

    private func copyRow(_ title: String, _ value: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            message = S("widget_link_copied")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } label: {
            Row(title: title) {
                Text(S("widget_link_copy")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
            }
            .overlay(alignment: .bottomLeading) {
                Text(value)
                    .font(.footnote.monospaced())
                    .foregroundStyle(Look.sub)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .padding(.bottom, 4)
            .frame(minHeight: 60)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func load(for user: UUID?) async {
        owner = nil
        token = nil
        message = nil
        busy = false
        guard let user else { return }
        do {
            guard await Cloud.shared.user == user else { return }
            let rows: [TokenRow] = try await Cloud.shared.get("feed_tokens?select=token")
            guard await stillHere(user) else { return }
            if let row = rows.first {
                guard !row.token.isEmpty else { throw URLError(.cannotParseResponse) }
                token = row.token
            }
            owner = user
        } catch {
            guard await stillHere(user) else { return }
            owner = user
            message = S("widget_link_failed")
        }
    }

    private func make(for user: UUID) async {
        defer { if owner == user { busy = false } }
        do {
            guard await stillHere(user) else { return }
            let data = try await Cloud.shared.rest("rpc/new_feed_token", body: [:])
            let new = try JSONDecoder().decode(String.self, from: data)
            guard !new.isEmpty else { throw URLError(.cannotParseResponse) }
            guard await stillHere(user) else { return }
            token = new
        } catch {
            guard await stillHere(user) else { return }
            message = S("widget_link_failed")
        }
    }

    private func stillHere(_ user: UUID) async -> Bool {
        let current = await Cloud.shared.user
        return current == user && app.me == user && !Task.isCancelled
    }
}
