import CoreImage
import SukoonCore
import SwiftUI
import UIKit

/// One invitation to scan, read aloud or share.
struct InviteView: View {
    @EnvironmentObject private var app: AppModel
    let code: String
    let expiresAt: Date?
    let from: String
    @State private var copied = 0

    private var expired: Bool { expiresAt.map { $0 <= app.now } ?? false }
    private var link: String { InviteCode.link(code) }

    var body: some View {
        Sheet(title: S("invite_sheet_title")) {
            VStack(spacing: 14) {
                Text(S("invite_sheet_body")).font(.subheadline).foregroundStyle(Look.sub)
                    .multilineTextAlignment(.center)
                if expired {
                    Notice(t("This invite has expired.", "الدعوة دي انتهت.", "انتهت صلاحية هذه الدعوة."))
                } else {
                    InviteQR(link: link)
                }
                Text(InviteCode.format(code)).font(Look.figure(40)).textSelection(.enabled)
                    .environment(\.layoutDirection, .leftToRight)
                if !expired {
                    SmallNote(validity)
                    actions
                }
                if copied > 0, !expired { SmallNote(S("toast_invite_copied")) }
            }
            .frame(maxWidth: .infinity)
        }
        .sensoryFeedback(.success, trigger: copied)
    }

    private var validity: String {
        guard let expiresAt else { return S("invite_works_once") }
        let minutes = Int(expiresAt.timeIntervalSince(app.now) / 60)
        return S("invite_works_once_left", length(minutes))
    }

    private var actions: some View {
        Flow {
            let sender = from.isEmpty ? "Sukoon" : from
            let invitation = S("sharing_invite_message", sender, link, InviteCode.format(code))
            ShareLink(item: invitation) { Pill(S("invite_share"), on: true) }
            Button {
                guard !expired else { return }
                let until = expiresAt ?? Date().addingTimeInterval(24 * 60 * 60)
                UIPasteboard.general.setItems([["public.utf8-plain-text": link]], options: [.localOnly: true, .expirationDate: until])
                copied += 1
            } label: {
                Pill(S("invite_copy"))
            }
        }
        .buttonStyle(.plain)
    }
}

/// A high-contrast QR code with a quiet border for the camera.
private struct InviteQR: View {
    let link: String
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1, orientation: .up)
                    .resizable().interpolation(.none).scaledToFit().frame(maxWidth: 220)
                    .accessibilityLabel(S("invite_qr_description"))
                    .environment(\.layoutDirection, .leftToRight)
            } else if failed {
                SmallNote(t("Couldn't make the QR code. You can still share the link.", "كود الـ QR ماتعملش. تقدر تبعت اللينك.", "تعذّر إنشاء رمز QR. لا يزال بإمكانك مشاركة الرابط."))
            }
        }
        .task(id: link) {
            image = makeImage()
            failed = image == nil
        }
    }

    private func makeImage() -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(link.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let qr = filter.outputImage else { return nil }
        let bounds = qr.extent.insetBy(dx: -4, dy: -4)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: bounds)
        let padded = qr.composited(over: white)
        return CIContext().createCGImage(padded, from: bounds)
    }
}

/// Follow someone with a typed invite code or a pasted link.
struct EnterInviteView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var input = ""
    @State private var problem: String?
    @State private var busy = false
    let redeem: (String) async throws -> Void

    var body: some View {
        Sheet(title: S("sharing_enter_code")) {
            SmallNote(S("sharing_enter_code_body"))
            Card {
                TextField("ABCD-EFGH", text: $input)
                    .font(.body.monospaced()).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight).accessibilityLabel(S("sharing_enter_code"))
                    .focused($focused).frame(minHeight: 44).submitLabel(.go).onSubmit(follow)
                    .onChange(of: input) { problem = nil }
            }
            if InviteCode.find(input) == nil {
                let paste = t("Paste", "الصق", "لصق")
                RoundButton(icon: "ic_paste", label: paste) {
                    guard let text = UIPasteboard.general.string, let code = InviteCode.find(text) else {
                        problem = S("ob_paste_none")
                        return
                    }
                    input = InviteCode.format(code)
                }
                .accessibilityHint(S("sharing_enter_code"))
            }
            if let problem { Notice(problem, fill: Look.notice, ink: Look.noticeInk) }
            Button(S(busy ? "sharing_working" : "sharing_follow"), action: follow)
                .buttonStyle(BigButton()).disabled(busy || InviteCode.find(input) == nil)
        }
        .interactiveDismissDisabled(busy)
        .defaultFocus($focused, true)
    }

    private func follow() {
        guard !busy, let code = InviteCode.find(input) else { return }
        focused = false
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await redeem(code)
                dismiss()
            } catch Cloud.Problem.refused(let reason) where reason == "404" || reason.localizedCaseInsensitiveContains("does not exist") {
                problem = S("sharing_server_not_ready")
            } catch Cloud.Problem.refused {
                problem = t("That code is wrong, used or expired.", "الكود غلط أو اتستخدم أو انتهى.", "الرمز خاطئ أو مستخدم أو منتهي الصلاحية.")
            } catch Cloud.Problem.signedOut {
                problem = S("sharing_sign_in")
            } catch {
                problem = S("sharing_offline", t("Check your internet connection.", "اتأكد من النت.", "تحقّق من اتصالك بالإنترنت."))
            }
        }
    }
}
