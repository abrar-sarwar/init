import InItCore
import InItDesignSystem
import SwiftUI

/// Onboarding as one growing garden.
///
/// The screen is three fixed bands around one scrolling area: a slim header, the garden with Milo
/// and his line, then the scene's own content, and the main button at the bottom. The garden is
/// built once and kept for the whole of onboarding. Each scene only changes what it shows (a leaf
/// for an interest, a bud for the first goal, friends for the social part), so moving forward
/// grows it and going back restores it, without replaying anything.
@MainActor
public struct OnboardingFlowView: View {
    @State private var viewModel: OnboardingViewModel
    private let dependencies: AppDependencies
    #if DEBUG
        private var previewHealth: PreviewHealthState?
    #endif
    @State private var showEditor = false
    /// Where the garden's ground line is on screen, so the world behind it meets it.
    @State private var groundY: CGFloat?
    /// The page's frame on screen, so the camera knows where Milo and the plant are within it.
    @State private var pageFrame: CGRect = .zero

    /// "I'm ready": the camera moves in toward Milo, his friends and the little plant, and the year
    /// grows the tree from right there.
    private var pushIn: CGFloat {
        viewModel.scene == .ready && !reduceMotion ? 1.6 : 1
    }

    /// The whole screen, safe areas included, as the finale fills it.
    @State private var screenSize: CGSize = .zero

    /// As it moves in, the camera also settles the soil where the year's ground starts, so the garden
    /// and the year's first picture line up when one dissolves into the other.
    private var pushDrop: CGFloat {
        guard viewModel.scene == .ready, !reduceMotion, let groundY, screenSize.height > 0 else { return 0 }
        // The visible soil sits a little above the measured ground line.
        let soilAfterPush = (groundY - 46) + 16 * pushIn
        return screenSize.height * LifetimeScene.openingGroundShare - soilAfterPush
    }

    /// The point the camera moves in on: just above the soil, between Milo and the plant.
    private var focus: UnitPoint {
        guard let groundY, pageFrame.height > 0 else { return UnitPoint(x: 0.46, y: 0.3) }
        return UnitPoint(x: 0.46, y: max(0, min(1, (groundY - 46 - pageFrame.minY) / pageFrame.height)))
    }

    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(
        session: SessionController,
        dependencies: AppDependencies,
        initialScene: OnboardingScene = .meetMilo
    ) {
        _viewModel = State(initialValue: OnboardingViewModel(dependencies: dependencies, session: session, initialScene: initialScene))
        self.dependencies = dependencies
    }

    #if DEBUG
        init(preview: OnboardingPreview) {
            _viewModel = State(initialValue: preview.model)
            dependencies = preview.dependencies
            previewHealth = preview.health
        }
    #endif

