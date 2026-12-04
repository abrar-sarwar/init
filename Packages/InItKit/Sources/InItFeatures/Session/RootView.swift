import InItCore
import InItDesignSystem
import SwiftUI

/// Decides what the user sees: splash → auth → onboarding → the app.
@MainActor
public struct RootView: View {
    @State private var session: SessionController
    @State private var tutorial: TutorialCoordinator?
    @State private var showsReveal = false
    private let progress = TutorialProgressStore()
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(dependencies: AppDependencies) {
        _session = State(initialValue: SessionController(dependencies: dependencies))
    }

    public var body: some View {
        #if DEBUG
            if ProcessInfo.processInfo.arguments
                .contains(where: { $0 == "--ui-test-ending-demo" || $0.hasPrefix("--ui-test-onboarding-scene=") }) {
                // Debug builds only: opens the ending directly (for profiling and frame measurement).
                EndingDemo()
            } else {
                content
            }
        #else
            content
        #endif
    }

    private var content: some View {
        #if DEBUG && canImport(UIKit)
            let _ = FrameProbe.startIfRequested()
        #endif
        return Group {
            switch session.phase {
            case .loading:
                splash
            case .signedOut:
                AuthFlowView(session: session)
            case .onboarding:
                OnboardingFlowView(session: session, dependencies: session.scopedDependencies, initialScene: .name)
                    // A different account starts its own onboarding, never another account's draft.
                    .id(session.phase.session?.userID)
            case .profileUnavailable:
                ProfileUnavailableView(session: session)
            case .ready, .offline:
                // Straight from onboarding, the app opens where the person said they want to start.
                RootTabView(
                    dependencies: session.scopedDependencies,
                    session: session,
                    initialTab: session.landingTab ?? .today,
                    tutorial: tutorial,
                    onReplayTutorial: replayTutorial
                )
                // Reloads Milo's look when the leaf goes on.
                .id("\(session.phase.session?.userID.description ?? "")-\(session.firstLeafRevision)")
                .revealCover(isPresented: $showsReveal) {
                    FirstLeafRevealView(session: session) { showsReveal = false }
                }
                .task(id: session.phase.session?.userID) { prepareTutorial() }
                .onChange(of: session.firstLeafPending) { _, pending in
                    if pending, !(tutorial?.isActive ?? false) {
                        showsReveal = true
                    }
                }
            }
        }
        // No cross-fade between phases: an animated swap can drop a tap that lands mid-transition.
        .theme(Theme.builtIn(id: session.profile?.themeID))
        .task { await session.refresh() }
    }

    /// Starts the tour for someone who has just finished onboarding (or is partway through it), and
    /// shows the leaf reveal on its own when the tour was seen or skipped earlier.
    private func prepareTutorial() {
        guard let userID = session.phase.session?.userID else { return }
        if progress.load(for: userID)?.isDue == true, tutorial == nil || tutorial?.isActive == false {
            beginTutorial(for: userID, resuming: true)
        } else if session.firstLeafPending {
            showsReveal = true
        }
    }

    private func beginTutorial(for userID: UserID, resuming: Bool) {
        let coordinator = TutorialCoordinator(userID: userID, store: progress)
        coordinator.onFinish = {
            // The tour ends in the reward, whether it was finished or skipped.
            if session.firstLeafPending {
                showsReveal = true
            }
        }
        tutorial = coordinator
        coordinator.start(resuming: resuming)
    }

    /// "Replay the tour" in Profile. Replaying never gives the leaf twice: claiming is idempotent.
    private func replayTutorial() {
        guard let userID = session.phase.session?.userID else { return }
        beginTutorial(for: userID, resuming: false)
    }

    private var splash: some View {
        ZStack {
            colors.background.ignoresSafeArea()
            // The app icon's mark, where the welcome picks it up and turns it into Milo.
            BrandMark(showsTile: false)
                .frame(width: BrandMark.introSide, height: BrandMark.introSide)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.splash")
    }
}

private extension View {
    /// Full screen on iPhone; a sheet where full-screen covers don't exist (the package's macOS build).
    func revealCover(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        #if os(iOS)
            fullScreenCover(isPresented: isPresented, content: content)
        #else
            sheet(isPresented: isPresented, content: content)
        #endif
    }
}

#if DEBUG
    /// The real ending on a disposable account, started at once. Debug builds only.
    private struct EndingDemo: View {
        @State private var preview: OnboardingPreview?
        @Environment(\.colors) private var colors

        var body: some View {
            Group {
                if let preview {
                    OnboardingFlowView(preview: preview)
                        .environment(\.dependencies, preview.dependencies)
                } else {
                    colors.background.ignoresSafeArea()
                }
            }
            .onAppear {
                #if canImport(UIKit)
                    FrameProbe.startIfRequested()
                #endif
            }
            .task {
                let named = ProcessInfo.processInfo.arguments
                    .first { $0.hasPrefix("--ui-test-onboarding-scene=") }
                    .map { String($0.dropFirst("--ui-test-onboarding-scene=".count)) }
                let scene = OnboardingScene.allCases.first { String(describing: $0) == named } ?? .ready
                let fresh = OnboardingPreview(scene: scene)
                await fresh.start()
                if let raw = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-test-participation=") })
                    .map({ String($0.dropFirst("--ui-test-participation=".count)) }),
                   let preference = ParticipationPreference(rawValue: raw) {
                    fresh.model.choose(preference)
                }
                preview = fresh
                // Measurement control: press the scene's button by itself after this many seconds, so a
                // hand-off (like "I'm ready" into the finale) can be measured exactly as a person sees it.
                if let delay = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-test-auto-advance=") })
                    .flatMap({ Double($0.dropFirst("--ui-test-auto-advance=".count)) }) {
                    try? await Task.sleep(for: .seconds(delay))
                    await fresh.model.advance()
                }
            }
        }
    }
#endif
