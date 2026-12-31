import SwiftUI

/// Signing in, following and leaving: the same fields and words as the page this app replaces.
struct SignInView: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("lang") private var lang = ""
    @State private var creating = false
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(t("Sign in to Sukoon", "ادخل على سكون")).font(.largeTitle.bold()).padding(.top, 60).accessibilityAddTraits(.isHeader)
                Text(t("Use the same account as on the A23.", "ادخل بنفس الحساب اللي على الـ A23.")).foregroundStyle(Look.sub)
                VStack(spacing: 12) {
                    if creating { TextField(t("Your name", "اسمك"), text: $name).textContentType(.name).modifier(Box()) }
                    TextField(t("Email", "الإيميل"), text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().modifier(Box())
                    SecureField(t("Password", "الباسورد"), text: $password).textContentType(creating ? .newPassword : .password).modifier(Box())
                }
                if !message.isEmpty { Text(message).foregroundStyle(Look.red) }
                Button(creating ? t("Create account", "اعمل حساب") : t("Sign in", "ادخل"), action: go).buttonStyle(BigButton()).disabled(busy || !email.contains("@") || password.count < 6)
                HStack {
                    Button(creating ? t("Have an account? Sign in", "عندك حساب؟ ادخل") : t("New here? Create an account", "جديد؟ اعمل حساب")) { creating.toggle(); message = "" }
                    Spacer()
                    Button(t("Forgot password?", "نسيت الباسورد؟"), action: forgot)
                }
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                Button(t("العربية", "English")) { lang = arabic ? "en" : "ar" }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .padding(24)
        }
        .foregroundStyle(Look.ink).tint(Look.green).background(Look.paper).scrollDismissesKeyboard(.interactively)
    }

    private struct Box: ViewModifier {
        func body(content: Content) -> some View { content.padding(.horizontal, 16).frame(minHeight: 54).background(Look.card, in: .rect(cornerRadius: 18)) }
    }
    private var address: String { email.trimmingCharacters(in: .whitespaces) }
    private var noNet: String { t("Can't reach Sukoon. Check the internet.", "مش قادر أوصل لسكون. اتأكد من النت.") }
    private var confirm: String { t("Check your email to confirm the account, then sign in.", "افتح إيميلك وأكّد الحساب، وبعدين ادخل.") }

    private func go() {
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                if creating {
                    guard try await Cloud.shared.create(name: name.trimmingCharacters(in: .whitespaces), email: address, password: password) else { message = confirm; creating = false; return }
                } else { try await Cloud.shared.signIn(email: address, password: password) }
                password = ""
                await app.signedInNow()
            } catch Cloud.Problem.refused(let why) {
                message = why.localizedCaseInsensitiveContains("confirm") ? confirm : creating ? why : t("That email and password don't match.", "الإيميل والباسورد مش متطابقين.")
            } catch { message = noNet }
        }
    }

    private func forgot() {
        guard address.contains("@") else { message = t("Type your email above first.", "اكتب إيميلك فوق الأول."); return }
        Task {
            do {
                try await Cloud.shared.forgotPassword(email: address)
                message = t("If \(address) has a Sukoon account, a link to choose a new password is on its way.", "لو \(address) ليه حساب على سكون، لينك تختار بيه باسورد جديد في الطريق.")
            } catch { message = noNet }
        }
    }
}

struct PeopleView: View {
    @EnvironmentObject private var app: AppModel
    @State private var code = ""
    @State private var message = ""
    @State private var busy = false
    @State private var deleting = false

    var body: some View {
        let others = app.people.filter { !$0.own }
        Page(title: t("People", "الناس"), bar: false) {
            if !others.isEmpty {
                Rows(title: t("You follow", "بتتابع"), note: t("Choose who to see at the top of Now.", "اختار تشوف مين من فوق في «دلوقتي».")) { ForEach(others) { Row($0.name, "") } }
            }
            Card(title: t("Follow someone", "تابع حد"), note: t("In their Sukoon app: You → People → Invite. The code works once, for 24 hours.", "في تطبيق سكون بتاعهم: حسابي ← الناس ← دعوة. الكود بيشتغل مرة واحدة، لمدة ٢٤ ساعة.")) {
                TextField("ABCD-EFGH", text: $code).font(.title2.monospaced()).textInputAutocapitalization(.characters).autocorrectionDisabled().environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel(t("Invite code", "كود الدعوة"))
                    .onChange(of: code) { code = Self.shown(code) }
                if !message.isEmpty { Text(message).font(.subheadline).foregroundStyle(Look.red).padding(.top, 6) }
                Button(t("Follow", "تابع"), action: follow).buttonStyle(BigButton(height: 50)).disabled(busy || code.count != 9).padding(.top, 12)
            }
            Rows(title: t("Your account", "حسابك")) {
                Button { Task { await app.signOut() } } label: { Row(t("Sign out", "اخرج"), "") }.buttonStyle(.plain)
                Button { deleting = true } label: { Row(title: t("Delete my account", "امسح حسابي")) { Image(systemName: "trash").foregroundStyle(Look.red) } }.buttonStyle(.plain)
            }
        }
        .alert(t("Delete your Sukoon account?", "تمسح حسابك في سكون؟"), isPresented: $deleting) {
            Button(t("Delete it", "امسحه"), role: .destructive) {
                Task { do { try await Cloud.shared.deleteAccount(); await app.signOut() } catch { message = t("It wasn't deleted. Check the internet.", "متمسحش. اتأكد من النت.") } }
            }
            Button(t("Keep it", "خلّيه"), role: .cancel) {}
        } message: {
            Text(t("Everyone you follow and everyone following you is removed, with your readings. The A23 loses this account too. This cannot be undone.", "كل اللي بتتابعهم واللي بيتابعوك هيتشالوا، ومعاهم قراياتك. والـ A23 كمان هيخسر الحساب ده. مفيش رجوع."))
        }
    }

    /// Capitals, only the characters a code has, and the dash put in.
    private static func shown(_ text: String) -> String {
        let clean = String(text.uppercased().filter { "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".contains($0) }.prefix(8))
        return clean.count > 4 ? clean.prefix(4) + "-" + clean.dropFirst(4) : clean
    }

    private func follow() {
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                try await Cloud.shared.redeem(code.replacingOccurrences(of: "-", with: ""))
                code = ""
                await app.reload()
            } catch Cloud.Problem.refused { message = t("That code is wrong, used or expired.", "الكود غلط أو اتستخدم أو انتهى.") }
            catch { message = t("Can't reach Sukoon. Check the internet.", "مش قادر أوصل لسكون. اتأكد من النت.") }
        }
    }
}
