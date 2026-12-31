import ContactsUI
import SukoonCore
import SwiftUI
import UIKit

/// Emergency contacts, Sukoon sharing and the people you follow.
struct PeopleView: View {
    @EnvironmentObject private var app: AppModel
    @State private var sheet: Destination?
    @State private var removal: Removal?
    @State private var followers: [Person]?
    @State private var following: [Person]?
    @State private var invites: [Cloud.Invite] = []
    @State private var latest: [UUID: Latest] = [:]
    @State private var sharedAlarms: Set<String>?
    @State private var name = ""
    @State private var savedName = ""
    @State private var message: String?
    @State private var readProblem: String?
    @State private var working = false
    @State private var reading = false

    /// The sheets presented from People.
    private enum Destination: Identifiable {
        case signIn, code, contacts, number, invite(String)

        var id: String {
            switch self {
            case .signIn: "signIn"
            case .code: "code"
            case .contacts: "contacts"
            case .number: "number"
            case .invite(let code): code
            }
        }
    }

    /// Changes that need the user's confirmation.
    private enum Removal {
        case contact(Prefs.Contact), follower(Person), following(Person), account

        var title: String {
            switch self {
            case .contact(let contact):
                t("Remove \(contact.name)?", "تشيل \(contact.name)؟", "إزالة \(contact.name)؟")
            case .follower(let person):
                t("Remove \(person.name) from your followers?", "تشيل \(person.name) من اللي بيتابعوك؟", "إزالة \(person.name) من متابعيك؟")
            case .following(let person):
                t("Stop following \(person.name)?", "تبطل تتابع \(person.name)؟", "إيقاف متابعة \(person.name)؟")
            case .account:
                S("account_delete_title")
            }
        }

        var button: String {
            switch self {
            case .account: S("account_delete_go")
            case .following: S("sharing_stop_following")
            default: S("emergency_remove")
            }
        }
    }

    /// The newest reading, or a failed request for it.
    private enum Latest: Sendable {
        case reading(Reading?)
        case failed
    }

    private var busy: Bool { working || reading }
    private var locked: Bool { app.locked }
    private var openInvites: [Cloud.Invite] { invites.filter { $0.expiresAt > app.now } }

    var body: some View {
        Page(title: t("People", "الناس", "الأشخاص"), bar: false) {
            emergency
            Eyebrow(t("Sharing", "المشاركة", "المشاركة"))
            if app.source.isMadeUp {
                Notice(t("Sample readings stay on this iPhone.", "القرايات التجريبية بتفضل على الآيفون ده.", "تبقى القراءات التجريبية على هذا الآيفون."))
            }
            if let message { Notice(message) }
            if let readProblem { Notice(readProblem, fill: Look.notice, ink: Look.noticeInk) }
            if app.signedIn == true { sharing }
            if app.signedIn == false { signedOut }
        }
        .task(id: app.me) {
            if let account = app.me { await refresh(account) }
        }
        .sheet(item: $sheet, content: show)
        .alert(removal?.title ?? "", isPresented: confirmingRemoval, presenting: removal) { item in
            Button(item.button, role: .destructive) { remove(item) }
            Button(S("emergency_cancel"), role: .cancel) {}
        } message: { item in
            if case .account = item { Text(S("account_delete_body")) }
        }
    }

