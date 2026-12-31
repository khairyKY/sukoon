import SukoonCore
import SwiftUI

/// Your account name, profile, range and role.
struct ProfileView: View {
    @EnvironmentObject private var app: AppModel
    @State private var name = ""
    @State private var draft = ""
    @State private var nameEditor = false
    @State private var confirmingDelete = false
    @State private var saving = false
    @State private var nameProblem: String?
    @State private var accountProblem: String?

    private var deleteLabel: String { t("Delete account", "امسح الحساب", "حذف الحساب") }
    private var signOutLabel: String { t("Sign out", "سجّل خروج", "تسجيل الخروج") }

    var body: some View {
        Page(title: S("you_profile"), bar: false) {
            accountName
            Locked { ProfileDetails() }
            parentLock
            if app.signedIn == true, !app.locked { accountActions }
            if let accountProblem { Notice(accountProblem, fill: Look.notice, ink: Look.noticeInk) }
        }
        .task(id: app.me) { await loadName() }
        .sheet(isPresented: $nameEditor) { editName }
        .alert(deleteLabel, isPresented: $confirmingDelete) {
            Button(S("sensor_cancel"), role: .cancel) {}
            Button(deleteLabel, role: .destructive) {
                Task {
                    do { try await Cloud.shared.deleteAccount(); await app.signOut() } catch { accountProblem = t("It wasn't deleted. Check the internet.", "متمسحش. اتأكد من النت.", "لم يُحذف. تحقّق من الإنترنت.") }
                }
            }
        } message: {
            Text(S("account_delete_body"))
        }
    }

    private var accountName: some View {
        Rows {
            Button {
                draft = name
                accountProblem = nil
                nameEditor = true
            } label: {
                IconRow(icon: "ic_people", title: S("emergency_your_name"), sub: name) {
                    if app.signedIn == true { ProfileArrow() }
                }
            }
            .buttonStyle(.plain).disabled(app.signedIn != true)
        }
    }

    private var parentLock: some View {
        let key = app.prefs.parentPin == nil ? "lock_off_body" : "lock_on_body"
        return Rows(title: S("lock_title")) {
            NavigationLink(value: Place.lock) {
                IconRow(icon: "ic_lock", title: S("lock_title"), sub: S(key)) { ProfileArrow() }
            }
            .buttonStyle(.plain)
        }
    }

    private var accountActions: some View {
        Rows {
            Button { Task { await app.signOut() } } label: {
                Row(title: signOutLabel) { ProfileArrow() }
            }
            Button(role: .destructive) { confirmingDelete = true } label: {
                Row(title: deleteLabel) { ProfileArrow() }.foregroundStyle(Look.red)
            }
        }
        .buttonStyle(.plain)
    }

    private var editName: some View {
        Sheet(title: S("emergency_your_name")) {
            Card {
                TextField(S("emergency_your_name"), text: $draft)
                    .textContentType(.name).textInputAutocapitalization(.words)
                    .frame(minHeight: 44).disabled(saving)
            }
            if let nameProblem { Notice(nameProblem, fill: Look.notice, ink: Look.noticeInk) }
            Button(S("settings_save"), action: saveName)
                .buttonStyle(BigButton())
                .disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(saving)
    }

    private func loadName() async {
        name = app.people.first(where: \.own)?.name ?? ""
        accountProblem = nil
        guard app.signedIn == true, let user = app.me else { return }
        #if DEBUG
        if Demo.on { return }
        #endif
        do {
            let loaded = try await Cloud.shared.myName()
            guard !Task.isCancelled, app.me == user else { return }
            name = loaded
        } catch {
            guard !Task.isCancelled, app.me == user else { return }
            accountProblem = t("Couldn't load your name.", "معرفناش نجيب اسمك.", "تعذّر تحميل اسمك.")
        }
    }

    private func saveName() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let user = app.me, !value.isEmpty, !saving else { return }
        saving = true
        nameProblem = nil
        Task {
            defer { saving = false }
            do {
                _ = try await Cloud.shared.setName(value)
                let saved = try await Cloud.shared.myName()
                guard app.me == user else { return }
                if saved == value {
                    name = value
                    accountProblem = nil
                    nameEditor = false
                } else {
                    showNameSaveFailure()
                }
            } catch {
                if app.me == user { showNameSaveFailure() }
            }
        }
    }

    private func showNameSaveFailure() {
        nameProblem = t("Couldn't save your name.", "معرفناش نحفظ اسمك.", "تعذّر حفظ اسمك.")
    }
}

/// The profile rows and choices protected by the parent PIN.
private struct ProfileDetails: View {
    @EnvironmentObject private var app: AppModel
    @State private var editing: Field?
    @State private var draft = ""
    @State private var problem: String?

