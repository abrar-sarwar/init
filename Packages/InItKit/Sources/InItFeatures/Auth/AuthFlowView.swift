import InItCore
import InItDesignSystem
import SwiftUI

/// The welcome: the first scene of the onboarding garden, then sign-in.
///
/// Milo walks in carrying a seed, plants it in a patch of soil and turns to say hello; the name
/// and two choices follow. A tap anywhere skips straight to the finished picture, and under Reduce
/// Motion that picture is all there is. "Let's grow" and "I already have an account" open the
/// same two ways in (Google or email), the email form set to create or to sign in accordingly.
@MainActor
public struct AuthFlowView: View {
    @Bindable private var session: SessionController
    @State private var showEmail = false
    @State private var showPhone = false
    @State private var emailSignsUp = true
    /// Which way in was asked for: `nil` until one of the two buttons is tapped.
    @State private var choosing: Bool?
    /// 0 nothing yet · 1 Milo walks in with the seed · 2 he plants it · 3 he says hello.
    @State private var intro = 0
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(session: SessionController) {
        _session = Bindable(session)
    }

    public var body: some View {
        NavigationStack {
            welcome
                .navigationDestination(isPresented: $showEmail) { EmailAuthView(session: session, startsWithSignUp: emailSignsUp) }
                .navigationDestination(isPresented: $showPhone) { PhoneAuthView(session: session) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.auth")
    }

    private var miloState: MiloAnimationState {
        switch intro {
        case 0, 1: .carrying
        case 2: .planting
        default: .waving
        }
    }

    private var isFinished: Bool {
        intro >= 3
    }

    private var welcome: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Wordmark(size: 30)
                    ZStack(alignment: .topLeading) {
                        GardenView(
                            state: GardenState(isPlanted: intro >= 2),
                            milo: miloState,
                            miloX: intro == 0 ? -0.15 : 0.44,
                            showsMilo: true,
                            zoom: 1.5,
                            headroom: 64
                        )
                        if isFinished {
                            SpeechBubble("Hey, I'm Milo.", tail: .bottom)
                                .padding(.leading, Spacing.xl)
                                .padding(.top, Spacing.xl)
                                .transition(.scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity))
                                .accessibilityIdentifier("auth.milo.line")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { finishIntro() }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("Good things grow together.")
                            .font(Typography.hero)
                            .tracking(Typography.tightTracking)
                            .foregroundStyle(colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Pick something you want to grow. Milo and your people help it along.")
                            .font(Typography.body)
                            .foregroundStyle(colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(isFinished ? 1 : 0)
                    .offset(y: isFinished ? 0 : 10)
                    Spacer(minLength: Spacing.sm)
                    actions
                        .opacity(isFinished ? 1 : 0.001)
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
                .frame(minHeight: proxy.size.height)
            }
        }
        .background(colors.background.ignoresSafeArea())
        .animation(Motion.standard(reduceMotion: reduceMotion), value: intro)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: choosing)
        .task { await playIntro() }
    }

    private var actions: some View {
        VStack(spacing: Spacing.md) {
            if let message = session.errorMessage, !showEmail {
                NoticeBanner(message, kind: .error)
            }
            if let signsUp = choosing {
                GoogleButton(isBusy: session.isBusy) { Task { await session.signIn(with: .google) } }
                Button {
                    session.clearError()
                    emailSignsUp = signsUp
                    showEmail = true
                } label: {
                    Label("Continue with Email", systemImage: "envelope.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("auth.email.continue")
                Button {
                    session.clearError()
                    showPhone = true
                } label: {
                    Label("Continue with phone", systemImage: "phone.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("auth.phone.continue")
                Button(signsUp ? "I already have an account" : "I'm new here") { choosing = !signsUp }
                    .buttonStyle(.inItTertiary)
                    .accessibilityIdentifier(signsUp ? "auth.signIn" : "auth.start")
            } else {
                Button("Let's grow") { choose(signUp: true) }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("auth.start")
                Button("I already have an account") { choose(signUp: false) }
                    .buttonStyle(.inIt(.tertiary, fullWidth: true))
                    .accessibilityIdentifier("auth.signIn")
            }
            Text("Free forever. No subscriptions.")
                .font(Typography.caption)
                .foregroundStyle(colors.textTertiary)
                .frame(maxWidth: .infinity)
        }
    }

    private func choose(signUp: Bool) {
        finishIntro()
        session.clearError()
        choosing = signUp
    }

    private func finishIntro() {
        intro = 3
    }

    /// Walk in, plant, turn and wave. Each beat is short; the whole thing is under three seconds.
    private func playIntro() async {
        guard intro == 0 else { return }
        guard !reduceMotion else {
            intro = 3
            return
        }
        for (step, pause) in [(1, 0.25), (2, 1.35), (3, 1.0)] {
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, intro < step else { return }
            intro = step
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
///
/// One password field, with show/hide instead of typing it twice. Both fields are marked up for
/// AutoFill, so a saved password can be filled and a new one can be suggested and saved.
@MainActor
private struct EmailAuthView: View {
    @Bindable var session: SessionController
    @State private var isSignUp: Bool
    @State private var email = ""
    @State private var password = ""
    @Environment(\.colors) private var colors

    init(session: SessionController, startsWithSignUp: Bool = true) {
        self.session = session
        _isSignUp = State(initialValue: startsWithSignUp)
    }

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
