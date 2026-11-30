import InItCore
import InItDesignSystem
import SwiftUI

/// Welcome → Continue with Google / Continue with Email.
@MainActor
public struct AuthFlowView: View {
    @Bindable private var session: SessionController
    @State private var showEmail = false
    @Environment(\.colors) private var colors

    public init(session: SessionController) {
        _session = Bindable(session)
    }

    public var body: some View {
        NavigationStack {
            welcome
                .navigationDestination(isPresented: $showEmail) { EmailAuthView(session: session) }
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
                    if let message = session.errorMessage, !showEmail {
                        NoticeBanner(message, kind: .error)
                    }
                    GoogleButton(isBusy: session.isBusy) { Task { await session.signIn(with: .google) } }
                    Button {
                        session.clearError()
                        showEmail = true
                    } label: {
                        Label("Continue with Email", systemImage: "envelope.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("auth.email.continue")
                    Text("Free forever. No subscriptions.")
                        .font(Typography.caption)
                        .foregroundStyle(colors.textTertiary)
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.xl)
            }
        }
    }
}

/// "Continue with Google", following Google's sign-in branding: the standard multicolour "G" on a
/// white (light) or near-black (dark) surface with a neutral border, unmodified logo, and the
/// approved "Continue with Google" wording. Deliberately not themed.
private struct GoogleButton: View {
    let isBusy: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if isBusy {
                    ProgressView()
                } else {
                    Image("GoogleG", bundle: .main).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                }
                Text("Continue with Google").font(.system(size: 16, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .foregroundStyle(scheme == .dark ? Color(red: 0.89, green: 0.89, blue: 0.89) : Color(red: 0.12, green: 0.12, blue: 0.12))
            .background(scheme == .dark ? Color(red: 0.075, green: 0.075, blue: 0.078) : .white, in: Capsule())
            .overlay(Capsule().strokeBorder(
                scheme == .dark ? Color(red: 0.56, green: 0.57, blue: 0.56) : Color(red: 0.455, green: 0.467, blue: 0.459),
                lineWidth: 1
            ))
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityIdentifier("auth.google")
    }
}

/// Email + password, with one switch between creating an account and signing in.
@MainActor
private struct EmailAuthView: View {
    @Bindable var session: SessionController
    @State private var isSignUp = true
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @Environment(\.colors) private var colors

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

                HStack(spacing: Spacing.xs) {
                    SelectableChip("Create account", isSelected: isSignUp) { isSignUp = true
                        session.clearError()
                    }
                    .accessibilityIdentifier("auth.mode.signUp")
                    SelectableChip("Sign in", isSelected: !isSignUp) { isSignUp = false
                        session.clearError()
                    }
                    .accessibilityIdentifier("auth.mode.signIn")
                }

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
