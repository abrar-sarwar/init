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
    @State private var showFindFriends = false
    /// Where the garden's ground line is on screen, so the world behind it meets it.
    @State private var groundY: CGFloat?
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
            if viewModel.isLoaded {
                gardenBand
                stage
                    .id(viewModel.scene)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                // The ending has no footer: its one button appears only when the time-lapse is over.
                if viewModel.scene != .ready {
                    footer
                }
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                colors.background
                // The world behind the questions: one scene for the whole of onboarding, its light
                // warming as the person gets further in.
                OnboardingGardenScene(
                    mood: Double(viewModel.scene.index) / Double(max(1, OnboardingScene.allCases.count - 1)),
                    horizon: 0.335,
                    horizonY: groundY
                )
            }
            .ignoresSafeArea()
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.scene)
        .overlay {
            if viewModel.scene == .ready, viewModel.isLoaded {
                OnboardingEndingOverlay(viewModel: viewModel)
            }
        }
        .environment(\.miloStyle, viewModel.style)
        .miloHaptic(viewModel.haptic?.value, trigger: viewModel.haptic?.count ?? 0)
        .task {
            viewModel.animator.reduceMotion = reduceMotion
            await viewModel.start()
        }
        .onChange(of: reduceMotion) { _, new in viewModel.animator.reduceMotion = new }
        .sheet(isPresented: $showFindFriends) {
            // The Contacts prompt can only come from inside this sheet, after "Find my friends".
            NavigationStack {
                FindFriendsView(dependencies: dependencies)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showFindFriends = false }.accessibilityIdentifier("onboarding.friends.done")
                        }
                    }
            }
        }
        .sheet(isPresented: $showEditor) {
            GoalEditorView(viewModel: GoalEditorViewModel(
                dependencies: dependencies,
                goal: viewModel.goal,
                category: viewModel.interests.first,
                newGoalID: viewModel.firstGoalID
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
    private var gardenZoom: CGFloat {
        let compact = verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
        let base: CGFloat = switch viewModel.scene {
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
                miloX: OnboardingArt.miloX(for: viewModel.scene),
                isWatering: viewModel.scene == .appleHealth || (viewModel.scene == .circles && viewModel.participation == .independently),
                isWide: viewModel.scene == .ready,
                zoom: gardenZoom,
                // Room above for Milo's bubble.
                headroom: viewModel.line.isEmpty ? 8 : 58,
                featuresMilo: viewModel.scene == .ready
            )
            .miloFlourish(viewModel.flourish?.value, trigger: viewModel.flourish?.count ?? 0)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { proxy in
                // The soil sits near the bottom of the band.
                let frame = proxy.frame(in: .global)
                return (frame.minY + frame.height * 0.86).rounded()
            } action: { groundY = $0 }
            if !viewModel.line.isEmpty {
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
        case .circles, .participation: CirclesScene(viewModel: viewModel)
        case .friends: FriendsScene(viewModel: viewModel)
        case .habit: EmptyView()
        case .ready: ReadyScene(viewModel: viewModel)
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
            || (viewModel.scene == .friends && viewModel.canFindFriends)
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.errorMessage {
                NoticeBanner(message, kind: .error)
            }
            if viewModel.scene == .friends, viewModel.canFindFriends {
                Button("Find my friends") { showFindFriends = true }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("onboarding.friends.find")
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
            .accessibilityIdentifier(viewModel.isChoosingCommitment ? "onboarding.goal.accept" : "onboarding.continue")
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
    @ViewBuilder let content: Content
    @Environment(\.colors) private var colors

    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        ScrollView {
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
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

#if os(iOS)
    #Preview("Onboarding") {
        OnboardingFlowView(session: SessionController(dependencies: .preview), dependencies: .preview).theme(.matcha)
    }
#endif
