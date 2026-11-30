import InItCore
import InItDesignSystem
import SwiftUI

/// Decides what the user sees: splash → auth → onboarding → the app.
@MainActor
public struct RootView: View {
    @State private var session: SessionController
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(dependencies: AppDependencies) {
        _session = State(initialValue: SessionController(dependencies: dependencies))
    }

    public var body: some View {
        Group {
            switch session.phase {
            case .loading:
                splash
            case .signedOut:
                AuthFlowView(session: session)
            case .onboarding:
                OnboardingFlowView(session: session, dependencies: session.scopedDependencies)
            case .ready, .offline:
                RootTabView(dependencies: session.scopedDependencies, session: session)
                    .id(session.phase.session?.userID)
            }
        }
        // No cross-fade between phases: an animated swap can drop a tap that lands mid-transition.
        .theme(Theme.builtIn(id: session.profile?.themeID))
        .task { await session.refresh() }
    }

    private var phaseKey: String {
        switch session.phase {
        case .loading: "loading"
        case .signedOut: "signedOut"
        case .onboarding: "onboarding"
        case .ready: "ready"
        case .offline: "offline"
        }
    }

    private var splash: some View {
        ZStack {
            colors.background.ignoresSafeArea()
            VStack(spacing: Spacing.lg) {
                MiloAvatarView(expression: .happy, size: 96)
                Wordmark(size: 36)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.splash")
    }
}