    private var confirmingRemoval: Binding<Bool> {
        Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })
    }

    private var emergency: some View {
        Titled(title: t("Emergency contacts", "أرقام الطوارئ", "جهات اتصال الطوارئ")) {
            SmallNote(S("emergency_body"))
            SmallNote(t(
                "The A23 handles automatic calls and texts. On this iPhone, tap Call or Message yourself.",
                "الـ A23 هو اللي بيتصل ويبعت رسايل تلقائي. على الآيفون ده، دوس اتصال أو رسالة بنفسك.",
                "يتولى الـ A23 المكالمات والرسائل التلقائية. على هذا الآيفون، اضغط بنفسك على اتصال أو رسالة."
            ))
            Rows {
                TextField(S("emergency_your_name"), text: $app.prefs.emergencyName)
                    .textContentType(.name).padding(.horizontal, 16).frame(minHeight: 52)
                ForEach(app.prefs.contacts, content: contactRow)
            }
            Flow {
                pill(S("emergency_add_contact")) { sheet = .contacts }
                pill(S("emergency_add_number")) { sheet = .number }
            }
            if !app.prefs.contacts.isEmpty { emergencyDelay }
        }
    }

    private var emergencyDelay: some View {
        Rows {
            Stepped(
                title: S("emergency_after"),
                sub: t("Saved on this iPhone. Set the automatic alert delay on the A23.", "الإعداد بيتحفظ على الآيفون ده. ظبّط تأخير التنبيه التلقائي على الـ A23.", "يحفظ الإعداد على هذا الآيفون. اضبط مهلة التنبيه التلقائي على الـ A23."),
                value: SP("alarms_minutes", app.prefs.emergencyAfter, app.prefs.emergencyAfter),
                less: { if app.prefs.emergencyAfter > 1 { app.prefs.emergencyAfter -= 1 } },
                more: { if app.prefs.emergencyAfter < 60 { app.prefs.emergencyAfter += 1 } }
            )
        }
    }

    private func contactRow(_ contact: Prefs.Contact) -> some View {
        let first = app.prefs.contacts.first?.id == contact.id
        return IconRow(icon: "ic_phone", title: contact.name, sub: first ? S("emergency_first_called") : nil) {
            PhoneLinks(name: contact.name, number: contact.phone)
        }
        .contextMenu {
            if !first {
                Button(S("emergency_make_first")) {
                    app.prefs.contacts.removeAll { $0.id == contact.id }
                    app.prefs.contacts.insert(contact, at: 0)
                }
            }
            Button(S("emergency_remove"), role: .destructive) { removal = .contact(contact) }
        }
        .accessibilityAction(named: Text(S("emergency_remove"))) { removal = .contact(contact) }
    }

    private var signedOut: some View {
        Card {
            SmallNote(S("sharing_body"))
            Button(S("sharing_sign_in")) { sheet = .signIn }
                .buttonStyle(BigButton()).padding(.top, 8)
        }
    }

    private var sharing: some View {
        Group {
            accountRows
            SmallNote(t("Manage reading uploads on the A23.", "ظبّط رفع القرايات من الـ A23.", "أدر رفع القراءات من الـ A23."))
            alarmRows
            SmallNote(t("Manage which activities you share on the A23.", "اختار الأنشطة اللي بتشاركها من الـ A23.", "اختر الأنشطة التي تشاركها من الـ A23."))
            followerRows
            Button(S("sharing_invite")) { makeInvite() }.buttonStyle(BigButton()).disabled(busy)
            if !openInvites.isEmpty { inviteRows }
            followedRows
            Flow {
                pill(S("sharing_enter_code")) { sheet = .code }
                pill(S("sharing_refresh")) {
                    if let account = app.me { Task { await refresh(account) } }
                }
            }
            .disabled(busy)
            if busy { SmallNote(S("sharing_working")) }
        }
    }

    private var accountRows: some View {
        Rows {
            Row(title: savedName.isEmpty ? t("Sukoon account", "حساب سكون", "حساب سكون") : S("sharing_signed_in_as", savedName)) {
                pill(S("sharing_sign_out")) {
                    if !locked { Task { await app.signOut() } }
                }
                .disabled(busy || locked)
            }
            Button { removal = .account } label: {
                Row(title: S("account_delete")) { Icon("ic_minus", 18).foregroundStyle(Look.red) }
            }
            .buttonStyle(.plain).disabled(busy || locked)
            HStack {
                TextField(S("sharing_your_name"), text: $name).textContentType(.name)
                pill(S("settings_save"), action: saveName)
                    .disabled(busy || name == savedName)
            }
            .padding(.horizontal, 16).frame(minHeight: 52)
        }
    }

    private var alarmRows: some View {
        Titled(title: S("sharing_alarms_title")) {
            SmallNote(t("Choose which alarms you share. Urgent low is always included.", "اختار التنبيهات اللي بتشاركها. الهبوط الشديد موجود دايمًا.", "اختر التنبيهات التي تشاركها. الانخفاض الشديد مشمول دائمًا."))
            a23Notice()
            Locked { EmptyView() }
            Rows {
                ForEach(SharedAlarm.allCases) { alarm in
                    Switch(alarm.title, sub: alarm == .urgentLow ? S("sharing_alarm_always") : nil, on: alarmBinding(alarm))
                        .disabled(alarm == .urgentLow || sharedAlarms == nil || busy || locked)
                }
            }
            if sharedAlarms == nil, !reading, readProblem == nil {
                SmallNote(t("Set your shared alarms on the A23 first.", "ظبّط التنبيهات اللي بتشاركها من الـ A23 الأول.", "اضبط التنبيهات التي تشاركها على الـ A23 أولًا."))
            }
        }
    }

    private func alarmBinding(_ alarm: SharedAlarm) -> Binding<Bool> {
        Binding(
            get: { alarm == .urgentLow || sharedAlarms?.contains(alarm.rawValue) != false },
            set: { on in
                guard var next = sharedAlarms, alarm != .urgentLow, !locked else { return }
                if on { next.insert(alarm.rawValue) } else { next.remove(alarm.rawValue) }
                act { _ in
                    try await Cloud.shared.publishSharedAlarms(next)
                    sharedAlarms = next
                    message = t("Shared alarms saved.", "التنبيهات اللي بتشاركها اتحفظت.", "حُفظت التنبيهات التي تشاركها.")
                }
            }
        )
    }

    private var followerRows: some View {
        Titled(title: S("sharing_followers")) {
            if let followers {
                if followers.isEmpty {
                    SmallNote(S("sharing_no_followers"))
                } else {
                    Rows {
                        ForEach(followers) { person in
                            Row(title: person.name) {
                                pill(S("emergency_remove")) { removal = .follower(person) }
                                    .disabled(busy || locked)
                            }
                        }
                    }
                }
            }
        }
    }

    private var inviteRows: some View {
        Rows(title: S("invites_waiting")) {
            ForEach(openInvites) { invite in
                let minutes = Int(invite.expiresAt.timeIntervalSince(app.now) / 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(S("invite_left", InviteCode.format(invite.code), length(minutes)))
                        .font(.subheadline).environment(\.layoutDirection, .leftToRight)
                    Flow {
                        pill(S("invite_show")) { sheet = .invite(invite.code) }
                        pill(S("invite_cancel")) { cancel(invite) }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .disabled(busy)
    }

    private var followedRows: some View {
        Titled(title: S("sharing_following")) {
            if let following {
                if following.isEmpty {
                    SmallNote(S("sharing_not_following"))
                } else {
                    Rows {
                        ForEach(following, content: followedRow)
                    }
                }
            }
        }
    }

    private func followedRow(_ person: Person) -> some View {
        HStack(spacing: 0) {
            NavigationLink {
                FollowedPersonView(person: person)
            } label: {
                IconRow(icon: "ic_people", title: person.name, sub: latestLine(person.id)) {
                    Icon("ic_chevron", 16)
                }
            }
            .buttonStyle(.plain)
            pill(S("sharing_stop_following")) { removal = .following(person) }
                .disabled(busy).padding(.trailing, 8)
        }
    }

    private func latestLine(_ id: UUID) -> String? {
        switch latest[id] {
        case .reading(let reading)?:
            reading.map { "\(readingValue($0)) · \(ago($0.at, app.now))" } ?? S("sharing_no_readings")
        case .failed?, nil:
            nil
        }
    }

    @ViewBuilder private func show(_ destination: Destination) -> some View {
        switch destination {
        case .signIn:
            SignInView(presented: true)
        case .code:
            EnterInviteView { code in
                try await Cloud.shared.redeem(code)
                if let account = app.me {
                    let before = Set(following?.map(\.id) ?? app.people.filter { !$0.own }.map(\.id))
                    await app.reload()
                    await refresh(account)
                    let added = (following ?? []).filter { !before.contains($0.id) }
                    message = added.count == 1 ? S("toast_sharing_now_following", added[0].name) :
                        t("Invite accepted.", "الدعوة اتقبلت.", "قُبلت الدعوة.")
                }
            }
        case .contacts:
            ContactNumberPicker { contact in
                if let contact { add(contact) }
                sheet = nil
            }
        case .number:
            PhoneEditor(title: S("emergency_add_number"), button: S("emergency_add"), needsName: true) { name, phone in
                add(Prefs.Contact(name: name, phone: phone))
            }
        case .invite(let code):
            InviteView(code: code, expiresAt: openInvites.first { $0.code == code }?.expiresAt, from: savedName)
        }
    }

    private func add(_ contact: Prefs.Contact) {
        let phone = phoneNumber(contact.phone)
        guard phone.filter(\.isNumber).count >= 8 else {
            message = S("toast_emergency_no_number")
            return
        }
        guard !app.prefs.contacts.contains(where: { phoneNumber($0.phone) == phone }) else {
            message = t("That number is already saved.", "الرقم ده متسجّل.", "هذا الرقم محفوظ بالفعل.")
            return
        }
        let label = contact.name.isEmpty ? phone : contact.name
        app.prefs.contacts.append(Prefs.Contact(name: label, phone: phone))
        message = S("toast_emergency_added", label)
    }

    private func saveName() {
        let newName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        act { _ in
            try await Cloud.shared.setName(newName)
            savedName = newName
            name = newName
            message = S("toast_sharing_name_saved")
        }
    }

    private func makeInvite() {
        act { account in
            let code = try await Cloud.shared.createInvite()
            do { invites = try await Cloud.shared.openInvites() }
            catch { readProblem = peopleError(error) }
            if account == app.me { sheet = .invite(code) }
        }
    }

    private func cancel(_ invite: Cloud.Invite) {
        act { _ in
            try await Cloud.shared.cancelInvite(code: invite.code)
            invites.removeAll { $0.id == invite.id }
            message = S("toast_invite_cancelled")
        }
    }

    private func remove(_ item: Removal) {
        switch item {
        case .contact(let contact):
            app.prefs.contacts.removeAll { $0.id == contact.id }
        case .follower(let person):
            guard !locked else { return }
            act { account in
                try await Cloud.shared.removeFollower(person.id)
                followers?.removeAll { $0.id == person.id }
                message = S("toast_sharing_follower_removed", person.name)
                await refresh(account)
            }
        case .following(let person):
            act { account in
                try await Cloud.shared.stopFollowing(person.id)
                following?.removeAll { $0.id == person.id }
                latest.removeValue(forKey: person.id)
                message = S("toast_sharing_unfollowed", person.name)
                await app.reload()
                await refresh(account)
            }
        case .account:
            guard !locked else { return }
            act { _ in
                try await Cloud.shared.deleteAccount()
                await app.signOut()
                message = S("account_deleted")
            }
        }
    }

    private func act(_ change: @escaping @MainActor (UUID) async throws -> Void) {
        guard let account = app.me, !busy else { return }
        working = true
        message = nil
        Task {
            defer { working = false }
            do {
                guard await Cloud.shared.user == account else { throw Cloud.Problem.signedOut }
                try await change(account)
            } catch {
                message = peopleError(error)
            }
        }
    }

    private func refresh(_ account: UUID) async {
        guard account == app.me, !reading else { return }
        guard await Cloud.shared.user == account else { return }
        reading = true
        defer { reading = false }
        readProblem = nil

        async let profile = Cloud.shared.myName()
        async let alarms = Cloud.shared.mySharedAlarms()
        async let incoming = Cloud.shared.followers()
        async let outgoing = Cloud.shared.followedPeople()
        async let waiting = Cloud.shared.openInvites()

        do {
            let found = try await profile
            let editInProgress = name != savedName
            if account == app.me {
                savedName = found
                if !editInProgress { name = found }
            }
        } catch { report(error, for: account) }
        do {
            let found = try await alarms
            if account == app.me { sharedAlarms = found }
        } catch { report(error, for: account) }
        do {
            let found = try await incoming
            if account == app.me { followers = found }
        } catch { report(error, for: account) }
        do {
            let found = try await waiting
            if account == app.me { invites = found }
        } catch { report(error, for: account) }
        do {
            let found = try await outgoing
            guard account == app.me, !Task.isCancelled else { return }
            following = found
            latest = await previews(found.map(\.id))
            if latest.values.contains(where: { if case .failed = $0 { return true }; return false }) {
                readProblem = t("Some readings couldn't be loaded.", "في قرايات ماقدرتش أحمّلها.", "تعذّر تحميل بعض القراءات.")
            }
        } catch { report(error, for: account) }
    }

    private func report(_ error: Error, for account: UUID) {
        if account == app.me, !Task.isCancelled { readProblem = peopleError(error) }
    }

    private func previews(_ people: [UUID]) async -> [UUID: Latest] {
        await withTaskGroup(of: (UUID, Latest).self) { group in
            for id in people {
                group.addTask {
                    do { return (id, .reading(try await Cloud.shared.latestSharedReading(id))) }
                    catch { return (id, .failed) }
                }
            }
            var readings: [UUID: Latest] = [:]
            for await (id, result) in group { readings[id] = result }
            return readings
        }
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Pill(title) }.buttonStyle(.plain)
    }
}

/// The alarm identifiers written to the sharing profile.
private enum SharedAlarm: String, CaseIterable, Identifiable {
    case urgentLow = "URGENT_LOW"
    case low = "LOW"
    case goingLow = "GOING_LOW"
    case high = "HIGH"
    case signalLoss = "SIGNAL_LOSS"
    case fastFall = "FALLING_FAST"
    case fastRise = "RISING_FAST"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .urgentLow: t("Urgent low", "هبوط شديد", "انخفاض شديد")
        case .low: t("Low", "هبوط", "انخفاض")
        case .goingLow: t("Going low", "السكر قرب يوطى", "اقتراب الانخفاض")
        case .high: t("High", "ارتفاع", "ارتفاع")
        case .signalLoss: t("No readings", "مفيش قرايات", "لا توجد قراءات")
        case .fastFall: t("Falling fast", "بينزل بسرعة", "ينخفض بسرعة")
        case .fastRise: t("Rising fast", "بيطلع بسرعة", "يرتفع بسرعة")
        }
    }
}

