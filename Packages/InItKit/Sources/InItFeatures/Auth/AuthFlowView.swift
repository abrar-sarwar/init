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

    /// The first thing anyone sees: Milo and two example looks in a pod, the promise, and two ways in.
    private var welcome: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    HStack {
                        Wordmark(size: 34)
                        Spacer()
                    }
                    Spacer(minLength: Spacing.sm)
                    VStack(spacing: Spacing.md) {
                        SpeechBubble("Hey! I'm Milo.", tail: .bottom)
                        PodView(
                            members: WelcomeArt.members,
                            mood: .welcoming(memberID: WelcomeArt.miloID),
                            width: min(max(proxy.size.width - Spacing.screenMargin * 2, 120), 340)
                        )
                        .accessibilityLabel("Milo waving from a pod, with two example Milos beside him")
                    }
                    VStack(spacing: Spacing.sm) {
                        HeroTitle("We're in it together.", alignment: .center)
                        Text("Small steps. Real growth. Pick a goal, bring your friends, and Milo will be right there with you.")
                            .font(Typography.body)
                            .foregroundStyle(colors.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Spacing.sm)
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
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
                .frame(minHeight: proxy.size.height)
            }
        }
        .background(colors.background.ignoresSafeArea())
    }
}

/// The pod on the welcome screen: Milo in the middle with two example looks beside him.
/// Illustrations, not people.
private enum WelcomeArt {
    static let miloID = "milo"
    static let members: [PodMember] = [
        PodMember(id: "example-a", name: "Example", style: MiloStyle(colorID: "peach", accessoryID: "glasses")),
        PodMember(id: miloID, name: "Milo", style: .classic),
        PodMember(id: "example-b", name: "Example", style: MiloStyle(colorID: "sky", hatID: "beanie")),
    ]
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
///
/// One password field, with show/hide instead of typing it twice. Both fields are marked up for
/// AutoFill, so a saved password can be filled and a new one can be suggested and saved.
@MainActor
private struct EmailAuthView: View {
    @Bindable var session: SessionController
    @State private var isSignUp = true
    @State private var email = ""
    @State private var password = ""
    @Environment(\.colors) private var colors

    private var charactersShort: Int {
        AuthValidation.charactersShort(password: password)
    }

    private var canSubmit: Bool {
        !email.isEmpty && charactersShort == 0
    }

    /// Automated runs type into the fields directly; the system's password suggestion sheet would
    /// cover them. Everyone else gets AutoFill.
    private var offersAutofill: Bool {
        #if DEBUG
            !ProcessInfo.processInfo.arguments.contains("--ui-test-local-backend")
        #else
            true
        #endif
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
                    if offersAutofill {
                        InItTextField("Email", text: $email, systemImage: "envelope", identifier: "auth.email")
                            .accountField()
                        InItTextField("Password", text: $password, isSecure: true, systemImage: "lock", identifier: "auth.password")
                            .passwordField(isNew: isSignUp)
                    } else {
                        InItTextField("Email", text: $email, systemImage: "envelope", identifier: "auth.email")
                            .emailField()
                        InItTextField("Password", text: $password, isSecure: true, systemImage: "lock", identifier: "auth.password")
                    }
                    if isSignUp {
                        passwordRule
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

    /// The password rule, answered as it is typed: what is needed, how far there is to go, then a tick.
    private var passwordRule: some View {
        Group {
            if password.isEmpty {
                Text("At least \(AuthValidation.minimumPasswordLength) characters.")
                    .foregroundStyle(colors.textTertiary)
            } else if charactersShort > 0 {
                Label(
                    "\(charactersShort) more \(charactersShort == 1 ? "character" : "characters") to go.",
                    systemImage: "ellipsis.circle"
                )
                .foregroundStyle(colors.warning)
                .accessibilityIdentifier("auth.password.short")
            } else {
                Label("Long enough.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(colors.success)
                    .accessibilityIdentifier("auth.password.valid")
            }
        }
        .font(Typography.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(iOS)
    #Preview("Auth") {
        AuthFlowView(session: SessionController(dependencies: .preview)).theme(.matcha)
    }
#endif
