import InItCore
import InItDesignSystem
import SwiftUI

/// Welcome → create account / sign in.
@MainActor
public struct AuthFlowView: View {
    enum Mode: Hashable { case signUp, signIn }

    @Bindable private var session: SessionController
    @State private var path: [Mode] = []
    @Environment(\.colors) private var colors

    public init(session: SessionController) {
        _session = Bindable(session)
    }

    public var body: some View {
        NavigationStack(path: $path) {
            welcome
                .navigationDestination(for: Mode.self) { mode in
                    CredentialsView(session: session, mode: mode)
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.auth")
    }

    private var welcome: some View {
        ZStack {
            LinearGradient(colors: [colors.accentSoft, colors.background], startPoint: .top, endPoint: .center).ignoresSafeArea()
            VStack(spacing: Spacing.xl) {
                Spacer()
                MiloAvatarView(expression: .cheering, size: 150)
                VStack(spacing: Spacing.sm) {
                    Wordmark(size: 56)
                    Text("We're in it together.")
                        .font(Typography.title2)
                        .foregroundStyle(colors.textSecondary)
                    Text("Set goals. Track progress automatically. Grow alongside friends and communities, with Milo cheering you on.")
                        .font(Typography.body)
                        .foregroundStyle(colors.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.xl)
                        .padding(.top, Spacing.xs)
                }
                Spacer()
                VStack(spacing: Spacing.md) {
                    Button("Create account") { path = [.signUp] }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("auth.createAccount")
                    Button("I already have an account") { path = [.signIn] }
                        .buttonStyle(.inIt(.tertiary, fullWidth: true))
                        .accessibilityIdentifier("auth.signIn")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.xl)
            }
        }
    }
}

@MainActor
private struct CredentialsView: View {
    @Bindable var session: SessionController
    let mode: AuthFlowView.Mode
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @Environment(\.colors) private var colors

    private var isSignUp: Bool {
        mode == .signUp
    }

    private var canSubmit: Bool {
        guard !email.isEmpty, password.count >= AuthValidation.minimumPasswordLength else { return false }
        return isSignUp ? password == confirm : true
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(isSignUp ? "Create your account" : "Welcome back")
                        .font(Typography.display)
                        .foregroundStyle(colors.textPrimary)
                    Text(isSignUp ? "Your goals stay private until you choose to share them." : "Pick up right where you left off.")
                        .font(Typography.subheadline)
                        .foregroundStyle(colors.textSecondary)
                }
                .padding(.top, Spacing.lg)

                VStack(spacing: Spacing.md) {
                    InItTextField("Email", text: $email, systemImage: "envelope", identifier: "auth.email")
                        .emailField()
                    // No .newPassword content type: iOS password AutoFill overlays the field and swallows input.
                    InItTextField("Password", text: $password, isSecure: true, systemImage: "lock", identifier: "auth.password")
                    if isSignUp {
                        InItTextField(
                            "Confirm password",
                            text: $confirm,
                            isSecure: true,
                            systemImage: "lock.rotation",
                            identifier: "auth.confirm"
                        )
                        Text("At least \(AuthValidation.minimumPasswordLength) characters.")
                            .font(Typography.caption)
                            .foregroundStyle(colors.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if let message = session.errorMessage {
                    NoticeBanner(message, kind: .error)
                }

                Button {
                    Task { isSignUp ? await session.signUp(email: email, password: password) : await session.signIn(
                        email: email,
                        password: password
                    ) }
                } label: {
                    HStack {
                        if session.isBusy {
                            ProgressView().tint(colors.textOnAccent)
                        }
                        Text(isSignUp ? "Create account" : "Sign in")
                    }
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(!canSubmit || session.isBusy)
                .accessibilityIdentifier("auth.submit")

                if isSignUp {
                    Text("By continuing you agree to keep InIt a kind place. Community guidelines arrive with public features.")
                        .font(Typography.caption)
                        .foregroundStyle(colors.textTertiary)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(colors.background)
        .inlineTitle()
        .onChange(of: email) { session.clearError() }
        .onChange(of: password) { session.clearError() }
    }
}

#if os(iOS)
    #Preview("Auth") {
        AuthFlowView(session: SessionController(dependencies: .preview)).theme(.matcha)
    }
#endif