    public var body: some View {
        VStack(spacing: 0) {
            header
                .opacity(viewModel.scene == .ready ? 0 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: viewModel.scene == .ready)
            if viewModel.isLoaded {
                gardenBand
                stage
                    // The last question and the finale are one page, so it moves with the camera.
                    .id(viewModel.scene == .ready ? OnboardingScene.circles : viewModel.scene)
                    // A slow, deliberate hand-off: the old page lets go first, then the new one rises in, so the
                    // two are never on screen together and the garden has time to move between them.
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 30)).animation(.easeOut(duration: 0.85).delay(0.45)),
                        removal: .opacity.animation(.easeIn(duration: 0.4))
                    ))
                // The ending has no footer: its one button appears only when the time-lapse is over. The
                // last one stays in place and fades as it travels down with the rest of the page.
                let leaving = viewModel.scene == .ready
                footer
                    .opacity(leaving ? 0 : 1)
                    .animation(reduceMotion ? nil : .easeIn(duration: 0.7), value: leaving)
                    .allowsHitTesting(!leaving)
                    .disabled(leaving)
                    // Out of reach while it fades: no button exists during the dissolve into the year.
                    .accessibilityElement(children: leaving ? .ignore : .contain)
                    .accessibilityHidden(leaving)
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // "I'm ready": the camera moves in on Milo and the plant, and the year grows the tree from there.
        .background {
            // The world behind the questions: one scene for the whole of onboarding, its light
            // warming as the person gets further in (held as it was on the last question while the
            // camera lifts away, so pressing "I'm ready" never makes it redraw).
            OnboardingGardenScene(
                mood: Double(layoutScene.index) / Double(max(1, OnboardingScene.allCases.count - 1)),
                horizon: 0.335,
                horizonY: groundY
            )
            .ignoresSafeArea()
            // As the camera moves in and the garden settles, its top edge melts into the night sky
            // instead of showing as a line.
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: viewModel.scene == .ready ? .clear : .black, location: 0),
                        .init(color: .black, location: 0.16)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
        }
        // The page and the garden behind it move as one picture: a move of the finished picture, not
        // of the layout, so nothing inside it slides on its own.
        .visualEffect { [pushIn, focus, pushDrop] content, _ in
            content.scaleEffect(pushIn, anchor: focus).offset(y: pushDrop)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.8), value: pushIn)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { new in
            if viewModel.scene != .ready {
                pageFrame = new
            }
        }
        .background {
            ZStack {
                colors.background
                NightSky().equatable()
            }
            .ignoresSafeArea()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
                if viewModel.scene != .ready {
                    screenSize = new
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.8), value: viewModel.scene == .ready)
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.0), value: viewModel.scene)
        .overlay {
            if viewModel.scene == .ready, viewModel.isLoaded {
                OnboardingEndingOverlay(viewModel: viewModel)
            } else if viewModel.scene == .circles, viewModel.isLoaded {
                // Built out of sight on the last question, so the finale starts with nothing to set up.
                FinaleWarmup(viewModel: viewModel)
                    .transition(.identity)
            }
        }
        .environment(\.miloStyle, viewModel.style)
        .miloHaptic(viewModel.haptic?.value, trigger: viewModel.haptic?.count ?? 0)
        .task {
            viewModel.animator.reduceMotion = reduceMotion
            await viewModel.start()
        }
        .onChange(of: reduceMotion) { _, new in viewModel.animator.reduceMotion = new }
        .sheet(isPresented: $showEditor) {
            GoalEditorView(viewModel: GoalEditorViewModel(
                dependencies: dependencies,
                goal: viewModel.goal,
                category: viewModel.interests.first,
                newGoalID: viewModel.firstGoalID,
                // Onboarding keeps its own list of commitments; it offers objective commitments in its picker instead.
                offersObjectives: false
            )) { goal in
                viewModel.adopt(goal)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.onboarding")
    }

    // MARK: Bands

    private var header: some View {
        HStack(spacing: Spacing.sm) {
            if viewModel.canGoBack {
                Button { viewModel.back() } label: {
                    Image(systemName: "chevron.left").font(.body.weight(.bold))
                        .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                }
                .buttonStyle(.plain)
                .foregroundStyle(colors.textSecondary)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("onboarding.back")
            } else {
                Color.clear.frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
            }
            Spacer(minLength: 0)
            OnboardingProgress(scene: viewModel.scene)
            Spacer(minLength: 0)
            Color.clear.frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
        }
        .padding(.horizontal, Spacing.sm)
    }

    /// How close the garden is framed. Its height follows what has grown (see `GardenView`); short
    /// screens and large text pull back a little so the questions keep their room.
    /// The page's layout. On "I'm ready" it stays exactly as the last question had it, so the camera
    /// carries the whole page away as one picture: nothing inside it resizes or slides on its own.
    private var layoutScene: OnboardingScene {
        viewModel.scene == .ready ? .circles : viewModel.scene
    }

    private var gardenZoom: CGFloat {
        let compact = verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
        let base: CGFloat = switch layoutScene {
        case .interests, .firstGoal: 1.15
        case .name, .username: 1.4
        case .appleHealth, .meetMilo: 1.3
        case .friends, .habit: 1.18
        case .circles, .participation: 1
        // The ending gives the garden the stage.
        case .ready: 1.25
        }
        return compact ? base * 0.8 : base
    }

    private var gardenBand: some View {
        ZStack(alignment: .topLeading) {
            GardenView(
                state: viewModel.garden,
                milo: viewModel.animator.state,
                miloX: layoutScene == .circles && viewModel.participation == .independently
                    ? OnboardingArt.miloX(for: .appleHealth)
                    : OnboardingArt.miloX(for: layoutScene),
                isWatering: layoutScene == .appleHealth || (layoutScene == .circles && viewModel.participation == .independently),
                isWide: false,
                zoom: gardenZoom,
                // Room above for Milo's bubble (kept as it was while the page is carried away).
                headroom: viewModel.line.isEmpty && viewModel.scene != .ready ? 8 : 58,
                featuresMilo: false
            )
            .miloFlourish(viewModel.flourish?.value, trigger: viewModel.flourish?.count ?? 0)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { proxy in
                // The soil sits near the bottom of the band.
                let frame = proxy.frame(in: .global)
                return (frame.minY + frame.height * 0.86).rounded()
            } action: { new in
                // Held while the camera lifts away, so the meadow stays joined to the page.
                if viewModel.scene != .ready {
                    groundY = new
                }
            }
            // At the ending the year takes over; his last line would only ghost through the dissolve.
            if !viewModel.line.isEmpty, viewModel.scene != .ready {
                SpeechBubble(viewModel.line, tail: .bottom)
                    .frame(maxWidth: 290, alignment: .leading)
                    .id(viewModel.line)
                    .transition(.scale(scale: 0.92, anchor: .bottomLeading).combined(with: .opacity))
                    .padding(.leading, Spacing.screenMargin)
                    .accessibilityIdentifier("onboarding.milo.line")
            }
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.line)
        .animation(Motion.scene(reduceMotion: reduceMotion), value: gardenZoom)
    }

    @ViewBuilder private var stage: some View {
        switch viewModel.scene {
        case .meetMilo: MeetMiloScene(viewModel: viewModel)
        case .name: NameScene(viewModel: viewModel)
        case .username: UsernameScene(viewModel: viewModel)
        case .interests: InterestsScene(viewModel: viewModel)
        case .firstGoal: FirstGoalScene(viewModel: viewModel) { showEditor = true }
        case .appleHealth: healthScene
        // "I'm ready" keeps the last question where it is, so it travels down with the garden as the
        // camera lifts and fades out on the way: one picture moving, nothing jumping out of it.
        case .circles, .participation, .ready:
            let leaving = viewModel.scene == .ready
            CirclesScene(viewModel: viewModel)
                .opacity(leaving ? 0 : 1)
                .animation(reduceMotion ? nil : .easeIn(duration: 0.9), value: leaving)
                .allowsHitTesting(!leaving)
                .disabled(leaving)
                .accessibilityElement(children: leaving ? .ignore : .contain)
                .accessibilityHidden(leaving)
                .overlay {
                    if leaving {
                        Color.clear
                            .accessibilityElement()
                            .accessibilityIdentifier("onboarding.scene.ready")
                    }
                }
        case .friends: EmptyView()
        case .habit: EmptyView()
        }
    }

    /// Connect Apple Health. Shown to everyone after their first commitment, whatever it was: the
    /// screen stays up when Health can't be used and says so, and "Maybe later" always moves on.
    private var healthScene: some View {
        OnboardingPage(
            "Less logging. More living.",
            subtitle: "Workouts and steps can count toward your goals by themselves. InIt asks only for what your commitments use, and checking in by hand always works."
        ) {
            if viewModel.healthCategories.isEmpty {
                // Nothing chosen can be counted by Health, so nothing is asked for.
                Text(
                    "None of your commitments can be counted by Apple Health, so there's nothing to connect. You can always check in by hand."
                )
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                .accessibilityIdentifier("onboarding.health.nothingToCount")
            }
            if let notice = viewModel.healthNotice {
                NoticeBanner(notice)
                    .accessibilityIdentifier("onboarding.health.unavailable")
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ForEach(viewModel.healthCategories) { source in
                    HStack(spacing: Spacing.sm) {
                        Circle().fill(colors.accentStrong).frame(width: 5, height: 5).accessibilityHidden(true)
                        Text(healthCategoryTitle(source)).font(Typography.subheadline).foregroundStyle(colors.textPrimary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("onboarding.health.category.\(source.id.rawValue)")
                }
            }
            .opacity(viewModel.isAppleHealthUnavailable ? 0.55 : 1)
            if viewModel.offersOptionalSleep, viewModel.canConnectAppleHealth {
                // Optional and off: sleep is only read when this is turned on.
                Toggle(isOn: $viewModel.wantsSleep) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Sleep").font(Typography.subheadline).foregroundStyle(colors.textPrimary)
                        Text("Let InIt read how long you slept, only if you want sleep goals to count by themselves.")
                            .font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                .tint(colors.accentStrong)
                .accessibilityIdentifier("onboarding.health.sleepOption")
            }
            Text("Read-only. Never used for ads, and never shared unless you choose to.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
            if viewModel.isHealthAuthorizationFixture {
                Text("Simulated Apple Health setup (development)").font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            #if DEBUG
                if let previewHealth {
                    Text("Simulated scenario: \(previewHealth.rawValue)")
                        .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        .accessibilityIdentifier("onboarding.health.previewScenario")
                }
            #endif
            if viewModel.canConnectAppleHealth, viewModel.suggestedHealthSource != nil {
                Toggle(
                    viewModel.healthMatchCount == 1
                        ? "Count my goal automatically"
                        : "Count \(viewModel.healthMatchCount) of my goals automatically",
                    isOn: $viewModel.useHealthForGoal
                )
                .font(Typography.subheadline)
                .tint(colors.accentStrong)
                .accessibilityIdentifier("onboarding.health.useForGoal")
            }
            if viewModel.canUseFocusTimer {
                Button("Use a focus timer instead") { Task { await viewModel.chooseFocusTimer() } }
                    .buttonStyle(.inItTertiary)
                    .disabled(viewModel.isWorking)
                    .accessibilityIdentifier("onboarding.health.focusTimer")
            }
        }
        .task { await viewModel.refreshHealthStatus() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.appleHealth")
    }

    private func healthCategoryTitle(_ source: TrackingSource) -> String {
        switch source.id {
        case .healthSteps: "Daily steps"
        case .healthWorkouts: "Workouts"
        case .healthWorkoutMinutes: "Workout duration"
        case .healthDistance: "Walking and running distance"
        case .healthSleep: "Sleep duration"
        default: source.title
        }
    }

    /// Skipping the first goal is allowed, and looks like the quieter choice it is.
    private var isSkipping: Bool {
        viewModel.scene == .firstGoal && viewModel.goal == nil && !viewModel.isChoosingCommitment
    }

    /// The main button steps back when it is the smaller of two choices: skipping the first goal, or
    /// "Maybe later" under Connect. Where Health can't be used, moving on is the only choice.
    private var isQuietChoice: Bool {
        isSkipping || (viewModel.scene == .appleHealth && !viewModel.isAppleHealthUnavailable && !viewModel.healthCategories.isEmpty)
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.errorMessage {
                NoticeBanner(message, kind: .error)
            }
            // With nothing to connect there is no Connect button at all, just a normal Continue.
            if viewModel.scene == .appleHealth, !viewModel.healthCategories.isEmpty {
                Button {
                    Task { await viewModel.connectAppleHealth() }
                } label: {
                    HStack(spacing: Spacing.sm) {
                        if viewModel.isWorking {
                            ProgressView().tint(colors.textOnAccent)
                        }
                        Text("Connect Apple Health")
                    }
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(viewModel.isWorking || !viewModel.canConnectAppleHealth || viewModel.healthCategories.isEmpty)
                .accessibilityHint(viewModel.isAppleHealthUnavailable ? "Apple Health can't be used on this device" : "")
                .accessibilityIdentifier("onboarding.health.connect")
            }
            Button {
                Task {
                    await viewModel.advance()
                }
            } label: {
                HStack(spacing: Spacing.sm) {
                    // On the Apple Health step the work in progress belongs to Connect, above.
                    if viewModel.isWorking, viewModel.scene != .appleHealth {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text(viewModel.continueTitle)
                }
            }
            .buttonStyle(.inIt(isQuietChoice ? .tertiary : .primary, fullWidth: true))
            .disabled(viewModel.isWorking)
            // Stays tappable when a scene isn't complete: Milo then says what is missing.
            .opacity(viewModel.canContinue ? 1 : 0.55)
            .accessibilityHint(viewModel.canContinue ? "" : "Something on this screen still needs an answer")
            .accessibilityIdentifier(
                viewModel
                    .scene == .ready ? "onboarding.leaving" :
                    (viewModel.isChoosingCommitment ? "onboarding.goal.accept" : "onboarding.continue")
            )
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.md)
        .background(colors.background)
    }
}

// MARK: - Shared scene pieces

/// Where you are in onboarding: a row of small peas, the ones behind you filled in.
struct OnboardingProgress: View {
    let scene: OnboardingScene
    @Environment(\.colors) private var colors

    /// Counted from the first question; Milo's hello isn't a step.
    private var steps: [OnboardingScene] {
        Array(OnboardingScene.flow.dropFirst())
    }

    var body: some View {
        let current = steps.firstIndex(of: scene == .participation ? .circles : scene) ?? 0
        HStack(spacing: Spacing.xs) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, _ in
                PeaBodyShape()
                    .fill(index <= current ? colors.accentStrong : colors.border)
                    .frame(width: index == current ? 12 : 8, height: index == current ? 11 : 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(steps.count)")
        .accessibilityIdentifier("onboarding.progress")
    }
}

/// A scene's page under the garden: a confident headline, a line of support, then the answers.
/// Scrolls when it has to (large text, a keyboard), and is left-aligned like the rest of the app.
struct OnboardingPage<Content: View>: View {
    let title: String
    let subtitle: String?
    /// Sits at the bottom of the screen, by the keyboard, so the garden above gets the room (the
    /// name and username questions).
    let bottomAligned: Bool
    @ViewBuilder let content: Content
    @Environment(\.colors) private var colors

    init(_ title: String, subtitle: String? = nil, bottomAligned: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.bottomAligned = bottomAligned
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                pageContent
                    .frame(minHeight: proxy.size.height, alignment: bottomAligned ? .bottom : .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var pageContent: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title)
                    .font(Typography.title)
                    .tracking(Typography.tightTracking)
                    .foregroundStyle(colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("onboarding.title")
                if let subtitle {
                    Text(subtitle)
                        .font(Typography.subheadline)
                        .foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(iOS)
    #Preview("Onboarding") {
        OnboardingFlowView(session: SessionController(dependencies: .preview), dependencies: .preview).theme(.matcha)
    }
#endif

/// Everything the finale shows, made once out of sight while the last question is on screen: after
/// that screen has settled, a piece at a time (the picture, the words, the closing lines, Milo's
/// celebration), so neither the tap on "I'm ready" nor the first frame of the year has anything to set
/// up, and the first second of the year is already recorded in the background.
private struct FinaleWarmup: View {
    let viewModel: OnboardingViewModel
    @State private var parts = 0
    @State private var celebration = 0

    private static let poses: [MiloAnimationState] = [.excited, MiloAnimationState(cue: "watching"), .proud, .happy, .waving]

    var body: some View {
        ZStack {
            if parts >= 1 {
                OnboardingEndingOverlay(viewModel: viewModel, warmup: .start)
            }
            if parts >= 2 {
                OnboardingEndingOverlay(viewModel: viewModel, warmup: .end)
            }
            if parts == 3 {
                // Milo's hop when "I'm ready" is pressed, and each pose he takes from there on.
                Color.clear.frame(width: 1, height: 1)
                    .miloFlourish(.hop, trigger: celebration)
                ForEach(Array(Self.poses.enumerated()), id: \.offset) { _, pose in
                    MiloAvatarView(state: pose, size: 120, style: viewModel.style, grounded: true)
                }
            }
        }
        // Drawn, but so faintly it can never be seen.
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            for _ in 0 ..< 3 {
                parts += 1
                try? await Task.sleep(for: .milliseconds(350))
            }
            celebration += 1
            // Once made and drawn, the Milos are let go: no need to keep them animating unseen.
            try? await Task.sleep(for: .seconds(1.2))
            parts += 1
        }
    }
}

/// The night sky above the garden, with a scatter of stars: what the camera lifts into before the year
/// begins. Drawn once.
struct NightSky: View, Equatable {
    var body: some View {
        Canvas { context, size in
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.03, green: 0.06, blue: 0.06), Color(red: 0.05, green: 0.1, blue: 0.08)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            var seed: UInt64 = 0x9E3779B9
            func next() -> CGFloat {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat((seed >> 33) % 10_000) / 10_000
            }
            for _ in 0 ..< 60 {
                let x = next() * size.width, y = next() * size.height, r = 0.6 + next() * 1.3
                context.fill(
                    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                    with: .color(.white.opacity(0.25 + 0.6 * Double(next())))
                )
            }
        }
        .accessibilityHidden(true)
    }
}