/// The readings and phone actions for the selected person.
private struct FollowedPersonView: View {
    @EnvironmentObject private var app: AppModel
    let person: Person
    @State private var window = 360
    @State private var readings: [Reading]?
    @State private var editingPhone = false
    @State private var readProblem: String?
    @State private var reply: String?
    @State private var replying = false

    private var phone: String {
        app.prefs.followedPhones[person.id.uuidString.lowercased()] ??
            app.prefs.followedPhones[person.id.uuidString] ?? ""
    }

    private var from: Date { app.now.addingTimeInterval(-Double(window) * 60) }
    private var recent: [Reading] { (readings ?? []).filter { $0.at >= from && $0.at <= app.now } }
    private var last: Reading? { recent.last }

    var body: some View {
        Page(title: person.name, bar: false) {
            a23Notice()
            if let readProblem { Notice(readProblem, fill: Look.notice, ink: Look.noticeInk) }
            current
            let ranges = [180, 360, 720, 1440].map { ($0, choiceLength($0)) }
            Chips(options: ranges, chosen: $window)
            if readings != nil { graph }
            phoneRows
            if let last, last.mgDl < 70, app.now.timeIntervalSince(last.at) <= 10 * 60, readProblem == nil {
                Button(t("I'm on it", "أنا هتابع", "سأتولى الأمر")) { answer(last) }
                    .buttonStyle(BigButton()).disabled(replying)
            }
            if let reply { Notice(reply) }
        }
        .sheet(isPresented: $editingPhone) {
            PhoneEditor(title: S("emergency_phone"), button: S("settings_save"), phone: phone) { _, value in
                app.prefs.followedPhones.removeValue(forKey: person.id.uuidString)
                app.prefs.followedPhones[person.id.uuidString.lowercased()] = value.isEmpty ? nil : value
            }
        }
        .task(id: window) { await watch() }
    }

