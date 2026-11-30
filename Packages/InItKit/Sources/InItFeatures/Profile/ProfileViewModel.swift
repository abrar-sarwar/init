import Foundation
import InItCore
import Observation

@MainActor
@Observable
public final class ProfileViewModel {
    public struct Content: Sendable, Hashable {
        public let profile: UserProfile
        public let goalCount: Int
        public let circleCount: Int
        public let checkInCount: Int
        public let authState: AuthState
    }

    public private(set) var state: LoadState<Content> = .idle
    public let buildInfo: BuildInfo
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        buildInfo = dependencies.buildInfo
    }

    public func load() async {
        if case .loading = state {
            return
        }
        state = .loading
        do {
            let profile = try await dependencies.profiles.profile(for: dependencies.currentUserID)
            let goals = try await dependencies.goals.goals(ownedBy: dependencies.currentUserID)
            let circles = try await dependencies.circles.circles(containing: dependencies.currentUserID)
            let auth = await dependencies.auth.currentState()
            var checkIns = 0
            for goal in goals {
                await checkIns += (try? dependencies.goals.entries(for: goal.id).count) ?? 0
            }
            state = .loaded(Content(
                profile: profile,
                goalCount: goals.count,
                circleCount: circles.count,
                checkInCount: checkIns,
                authState: auth
            ))
        } catch {
            state = .failed(message: String(describing: error))
        }
    }

    public static func authDescription(_ state: AuthState) -> String {
        switch state {
        case .offline: "Offline (fixtures)"
        case .signedOut: "Signed out"
        case .signedIn: "Signed in"
        }
    }
}
