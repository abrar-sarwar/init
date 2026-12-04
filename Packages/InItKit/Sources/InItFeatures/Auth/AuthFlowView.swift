import InItCore
import InItDesignSystem
import SwiftUI

/// The welcome: the first scene of the onboarding garden, then sign-in.
///
/// It opens on the app icon: the two friends' loop pulls in, their heads come together into one
/// lime circle, and that circle becomes Milo, who spins off into the garden. Then Milo walks in
/// carrying a seed, plants it in a patch of soil and turns to say hello; the name and two choices
/// follow. A tap anywhere skips straight to the finished picture, and under Reduce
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
    /// The icon before it: 1 as the splash left it · 2 the heads join · 3 they become Milo · 4 done.
    @State private var logoStep = 1
    @State private var circleStart: Date?
    /// The little pop as he stops and smiles.
    @State private var popScale: CGFloat = 1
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
        case 0: .excited
        case 1: .celebrating
        default: .happy
        }
    }

    /// The buttons have risen: the welcome is complete and can be used.
    private var isFinished: Bool {
        intro >= 4
    }

    /// What Milo says, in order: hello first, then the promise. Tapping him cycles a few more.
    private var miloLine: String {
        if let tapLine {
            return tapLine
        }
        return intro >= 5 ? "Whatever you're working toward, we're InIt together." : "Hey, I'm Milo!"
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
                // The garden fades in around Milo once he has stopped and smiled.
                OnboardingGardenScene(mood: 0, horizon: 0.40)
                    .opacity(intro >= 2 ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.6), value: intro >= 2)
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        Wordmark(size: 30)
                            .opacity(intro >= 3 ? 1 : 0)
                            .offset(y: intro >= 3 ? 0 : -8)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: intro >= 3)
                        ZStack(alignment: .topLeading) {
                            // Milo circles in toward the middle (about 2.6 s), then stops. The orbit is the only
                            // thing on a per-frame clock, and only while it lasts.
                            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: intro > 0 || reduceMotion)) { context in
                                let orbit = Self.orbit(at: context.date, since: circleStart, settled: intro > 0 || reduceMotion)
                                GardenView(
                                    state: GardenState(isPlanted: intro >= 2, growth: intro >= 3 ? 0.3 : 0),
                                    milo: miloState,
                                    // New people meet a Milo without his head leaf: it is earned.
                                    miloStyle: MiloStyle(headLeafID: "none"),
                                    miloX: 0.44,
                                    // Held back while the icon is turning into him.
                                    showsMilo: logoStep >= 4,
                                    zoom: 1.5,
                                    headroom: 64,
                                    miloOffset: orbit.offset,
                                    miloScale: orbit.scale * popScale,
                                    miloSpin: orbit.spin,
                                    groundOpacity: intro >= 2 ? 1 : 0
                                )
                                .animation(reduceMotion ? nil : .easeInOut(duration: 1.6), value: intro >= 2)
                            }
                            if intro >= 1 {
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
                        .opacity(intro >= 3 ? 1 : 0)
                        .offset(y: intro >= 3 ? 0 : 14)
                        .animation(reduceMotion ? nil : .easeOut(duration: 1.0), value: intro >= 3)
                        Spacer(minLength: Spacing.sm)
                        // The buttons come up from the bottom of the screen into their place.
                        startActions
                            .opacity(isFinished ? 1 : 0.001)
                            .offset(y: isFinished || reduceMotion ? 0 : 260)
                            .animation(reduceMotion ? nil : .spring(response: 0.95, dampingFraction: 0.8), value: isFinished)
                    }
                    .padding(.horizontal, Spacing.screenMargin)
                    .padding(.vertical, Spacing.lg)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollDisabled(true)
                .allowsHitTesting(choosing == nil)
                .accessibilityHidden(choosing != nil)
                if logoStep < 4 {
                    // Touches pass through: any tap or button skips the whole intro, as before.
                    // Centred like the splash's icon, so the hand-off from the splash doesn't move it.
                    LogoBecomesMilo(step: logoStep)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.asymmetric(insertion: .identity, removal: .spinAway))
                }
                if choosing != nil {
                    colors.background.opacity(0.55).ignoresSafeArea()
                        .onTapGesture { choosing = nil }
                        .transition(.opacity)
                    waysIn
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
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
        intro = max(intro, 4)
        logoStep = 4
    }

    /// Where Milo is while he circles in: an ellipse on the ground around his resting place that
    /// tightens as he nears it, and a little larger on the near side of the loop so it reads as depth.
    /// `offset` is in the garden's design units.
    static func orbit(at date: Date, since start: Date?, settled: Bool) -> (offset: CGSize, scale: CGFloat, spin: Double) {
        guard !settled, let start else { return (.zero, 1, 0) }
        let t = date.timeIntervalSince(start)
        let p = min(1, max(0, (t - 0.2) / 2.7))
        let eased = 1 - pow(1 - p, 2.2)
        let remaining = 1 - eased
        let angle = remaining * 2 * .pi * 1.4 + .pi
        // He spins his way in, small and far at first, turning a little slower as he arrives.
        return (
            CGSize(width: 150 * remaining * cos(angle), height: 24 * remaining * sin(angle)),
            (0.45 + 0.55 * eased) * (1 + 0.12 * remaining * sin(angle)),
            -720 * remaining
        )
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

    /// Milo circles in toward the middle and stops to smile; the garden fades in around him; the
    /// words appear; the buttons rise from the bottom. A tap anywhere skips to the end.
    private func playIntro() async {
        guard intro == 0 else { return }
        guard !reduceMotion else {
            logoStep = 4
            intro = 5
            return
        }
        // The splash's icon stays a moment, its two friends come together, and they become Milo.
        let logo: [(step: Int, pause: Double, animation: Animation)] = [
            (2, 0.9, .easeInOut(duration: 0.9)),
            (3, 1.0, .spring(response: 0.6, dampingFraction: 0.6)),
            (4, 1.3, .easeIn(duration: 0.55))
        ]
        for (step, pause, animation) in logo {
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, logoStep < step else { return }
            withAnimation(animation) { logoStep = step }
        }
        circleStart = Date()
        for (step, pause) in [(1, 3.0), (2, 0.8), (3, 1.3), (4, 0.9), (5, 2.6)] {
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, intro < step else { return }
            withAnimation(.easeInOut(duration: 0.4)) { intro = step }
            if step == 1 {
                // He pops out smiling.
                popScale = 1.22
                withAnimation(.spring(response: 0.45, dampingFraction: 0.45)) { popScale = 1 }
            }
        }
    }
}