    private var current: some View {
        Card {
            if let last {
                let age = app.now.timeIntervalSince(last.at)
                let level = Level(last.mgDl)
                if age <= 10 * 60 { Text(level.words(nil)).font(.subheadline).foregroundStyle(level.color) }
                Text(readingValue(last)).font(Look.figure(62))
                    .foregroundStyle(age <= 10 * 60 ? level.color : Look.sub)
                    .environment(\.layoutDirection, .leftToRight)
                SmallNote("mg/dL · \(ago(last.at, app.now))")
            } else if readings != nil {
                SmallNote(S("sharing_no_readings"))
            } else if readProblem == nil {
                SmallNote(S("sharing_working"))
            }
        }
    }

    private var graph: some View {
        Card(note: t("The band is the 70–180 target.", "الشريط هو النطاق من 70 لـ 180.", "الشريط هو النطاق المستهدف من 70 إلى 180.")) {
            GlucoseChart(readings: recent, from: from, to: app.now, axes: true)
                .frame(height: 180).environment(\.layoutDirection, .leftToRight)
            if recent.count > 1 {
                let inside = recent.filter { (70...180).contains($0.mgDl) }.count
                let share = Double(inside) / Double(recent.count)
                let percent = share.formatted(.percent.precision(.fractionLength(0)))
                SmallNote(t("\(percent) of readings in range.", "\(percent) من القرايات في المعدل.", "\(percent) من القراءات ضمن النطاق."))
            }
        }
    }

