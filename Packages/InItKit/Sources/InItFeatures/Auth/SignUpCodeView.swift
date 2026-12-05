import InItCore
import InItDesignSystem
import SwiftUI

/// Confirm a new email account with the code from its confirmation email, without leaving the app.
struct SignUpCodeView: View {
    @Bindable var session: SessionController
    @State private var code = ""
    @State private var resentAt: Date?
    @Environment(\.colors) private var colors

    static let resendWait: TimeInterval = 60

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Check your email")
                        .font(Typography.display)
                        .foregroundStyle(colors.textPrimary)
                    Text(
                        "Enter the code we sent to \(session.pendingConfirmationEmail ?? "your email"). It can take a minute to arrive; check spam too."
                    )
                    .font(Typography.subheadline)
                    .foregroundStyle(colors.textSecondary)
                }
                VStack(spacing: Spacing.md) {
                    InItTextField("Code", text: $code, systemImage: "number", identifier: "auth.confirm.code")
                    #if os(iOS)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    #endif
                    if let message = session.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                    Button {
                        Task { await session.confirmSignUp(code: code) }
                    } label: {
                        HStack {
                            if session.isBusy {
                                ProgressView().tint(colors.textOnAccent)
                            }
                            Text("Confirm")
                        }
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .disabled(RecoveryCode.normalized(code) == nil || session.isBusy)
                    .accessibilityIdentifier("auth.confirm.submit")
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let wait = resentAt.map { max(0, Int(ceil(Self.resendWait - context.date.timeIntervalSince($0)))) } ?? 0
                        Button(wait > 0 ? "Send a new code in \(wait)s" : "Send a new code") {
                            resentAt = Date()
                            Task { await session.resendConfirmation() }
                        }
                        .buttonStyle(.inItTertiary)
                        .disabled(wait > 0 || session.isBusy)
                        .accessibilityIdentifier("auth.confirm.resend")
                    }
                }
                .padding(Spacing.lg)
                .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.lg)
        }
        .background(colors.background.ignoresSafeArea())
        .accessibilityIdentifier("screen.confirmSignUp")
    }
}
