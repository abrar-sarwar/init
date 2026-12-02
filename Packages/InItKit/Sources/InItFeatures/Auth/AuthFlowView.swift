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
    @State private var wordmarkVisible = false
    @State private var tapLine: String?
    @State private var tapReaction: MiloAnimationState?
    @State private var tapCount = 0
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
        if let reaction = tapReaction {
            return reaction
        }
        return switch intro {
        case 0, 1: .carrying
        case 2: .planting
        default: .waving
        }
    }

    private var isFinished: Bool {
        intro >= 3
    }

    /// What Milo says, in order: hello first, then the promise. Tapping him cycles a few more.
    private var miloLine: String {
        if let tapLine {
            return tapLine
        }
        return intro >= 4 ? "Whatever you're working toward, we're InIt together." : "Hey, I'm Milo!"
    }

    private static let tapLines = [
        "Hi again!",
        "Psst. It grows faster with friends.",
        "Ready when you are!",
        "You and me, one small step at a time."
    ]

    private var welcome: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                colors.background.ignoresSafeArea()
                OnboardingGardenScene(mood: 0, horizon: 0.40)
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        Wordmark(size: 30)
                            .opacity(wordmarkVisible ? 1 : 0)
                        ZStack(alignment: .topLeading) {
                            GardenView(
                                state: GardenState(isPlanted: intro >= 2, growth: intro >= 3 ? 0.3 : 0),
                                milo: miloState,
                                // New people meet a Milo without his head leaf: it is earned.
                                miloStyle: MiloStyle(headLeafID: "none"),
                                miloX: intro == 0 ? -0.15 : 0.44,
                                showsMilo: true,
                                zoom: 1.5,
                                headroom: 64
                            )
                            if isFinished {
                                SpeechBubble(miloLine, tail: .bottom)
                                    .id(miloLine)
                                    .padding(.leading, Spacing.xl)
                                    .padding(.top, Spacing.xl)
                                    .transition(.scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity))
                                    .accessibilityIdentifier("auth.milo.line")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { tapMilo() }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("Milo")
                        .accessibilityHint("Tap to say hi")
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            Text("Small steps. Big growth.")
                                .font(Typography.hero)
                                .tracking(Typography.tightTracking)
                                .foregroundStyle(colors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            Text("Build better habits, keep each other going, and grow into who you want to be.")
                                .font(Typography.body)
                                .foregroundStyle(colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .opacity(isFinished ? 1 : 0)
                        .offset(y: isFinished ? 0 : 10)
                        Spacer(minLength: Spacing.sm)
                        Color.clear.frame(height: choosing == nil ? 0 : 0)
                        startActions
                            .opacity(isFinished ? 1 : 0.001)
                    }
                    .padding(.horizontal, Spacing.screenMargin)
                    .padding(.vertical, Spacing.lg)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollDisabled(true)
                .allowsHitTesting(choosing == nil)
                .accessibilityHidden(choosing != nil)
                if choosing != nil {
                    colors.background.opacity(0.55).ignoresSafeArea()
                        .onTapGesture { choosing = nil }
                        .transition(.opacity)
                    waysIn
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: intro)
        .animation(Motion.standard(reduceMotion: reduceMotion), value: tapLine)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: choosing)
        .task { await playIntro() }
    }

    /// One strong call to action, and a quiet way back in for people who already have an account.
    private var startActions: some View {
        VStack(spacing: Spacing.md) {
            Button("Let's grow") { choose(signUp: true) }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("auth.start")
            Button { choose(signUp: false) } label: {
                (Text("Already have an account? ").foregroundStyle(colors.textSecondary)
                    + Text("Log in").foregroundStyle(colors.accentStrong).fontWeight(.semibold))
                    .font(Typography.subheadline)
                    .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Already have an account? Log in")
            .accessibilityIdentifier("auth.signIn")
            Text("Free forever. No subscriptions.")
                .font(Typography.caption)
                .foregroundStyle(colors.textTertiary)
                .frame(maxWidth: .infinity)
        }
    }

    /// The ways in, as a card that rises over the garden. Everything that was on the welcome
    /// stays where it is; this only adds to it.
    private var waysIn: some View {
        let signsUp = choosing ?? true
        return VStack(spacing: Spacing.md) {
            Capsule().fill(colors.border).frame(width: 40, height: 4).padding(.top, Spacing.sm)
            Text(signsUp ? "Create your account" : "Welcome back")
                .font(Typography.title3).foregroundStyle(colors.textPrimary)
            if let message = session.errorMessage, !showEmail {
                NoticeBanner(message, kind: .error)
            }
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
                .accessibilityIdentifier(signsUp ? "auth.haveAccount" : "auth.newHere")
            Button("Not now") { choosing = nil }
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
                .accessibilityIdentifier("auth.waysIn.close")
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.bottom, Spacing.lg)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: Radius.xl, topTrailingRadius: Radius.xl, style: .continuous)
                .fill(colors.surfaceElevated)
                .overlay(UnevenRoundedRectangle(topLeadingRadius: Radius.xl, topTrailingRadius: Radius.xl, style: .continuous)
                    .strokeBorder(colors.border, lineWidth: Size.hairline))
                .ignoresSafeArea(edges: .bottom)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("auth.waysIn")
    }

    private func choose(signUp: Bool) {
        finishIntro()
        session.clearError()
        choosing = signUp
    }

    private func finishIntro() {
        intro = max(intro, 3)
        wordmarkVisible = true
    }

    /// Milo waves, or jumps, and says something short. Never blocks anything.
    private func tapMilo() {
        guard isFinished else { finishIntro()
            return
        }
        tapCount += 1
        tapLine = Self.tapLines[tapCount % Self.tapLines.count]
        tapReaction = tapCount.isMultiple(of: 2) ? .celebrating : .waving
        let mark = tapCount
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if mark == tapCount {
                tapLine = nil
                tapReaction = nil
            }
        }
    }

    /// The wordmark, a seed in the soil, Milo walking in, the seed sprouting, then the promise.
    /// Each beat is short and a tap skips ahead.
    private func playIntro() async {
        guard intro == 0 else { return }
        guard !reduceMotion else {
            intro = 4
            wordmarkVisible = true
            return
        }
        withAnimation(.easeIn(duration: 0.6)) { wordmarkVisible = true }
        for (step, pause) in [(1, 0.25), (2, 1.35), (3, 1.0), (4, 2.6)] {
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
