import SukoonCore
import SwiftUI

/// Sign in, create an account or ask for a password reset.
struct SignInView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    var presented = false
    /// Inside the first start, which has its own language choice.
    var first = false
    @State private var creating = false
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var awaiting: String?
    @State private var message: String?
    @State private var busy = false
    @State private var resetting = false

    private var title: String { t("Sign in to Sukoon", "ادخل على سكون", "تسجيل الدخول إلى سكون") }
    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var displayName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if presented {
                Sheet(title: title) { content }
            } else {
                Page(title: title) { content }
            }
        }
        .tint(Look.green)
        .sheet(isPresented: $resetting) {
            PasswordResetView(email: address) { message = $0 }
        }
    }

    private var content: some View {
        Group {
            SmallNote(t("Use the same account as on the A23.", "ادخل بنفس الحساب اللي على الـ A23.", "استخدم الحساب نفسه الموجود على الـ A23."))
            SmallNote(S("sharing_body"))
            if let awaiting {
                inbox(awaiting)
            } else {
                form
            }
            if let message { Notice(message) }
            if !presented, !first {
                LanguageMenu { Text(verbatim: "English · العربية") }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
        }
    }

    private var form: some View {
        Group {
            Rows {
                if creating {
                    TextField(S("sharing_your_name"), text: $name).textContentType(.name)
                        .padding(.horizontal, 16).frame(minHeight: 52)
                }
                TextField(S("sharing_email"), text: $email).textContentType(.username)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 16).frame(minHeight: 52)
                SecureField(S("sharing_password"), text: $password)
                    .textContentType(creating ? .newPassword : .password)
                    .padding(.horizontal, 16).frame(minHeight: 52)
            }
            .disabled(busy)
            Button(S(busy ? "sharing_working" : creating ? "sharing_create" : "sharing_sign_in")) { go() }
                .buttonStyle(BigButton())
                .disabled(busy || !address.contains("@") || password.count < 6 || (creating && displayName.isEmpty))
            Flow {
                Button(S(creating ? "sharing_have_account" : "sharing_new_account")) {
                    withAnimation(Motion.option) { creating.toggle() }
                    message = nil
                }
                .frame(minHeight: 44)
                if !creating {
                    Button(S("auth_forgot")) { resetting = true }.frame(minHeight: 44)
                }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green).disabled(busy)
        }
    }

    private func inbox(_ address: String) -> some View {
        Card(title: S("auth_inbox_title")) {
            Text(t(
                "Open the confirmation link sent to \(address), then sign in here. Check spam too.",
                "افتح لينك التأكيد اللي اتبعت لـ \(address)، وبعدين ادخل هنا. بص في السبام كمان.",
                "افتح رابط التأكيد المرسل إلى \(address)، ثم سجّل الدخول هنا. تحقّق أيضًا من البريد غير المرغوب فيه."
            ))
            .font(.subheadline).foregroundStyle(Look.sub)
            Flow {
                Button { go(confirmed: true) } label: { Pill(S("auth_confirmed_sign_in"), on: true) }
                Button {
                    awaiting = nil
                    password = ""
                    message = nil
                    creating = true
                } label: { Pill(S("auth_other_email")) }
            }
            .buttonStyle(.plain).disabled(busy).padding(.top, 8)
        }
    }

    private func go(confirmed: Bool = false) {
        guard !busy else { return }
        let address = awaiting ?? self.address
        let register = creating && !confirmed
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                if register {
                    let signedIn = try await Cloud.shared.create(name: displayName, email: address, password: password)
                    if !signedIn { awaiting = address; return }
                } else {
                    try await Cloud.shared.signIn(email: address, password: password)
                }
                password = ""
                awaiting = nil
                await app.signedInNow()
                if presented { dismiss() }
            } catch Cloud.Problem.refused(let reason) {
                if reason.localizedCaseInsensitiveContains("email not confirmed") {
                    awaiting = address
                    message = S("sharing_confirm_first")
                } else if !register, reason.localizedCaseInsensitiveContains("invalid login") {
                    message = S("sharing_wrong_login")
                } else {
                    message = accountError(Cloud.Problem.refused(reason))
                }
            } catch { message = accountError(error) }
        }
    }
}

/// Ask Sukoon to email a password reset link.
private struct PasswordResetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var email: String
    @State private var busy = false
    @State private var problem: String?
    let sent: (String) -> Void

    init(email: String, sent: @escaping (String) -> Void) {
        _email = State(initialValue: email)
        self.sent = sent
    }

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Sheet(title: S("auth_reset_title")) {
            SmallNote(S("auth_reset_body"))
            Card {
                TextField(S("sharing_email"), text: $email).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
                    .frame(minHeight: 44).disabled(busy)
            }
            if let problem { Notice(problem, fill: Look.notice, ink: Look.noticeInk) }
            Button(S(busy ? "sharing_working" : "auth_reset_send"), action: send)
                .buttonStyle(BigButton()).disabled(busy || !address.contains("@"))
        }
        .interactiveDismissDisabled(busy)
    }

    private func send() {
        let email = address
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await Cloud.shared.forgotPassword(email: email)
                sent(S("toast_reset_sent", email))
                dismiss()
            } catch { problem = accountError(error) }
        }
    }
}

private func accountError(_ error: Error) -> String {
    switch error {
    case Cloud.Problem.offline:
        S("sharing_offline", t("Check your internet connection.", "اتأكد من النت.", "تحقّق من اتصالك بالإنترنت."))
    case Cloud.Problem.refused(let reason) where reason == "404" || reason.localizedCaseInsensitiveContains("does not exist"):
        S("sharing_server_not_ready")
    default:
        t("Couldn't finish. Check your details and try again.", "العملية ماكملتش. راجع بياناتك وجرّب تاني.", "تعذّر إتمام العملية. راجع بياناتك وحاول مرة أخرى.")
    }
}
