import InItCore
import InItDesignSystem
import SwiftUI

/// Onboarding as a conversation with Milo, connected by a growing pea vine.
///
/// The screen is three fixed bands (progress, Milo, the main button) around one scrolling area, so
/// nothing a scene contains can push the progress dots or the button off screen.
@MainActor
public struct OnboardingFlowView: View {
    @State private var viewModel: OnboardingViewModel
    private let dependencies: AppDependencies
    #if DEBUG
        private var previewHealth: PreviewHealthState?
    #endif
    @State private var showEditor = false
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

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
                stage
                    .id(viewModel.scene)
                    .transition(.opacity)
                footer
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(colors.background.ignoresSafeArea())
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
        ZStack {
            OnboardingVine(scene: viewModel.scene, interests: viewModel.interests, hasGoal: viewModel.goal != nil)
                .padding(.leading, Size.minimumTouchTarget)
            HStack {
                if viewModel.canGoBack {
                    Button { viewModel.back() } label: {
                        Image(systemName: "chevron.left").font(.body.weight(.bold))
                            .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(colors.textSecondary)
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("onboarding.back")
                }
                Spacer()
            }
        }
        .frame(height: Size.minimumTouchTarget)
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.xs)
    }

    @ViewBuilder private var stage: some View {
        switch viewModel.scene {
        case .meetMilo: MeetMiloScene(viewModel: viewModel)
        case .name: NameScene(viewModel: viewModel)
        case .interests: InterestsScene(viewModel: viewModel)
        case .firstGoal: FirstGoalScene(viewModel: viewModel) { showEditor = true }
        case .appleHealth: healthScene
        case .circles: CirclesScene(viewModel: viewModel)
        case .participation: ParticipationScene(viewModel: viewModel)
        case .ready: ReadyScene(viewModel: viewModel)
        }
    }

    /// Connect Apple Health. Shown to everyone after their first commitment, whatever it was: the
    /// screen stays up when Health can't be used and says so, and "Maybe later" always moves on.
    private var healthScene: some View {
        PromptScene(viewModel: viewModel) {
            Text("Less tracking. More growing.")
                .font(Typography.display).foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(
                "Apple Health can help you keep up with activity and sleep. You choose what to share, and manual check-ins are always available."
            )
            .font(Typography.body).foregroundStyle(colors.textSecondary)
            if let notice = viewModel.healthNotice {
                NoticeBanner(notice)
                    .accessibilityIdentifier("onboarding.health.unavailable")
            }
            FlowLayout(spacing: Spacing.sm) {
                ForEach(viewModel.healthCategories) { source in
                    Chip(healthCategoryTitle(source), systemImage: source.symbolName)
                        .accessibilityIdentifier("onboarding.health.category.\(source.id.rawValue)")
                }
            }
            .opacity(viewModel.isAppleHealthUnavailable ? 0.55 : 1)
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
            if viewModel.canConnectAppleHealth, let source = viewModel.suggestedHealthSource {
                Toggle("Use \(source.title.lowercased()) for my private goal", isOn: $viewModel.useHealthForGoal)
                    .tint(colors.accentStrong)
                    .accessibilityIdentifier("onboarding.health.useForGoal")
            }
            if viewModel.canUseFocusTimer {
                Button("Use a focus timer instead") { Task { await viewModel.chooseFocusTimer() } }
                    .buttonStyle(.inItSecondary)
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
        isSkipping || (viewModel.scene == .appleHealth && !viewModel.isAppleHealthUnavailable)
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.errorMessage {
                NoticeBanner(message, kind: .error)
            }
            if viewModel.scene == .appleHealth {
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
                .disabled(viewModel.isWorking || !viewModel.canConnectAppleHealth)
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

/// Milo with his current line beside him: the top of every question scene.
struct MiloPrompt: View {
    let viewModel: OnboardingViewModel
    var size: CGFloat = Size.miloCompanion
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.xs) {
            MiloAvatarView(state: viewModel.animator.state, size: size)
                .miloFlourish(viewModel.flourish?.value, trigger: viewModel.flourish?.count ?? 0)
                .accessibilityHidden(true)
            SpeechBubble(viewModel.line, tail: .leading)
                .id(viewModel.line)
                .transition(.opacity)
                .accessibilityIdentifier("onboarding.milo.line")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.sm)
        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.line)
    }
}

/// A scene whose content scrolls under Milo's prompt.
struct PromptScene<Content: View>: View {
    let viewModel: OnboardingViewModel
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            MiloPrompt(viewModel: viewModel)
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    content
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// A scene that is mostly Milo: centred when it fits, scrolling when the text is large.
struct HeroScene<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    content
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

#if os(iOS)
    #Preview("Onboarding") {
        OnboardingFlowView(session: SessionController(dependencies: .preview), dependencies: .preview).theme(.matcha)
    }
#endif