    /// A profile value that can be edited or cleared.
    private enum Field: String, Identifiable {
        case weight, height, age, sex

        var id: Self { self }
        var title: String {
            switch self {
            case .weight: t("Weight", "الوزن", "الوزن")
            case .height: t("Height", "الطول", "الطول")
            case .age: t("Age", "السن", "العمر")
            case .sex: t("Sex", "النوع", "الجنس")
            }
        }
        var unit: String {
            switch self {
            case .weight: t("kg", "كجم", "كغ")
            case .height: t("cm", "سم", "سم")
            case .age: t("years", "سنة", "سنة")
            case .sex: ""
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            about
            RangeCard()
            role
        }
        .sheet(item: $editing) { field in editor(field) }
    }

    private var about: some View {
        Rows(title: S("profile_title")) {
            fieldRow(.weight)
            fieldRow(.height)
            fieldRow(.age)
            fieldRow(.sex)
        }
    }

    private var role: some View {
        let choices: [(Prefs.Role, String)] = [
            (.wearer, S("you_wears")),
            (.follower, t("Follows someone", "بتابع حد", "أتابع شخصًا")),
            (.both, t("Both", "الاتنين", "كلاهما")),
        ]
        return Card(title: t("Role", "بتستخدم سكون إزاي", "الدور")) {
            Pills(options: choices, chosen: $app.prefs.role)
        }
    }

    private func fieldRow(_ field: Field) -> some View {
        Button {
            draft = number(for: field)
            problem = nil
            editing = field
        } label: {
            Row(title: field.title) {
                HStack(spacing: 8) {
                    Text(value(for: field))
                    ProfileArrow()
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func number(for field: Field) -> String {
        let p = app.prefs.profile
        switch field {
        case .weight: return p.weightKg.map(amount) ?? ""
        case .height: return p.heightCm.map { String($0) } ?? ""
        case .age: return p.ageYears.map { String($0) } ?? ""
        case .sex: return ""
        }
    }

    private func value(for field: Field) -> String {
        let add = t("Add", "ضيف", "أضف")
        if field == .sex { return app.prefs.profile.sex.map(sexName) ?? add }
        let number = number(for: field)
        return number.isEmpty ? add : "\(number) \(field.unit)"
    }

    private func sexName(_ sex: Sex) -> String {
        switch sex {
        case .female: t("Female", "أنثى", "أنثى")
        case .male: t("Male", "ذكر", "ذكر")
        }
    }

    private func editor(_ field: Field) -> some View {
        Sheet(title: field.title) {
            Locked {
                if field == .sex {
                    Card {
                        let options = Sex.allCases.map { (Optional($0), sexName($0)) }
                        Pills(options: options, chosen: $app.prefs.profile.sex)
                    }
                } else {
                    Card {
                        HStack {
                            TextField(field.title, text: $draft)
                                .keyboardType(field == .weight ? .decimalPad : .numberPad)
                                .frame(minHeight: 44)
                            Text(field.unit).font(.subheadline).foregroundStyle(Look.sub)
                        }
                    }
                    if let problem { Notice(problem, fill: Look.notice, ink: Look.noticeInk) }
                    Button(S("settings_save")) { save(field) }.buttonStyle(BigButton())
                }
                Button(t("Clear", "امسح القيمة", "مسح القيمة")) {
                    clear(field)
                    editing = nil
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).frame(minHeight: 44)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ field: Field) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.map { character -> String in
            if let digit = character.wholeNumberValue, (0...9).contains(digit) { return String(digit) }
            if character == "٫" || character == "," { return "." }
            return String(character)
        }.joined()

        switch field {
        case .weight:
            guard let value = Double(digits), (1...400).contains(value) else { invalid(); return }
            app.prefs.profile.weightKg = value
        case .height:
            guard let value = Int(digits), (1...300).contains(value) else { invalid(); return }
            app.prefs.profile.heightCm = value
        case .age:
            guard let value = Int(digits), (1...130).contains(value) else { invalid(); return }
            app.prefs.profile.ageYears = value
        case .sex:
            return
        }
        editing = nil
    }

    private func invalid() {
        problem = t("Check the number and try again.", "راجع الرقم وجرّب تاني.", "تحقّق من الرقم وحاول مرة أخرى.")
    }

    private func clear(_ field: Field) {
        switch field {
        case .weight: app.prefs.profile.weightKg = nil
        case .height: app.prefs.profile.heightCm = nil
        case .age: app.prefs.profile.ageYears = nil
        case .sex: app.prefs.profile.sex = nil
        }
    }
}

/// The profile's directional row icon.
private struct ProfileArrow: View {
    var body: some View {
        Icon("ic_chevron", 18).foregroundStyle(Look.sub).scaleEffect(x: arabic ? -1 : 1)
    }
}