    private var phoneRows: some View {
        Rows {
            if !phone.isEmpty {
                IconRow(icon: "ic_phone", title: person.name, sub: phone) {
                    PhoneLinks(name: person.name, number: phone)
                }
            }
            Button { editingPhone = true } label: {
                IconRow(icon: "ic_keypad", title: S("emergency_phone")) { Icon("ic_chevron", 16) }
            }
            .buttonStyle(.plain)
        }
    }

    private func watch() async {
        let span = window
        let account = app.me
        readings = nil
        readProblem = nil
        while !Task.isCancelled {
            do {
                let start = Date().addingTimeInterval(-Double(span) * 60)
                let found = try await Cloud.shared.readings(person.id, since: start)
                guard !Task.isCancelled, window == span, app.me == account else { return }
                readings = found
                readProblem = nil
            } catch {
                guard !Task.isCancelled, window == span, app.me == account else { return }
                readProblem = peopleError(error)
            }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func answer(_ reading: Reading) {
        replying = true
        Task {
            defer { replying = false }
            do {
                try await Cloud.shared.sayOnIt(person.id, urgent: reading.mgDl < AlarmSettings.urgentLow)
                reply = t("Sent.", "اتبعت.", "تم الإرسال.")
            } catch { reply = peopleError(error) }
        }
    }
}

/// Native call and message links for one number.
private struct PhoneLinks: View {
    let name: String
    let number: String

    var body: some View {
        HStack(spacing: 0) {
            link("tel", icon: "ic_phone", title: S("emergency_dialog_call", name))
            link("sms", icon: "ic_message", title: t("Message \(name)", "ابعت رسالة لـ \(name)", "إرسال رسالة إلى \(name)"))
        }
    }

    @ViewBuilder private func link(_ scheme: String, icon: String, title: String) -> some View {
        let phone = phoneNumber(number)
        if !phone.isEmpty, let url = URL(string: "\(scheme):\(phone)") {
            Link(destination: url) {
                Icon(icon, 20).foregroundStyle(Look.green).frame(width: 44, height: 44)
            }
            .accessibilityLabel(title)
        }
    }
}

/// A sheet to save an emergency or followed person's number.
private struct PhoneEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let button: String
    var needsName = false
    @State private var name = ""
    @State private var number: String
    let save: (String, String) -> Void

    init(title: String, button: String, needsName: Bool = false, phone: String = "", save: @escaping (String, String) -> Void) {
        self.title = title
        self.button = button
        self.needsName = needsName
        _number = State(initialValue: phone)
        self.save = save
    }

    var body: some View {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = phoneNumber(number)
        let valid = phone.filter(\.isNumber).count >= 8
        Sheet(title: title) {
            Rows {
                if needsName {
                    TextField(S("emergency_name"), text: $name).textContentType(.name)
                        .padding(.horizontal, 16).frame(minHeight: 52)
                }
                TextField(S("emergency_phone"), text: $number).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    .environment(\.layoutDirection, .leftToRight).padding(.horizontal, 16).frame(minHeight: 52)
            }
            Button(button) { save(label, phone); dismiss() }
                .buttonStyle(BigButton())
                .disabled(needsName ? label.isEmpty || !valid : !valid && !number.isEmpty)
        }
    }
}

/// Apple's picker for one phone number without full Contacts access.
private struct ContactNumberPicker: UIViewControllerRepresentable {
    let done: (Prefs.Contact?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        picker.predicateForSelectionOfContact = NSPredicate(value: false)
        picker.predicateForSelectionOfProperty = NSPredicate(format: "key == %@", CNContactPhoneNumbersKey)
        return picker
    }

    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    /// Returns the selected property to the contact list.
    final class Coordinator: NSObject, CNContactPickerDelegate {
        let done: (Prefs.Contact?) -> Void

