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

    var showsDeveloperTools: Bool {
        #if DEBUG
            isDevelopment
        #else
            false
        #endif
    }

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
    /// Device step counts for step goals made before a tracking source could be chosen. `nil` where unsupported.
    public var activity: (any ActivityTrackingProviding)?
    /// Short clips linked to journeys. `nil` where unavailable.
    public var videos: (any VideoRepository)?
    /// Opt-in challenges with a disclosed sponsor or reward. `nil` where unavailable.
    public var sponsoredChallenges: (any SponsoredChallengeRepository)?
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
    /// Earned achievements and the cosmetics they unlock.
    public var achievements: any AchievementRepository = InMemoryAchievementRepository()
    /// Automatic tracking: providers, device-local store, place search.
    public var tracking = TrackingServices(sampleProvider: SampleHealthTrackingProvider(), places: FixturePlaceSearch())
    /// Challenges, participation and saved rankings.
    public var challenges: any ChallengeRepository = ChallengeLedger(access: DevelopmentFixtures.fixtureChallengeAccess)
    /// Everything Milo can wear.
    public var cosmetics: CosmeticCatalog = .standard
    /// Unfinished onboarding answers, so an interrupted onboarding resumes where it stopped.
    public var onboardingDrafts: any OnboardingDraftStoring = InMemoryOnboardingDraftStore()
    /// Who has blocked whom. Applied wherever one person's Milo or progress is shown to another.
    public var blocks: any BlockRepository = InMemoryBlockRepository()
    /// Shared circle goals, the commitments members linked to them, and each circle's garden.
    public var collective: any CollectiveRepository = InMemoryCollectiveRepository()
    /// Optional, private meal records and targets. Device-local.
    public var nutrition: any NutritionRepository = InMemoryNutritionRepository()
    /// Dietary records from Apple Health, behind their own permission. `nil` where Health can't supply them.
    public var nutritionHealth: (any NutritionHealthReading)?
    /// Each account's Today dashboard arrangement.
    public var dashboards: any DashboardStoring = InMemoryDashboardStore()
    /// That a goal's target was reached in a period: one record per goal and period, written once.
    public var completions: any CompletionRepository = InMemoryCompletionRepository()
    /// Goal reminders on this device. `nil` where they can't be delivered.
    public var reminders: (any ReminderScheduling)?
    /// Private body measurements, the optional health profile and weight plans. Device-local.
    public var healthRecords: any HealthRecordsRepository = InMemoryHealthRecordsRepository()
    /// Weight and height from Apple Health, behind their own permission. `nil` where Health can't supply them.
    public var bodyMeasurements: (any BodyMeasurementReading)?
    /// Consistency days credited toward Milo's outfits, and the outfits earned.
    public var rewards: any RewardRepository = InMemoryRewardRepository()
    /// Which outfit each kind of goal counts toward.
    public var costumes: CostumeTrackCatalog = .standard
