import Foundation
import InItCore
import InItFixtures
import SwiftUI

/// Facts about the running build that are safe to show in the UI.
public struct BuildInfo: Sendable, Hashable {
    public let environmentName: String
    public let isDevelopment: Bool
    public let version: String
    public let build: String
    /// Human-readable description of the backend, e.g. "Offline fixtures" or a Supabase host.
    public let backendDescription: String

    public init(environmentName: String, isDevelopment: Bool, version: String, build: String, backendDescription: String) {
        self.environmentName = environmentName
        self.isDevelopment = isDevelopment
        self.version = version
        self.build = build
        self.backendDescription = backendDescription
    }
}

/// Everything the presentation layer needs, behind protocols. Assembled by `InItComposition`.
public struct AppDependencies: Sendable {
    public var currentUserID: UserID
    public var goals: any GoalRepository
    public var circles: any CircleRepository
    public var profiles: any ProfileRepository
    public var auth: any AuthRepository
    public var milo: any MiloGuidanceProviding
    public var dateProvider: any DateProviding
    public var engine: ProgressionEngine
    public var buildInfo: BuildInfo
    public var media: any MediaRepository
    /// Optional device step counts (Apple Health). `nil` where unsupported.
    public var activity: (any ActivityTrackingProviding)?
    /// Short clips linked to journeys. `nil` where unavailable.
    public var videos: (any VideoRepository)?
    /// Optional sponsored and community challenges. `nil` where unavailable.
    public var challenges: (any ChallengeRepository)?
    /// Native identity providers offered on the welcome screen, in display order.
    public var identityProviders: [any FederatedSignInProviding] = []
    /// Milo's conversational brain. Offline rule-based by default; replaceable with a server-mediated model.
    public var miloProvider: any MiloModelProvider = RuleBasedMiloProvider()
    /// Circle conversations. `nil` where messaging isn't available.
    public var messages: (any MessageRepository)?
    /// Full circle lifecycle (create, join, roles). `nil` when the backing store can't manage circles.
    public var circleManager: (any CircleManaging)?
    /// Owner-side goal maintenance (delete an entry, list archived goals).
    public var goalMaintenance: (any EntryDeleting & ArchivedGoalsProviding)?

    public init(
        currentUserID: UserID,
        goals: any GoalRepository,
        circles: any CircleRepository,
        profiles: any ProfileRepository,
        auth: any AuthRepository,
        milo: any MiloGuidanceProviding,
        dateProvider: any DateProviding = SystemDateProvider(),
        engine: ProgressionEngine = ProgressionEngine(),
        buildInfo: BuildInfo,
        media: any MediaRepository = InMemoryMediaRepository(),
        videos: (any VideoRepository)? = nil,
        challenges: (any ChallengeRepository)? = nil,
        circleManager: (any CircleManaging)? = nil,
        goalMaintenance: (any EntryDeleting & ArchivedGoalsProviding)? = nil,
        messages: (any MessageRepository)? = nil
    ) {
        self.currentUserID = currentUserID
        self.goals = goals
        self.circles = circles
        self.profiles = profiles
        self.auth = auth
        self.milo = milo
        self.dateProvider = dateProvider
        self.engine = engine
        self.buildInfo = buildInfo
        self.media = media
        self.videos = videos
        self.challenges = challenges
        self.circleManager = circleManager
        self.goalMaintenance = goalMaintenance
        self.messages = messages
    }

    /// ⚠️ Fixture-backed dependencies for previews and tests. Time is frozen at the fixture reference date.
    public static var preview: AppDependencies {
        AppDependencies(
            currentUserID: DevelopmentFixtures.currentUserID,
            goals: InMemoryGoalRepository(goals: DevelopmentFixtures.goals, entries: DevelopmentFixtures.entries),
            circles: InMemoryCircleRepository(
                memberships: [DevelopmentFixtures.currentUserID: DevelopmentFixtures.memberCircles],
                discoverable: DevelopmentFixtures.discoverableCircles
            ),
            profiles: InMemoryProfileRepository(profiles: [DevelopmentFixtures.currentProfile]),
            auth: OfflineAuthRepository(),
            milo: FixtureMiloGuidance(),
            dateProvider: FixedDateProvider(DevelopmentFixtures.referenceDate),
            buildInfo: BuildInfo(
                environmentName: "preview",
                isDevelopment: true,
                version: "0.0.0",
                build: "0",
                backendDescription: "Offline fixtures"
            )
        )
    }
}

private struct DependenciesKey: EnvironmentKey {
    static let defaultValue: AppDependencies = .preview
}

public extension EnvironmentValues {
    var dependencies: AppDependencies {
        get { self[DependenciesKey.self] }
        set { self[DependenciesKey.self] = newValue }
    }
}