        init(done: @escaping (Prefs.Contact?) -> Void) { self.done = done }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { done(nil) }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
            let phone = (property.value as? CNPhoneNumber)?.stringValue ?? ""
            let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
            let contact = property.contact
            let name = contact.areKeysAvailable(keys) ? CNContactFormatter.string(from: contact, style: .fullName) ?? "" : ""
            done(Prefs.Contact(name: name, phone: phone))
        }
    }
}

private func phoneNumber(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let digits = trimmed.compactMap { $0.wholeNumberValue }.filter { (0...9).contains($0) }
    let number = digits.map { String($0) }.joined()
    guard !number.isEmpty else { return "" }
    return trimmed.hasPrefix("+") ? "+" + number : number
}

private func readingValue(_ reading: Reading) -> String {
    let arrows = [-2: "↓", -1: "↘", 0: "→", 1: "↗", 2: "↑"]
    let value = grouped(Double(reading.mgDl))
    guard let trend = reading.trend, let arrow = arrows[trend] else { return value }
    return "\(value) \(arrow)"
}

private func peopleError(_ error: Error) -> String {
    switch error {
    case Cloud.Problem.signedOut:
        S("sharing_sign_in")
    case Cloud.Problem.refused(let reason) where reason == "404" || reason.localizedCaseInsensitiveContains("does not exist"):
        S("sharing_server_not_ready")
    case Cloud.Problem.offline:
        S("sharing_offline", t("Check your internet connection.", "اتأكد من النت.", "تحقّق من اتصالك بالإنترنت."))
    default:
        t("Couldn't finish. Try again.", "العملية ماكملتش. جرّب تاني.", "تعذّر إتمام العملية. حاول مرة أخرى.")
    }
}