/// The app icon turning into Milo, at the start of the welcome. `step` as in `AuthFlowView.logoStep`.
private struct LogoBecomesMilo: View {
    let step: Int
    private let side = BrandMark.introSide

    var body: some View {
        ZStack(alignment: .topLeading) {
            BrandMark(merge: step >= 2 ? 1 : 0, release: step >= 3 ? 1 : 0)
                .frame(width: side, height: side)
            // He grows out of the joined head, right where it was.
            MiloAvatarView(state: .celebrating, size: side * 0.5, style: MiloStyle(headLeafID: "none"))
                .scaleEffect(step >= 3 ? 1 : 0.4)
                .opacity(step >= 3 ? 1 : 0)
                .position(x: side * BrandMark.mergePoint.x, y: side * BrandMark.mergePoint.y)
        }
        .frame(width: side, height: side)
    }
}

private extension AnyTransition {
    /// Milo spins away small, as the garden's Milo spins in from far off.
    static var spinAway: AnyTransition {
        .modifier(active: SpinAway(progress: 1), identity: SpinAway(progress: 0))
    }
}

private struct SpinAway: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(-360 * progress))
            .scaleEffect(1 - 0.7 * progress)
            .opacity(1 - progress)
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

    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Namespace private var modeSpace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                // Milo, in the same garden as the welcome, saying hello.
                HStack(alignment: .bottom, spacing: Spacing.sm) {
                    MiloAvatarView(state: isSignUp ? .happy : .waving, size: 64, style: MiloStyle(headLeafID: "none"), grounded: true)
                    SpeechBubble(isSignUp ? "Let's get you set up!" : "Welcome back! I missed you.", tail: .leading)
                        .id(isSignUp)
                        .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
                }
                .padding(.top, Spacing.md)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(isSignUp ? "Create your account" : "Welcome back")
                        .font(Typography.display)
                        .foregroundStyle(colors.textPrimary)
                        .contentTransition(.opacity)
                    Text(isSignUp ? "Your goals stay private until you choose to share them." : "Pick up right where you left off.")
                        .font(Typography.subheadline)
                        .foregroundStyle(colors.textSecondary)
                }

                modeSwitch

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
                            .frame(maxWidth: .infinity, alignment: .leading)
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
                .padding(Spacing.lg)
                .background(colors.surfaceElevated.opacity(0.94), in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).strokeBorder(
                    colors.border,
                    lineWidth: Size.hairline
                ))
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)

                Label("Private by default. Nothing is shared until you choose to.", systemImage: "lock.shield")
                    .font(Typography.caption)
                    .foregroundStyle(colors.textTertiary)
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.xl)
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: isSignUp)
        }
        .scrollDismissesKeyboard(.interactively)
        .background {
            ZStack {
                colors.background
                // The same living garden as the welcome, low behind the form.
                OnboardingGardenScene(mood: 0.1, horizon: 0.215)
                    .opacity(0.9)
            }
            .ignoresSafeArea()
        }
        .inlineTitle()
        .onChange(of: email) { session.clearError() }
        .onChange(of: password) { session.clearError() }
    }

    /// Create account or sign in: one capsule, with the choice sliding between the two.
    private var modeSwitch: some View {
        HStack(spacing: 0) {
            ForEach([true, false], id: \.self) { signUp in
                Button {
                    isSignUp = signUp
                    session.clearError()
                } label: {
                    Text(signUp ? "Create account" : "Sign in")
                        .font(Typography.bodyEmphasis)
                        .foregroundStyle(isSignUp == signUp ? colors.textOnAccent : colors.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if isSignUp == signUp {
                                Capsule().fill(colors.accent).matchedGeometryEffect(id: "mode", in: modeSpace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSignUp == signUp ? [.isSelected] : [])
                .accessibilityIdentifier(signUp ? "auth.mode.signUp" : "auth.mode.signIn")
            }
        }
        .padding(4)
        .background(colors.surface.opacity(0.9), in: Capsule())
        .overlay(Capsule().strokeBorder(colors.border, lineWidth: Size.hairline))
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
