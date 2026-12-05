import InItCore
import InItDesignSystem
import SwiftUI

/// Forgot password: an emailed code and a new password, without leaving the app.
struct PasswordResetView: View {
    @Bindable var session: SessionController
    @State private var model: PasswordResetViewModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    init(session: SessionController, email: String) {
        self.session = session
        _model = State(initialValue: PasswordResetViewModel(service: session.dependencies_.passwordRecovery, email: email))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Reset your password")
                        .font(Typography.display)
                        .foregroundStyle(colors.textPrimary)
                    Text(model.step == .email
                        ? "We'll email you a code."
                        : "Enter the code we sent to \(model.email) and choose a new password.")
                        .font(Typography.subheadline)
                        .foregroundStyle(colors.textSecondary)
                }
                VStack(spacing: Spacing.md) {
                    switch model.step {
                    case .email:
                        InItTextField("Email", text: $model.email, systemImage: "envelope", identifier: "auth.reset.email")
                            .emailField()
                    case .code:
                        InItTextField("Code", text: $model.code, systemImage: "number", identifier: "auth.reset.code")
                        #if os(iOS)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        #endif
                        InItTextField(
                            "New password",
                            text: $model.newPassword,
                            isSecure: true,
                            systemImage: "lock",
                            identifier: "auth.reset.password"
                        )
                        .passwordField(isNew: true)
                        if model.charactersShort > 0, !model.newPassword.isEmpty {
                            Text("\(model.charactersShort) more characters")
                                .font(Typography.caption)
                                .foregroundStyle(colors.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if let message = model.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                    primaryButton
                    if model.step == .code {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let wait = model.secondsUntilResend(at: context.date)
                            Button(wait > 0 ? "Send a new code in \(wait)s" : "Send a new code") {
                                Task { await model.sendCode() }
                            }
                            .buttonStyle(.inItTertiary)
                            .disabled(wait > 0 || model.isBusy)
                            .accessibilityIdentifier("auth.reset.resend")
                        }
                        Button("Use a different email") { model.changeEmail() }
                            .buttonStyle(.inItTertiary)
                    }
                }
                .padding(Spacing.lg)
                .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.lg)
        }
        .background(colors.background.ignoresSafeArea())
        .accessibilityIdentifier("screen.passwordReset")
    }

    private var primaryButton: some View {
        Button {
            Task {
                switch model.step {
                case .email:
                    await model.sendCode()
                case .code:
                    if let authSession = await model.reset() {
                        await session.completeSignIn(with: authSession)
                        dismiss()
                    }
                }
            }
        } label: {
            HStack {
                if model.isBusy {
                    ProgressView().tint(colors.textOnAccent)
                }
                Text(model.step == .email ? "Send code" : "Set new password")
            }
        }
        .buttonStyle(.inIt(.primary, fullWidth: true))
        .disabled(model.step == .email ? !model.canSendCode : !model.canReset)
        .accessibilityIdentifier("auth.reset.submit")
    }
}
