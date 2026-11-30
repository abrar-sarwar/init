import InItCore
import InItDesignSystem
import SwiftUI

/// Onboarding as a short conversation with Milo, in eight scenes:
/// meet Milo → name → interests → first goal → personalise → circles → how to grow → ready.
///
/// The screen is three fixed bands (progress, Milo, the main button) around one scrolling area, so
/// nothing a scene contains can push the progress dots or the button off screen.
@MainActor
public struct OnboardingFlowView: View {
    @State private var viewModel: OnboardingViewModel
    private let dependencies: AppDependencies
    @State private var showEditor = false
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(session: SessionController, dependencies: AppDependencies) {
        _viewModel = State(initialValue: OnboardingViewModel(dependencies: dependencies, session: session))
        self.dependencies = dependencies
    }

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
            GoalEditorView(viewModel: GoalEditorViewModel(dependencies: dependencies, category: viewModel.interests.first)) { goal in
                viewModel.adopt(goal)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.onboarding")
    }

    // MARK: Bands

    private var header: some View {
        ZStack {
            StepDots(count: OnboardingScene.allCases.count, current: viewModel.scene.index)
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
        case .personalize: PersonalizeScene(viewModel: viewModel)
        case .circles: CirclesScene(viewModel: viewModel)
        case .participation: ParticipationScene(viewModel: viewModel)
        case .ready: ReadyScene(viewModel: viewModel)
        }
    }

    /// Skipping the first goal is allowed, and looks like the quieter choice it is.
    private var isSkipping: Bool {
        viewModel.scene == .firstGoal && viewModel.goal == nil && !viewModel.isChoosingCommitment
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.errorMessage {
                NoticeBanner(message, kind: .error)
            }
            Button {
                Task {
                    await viewModel.advance()
                }
            } label: {
                HStack(spacing: Spacing.sm) {
                    if viewModel.isWorking {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text(viewModel.continueTitle)
                }
            }
            .buttonStyle(.inIt(isSkipping ? .tertiary : .primary, fullWidth: true))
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
        .animation(.easeOut(duration: 0.18), value: viewModel.line)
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
