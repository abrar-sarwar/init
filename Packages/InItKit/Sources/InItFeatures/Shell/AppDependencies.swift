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
        media: any MediaRepository = InMemoryMediaRepository()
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
