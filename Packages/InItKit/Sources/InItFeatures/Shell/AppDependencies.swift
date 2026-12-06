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
    /// Help page and problem-report address (build configuration). `nil` hides the row.
    public let supportURL: URL?
    public let supportEmail: String?

    var showsDeveloperTools: Bool {
        #if DEBUG
            isDevelopment
        #else
            false
        #endif
    }

    public init(
        environmentName: String,
        isDevelopment: Bool,
        version: String,
        build: String,
        backendDescription: String,
        supportURL: URL? = nil,
        supportEmail: String? = nil
    ) {
        self.supportURL = supportURL
        self.supportEmail = supportEmail
        self.environmentName = environmentName
        self.isDevelopment = isDevelopment
        self.version = version
        self.build = build
        self.backendDescription = backendDescription
    }
}

/// Everything the presentation layer needs, behind protocols. Assembled by `InItComposition`.
///
/// A copy-on-write handle (one pointer) to `AppDependencyValues`: read and set any field as before
/// (`dependencies.goals`, `deps.goals = …`); copies stay independent. It is a handle because nearly every view stores
/// it, often several times over in one `body`: as a 3 KB value it overflowed the iPhone's 1 MB main-thread stack
/// while SwiftUI updated the view graph (build 447/448, Today and Profile).
@dynamicMemberLookup
public struct AppDependencies: Sendable {
    private final class Box: @unchecked Sendable {
        // Only mutated when uniquely referenced (see the setter), like the standard library's own collections.
        var values: AppDependencyValues
        init(_ values: AppDependencyValues) {
            self.values = values
        }
    }

    private var box: Box

    public init(_ values: AppDependencyValues) {
        box = Box(values)
    }

    /// The fields, as a plain value.
    public var values: AppDependencyValues {
        box.values
    }

    public subscript<T>(dynamicMember keyPath: KeyPath<AppDependencyValues, T>) -> T {
        box.values[keyPath: keyPath]
    }

    public subscript<T>(dynamicMember keyPath: WritableKeyPath<AppDependencyValues, T>) -> T {
        get { box.values[keyPath: keyPath] }
        set {
            if !isKnownUniquelyReferenced(&box) {
                box = Box(box.values)
            }
            box.values[keyPath: keyPath] = newValue
        }
    }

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
        sponsoredChallenges: (any SponsoredChallengeRepository)? = nil,
        circleManager: (any CircleManaging)? = nil,
        goalMaintenance: (any EntryDeleting & ArchivedGoalsProviding)? = nil,
        messages: (any MessageRepository)? = nil
    ) {
        self.init(AppDependencyValues(
            currentUserID: currentUserID, goals: goals, circles: circles, profiles: profiles, auth: auth, milo: milo,
            dateProvider: dateProvider, engine: engine, buildInfo: buildInfo, media: media, videos: videos,
            sponsoredChallenges: sponsoredChallenges, circleManager: circleManager, goalMaintenance: goalMaintenance,
            messages: messages
        ))
    }

    /// ⚠️ Fixture-backed dependencies for previews and tests. Time is frozen at the fixture reference date.
    public static var preview: AppDependencies {
        var deps = AppDependencies(
            currentUserID: DevelopmentFixtures.currentUserID,
            goals: InMemoryGoalRepository(
                goals: DevelopmentFixtures.goals + DevelopmentFixtures.sampleGoals + DevelopmentFixtures.challengeSampleGoals,
                entries: DevelopmentFixtures.entries + DevelopmentFixtures.challengeSampleEntries(now: DevelopmentFixtures.referenceDate)
            ),
            circles: InMemoryCircleRepository(
                memberships: [DevelopmentFixtures.currentUserID: DevelopmentFixtures.memberCircles],
                discoverable: DevelopmentFixtures.discoverableCircles
            ),
            profiles: InMemoryProfileRepository(profiles: [DevelopmentFixtures.currentProfile] + DevelopmentFixtures.sampleProfiles),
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
        deps.challenges = ChallengeLedger(
            seed: DevelopmentFixtures.sampleChallengeBook(now: DevelopmentFixtures.referenceDate),
            access: DevelopmentFixtures.fixtureChallengeAccess
        )
        deps.groupCommitments = InMemoryGroupCommitmentRepository(
            seed: DevelopmentFixtures.sampleGroupCommitmentBook, environment: DevelopmentFixtures.commitmentEnvironment
        )
        deps.circleActivity = InMemoryCircleActivityRepository(
            seed: DevelopmentFixtures.sampleCircleActivityBook, environment: DevelopmentFixtures.activityEnvironment
        )
        deps.circleAchievements = InMemoryCircleAchievementRepository(
            seed: [DevelopmentFixtures.sampleCircleAchievementState()],
            environment: CircleAchievementEnvironment(
                circles: { _ in DevelopmentFixtures.memberCircles.map(\.id) }, role: { _, _ in .owner },
                now: { DevelopmentFixtures.referenceDate }
            )
        )
        return deps
    }
}

/// The fields behind `AppDependencies`.
public struct AppDependencyValues: Sendable {
    public var currentUserID: UserID
    /// Whether this device's reward inventory is known to be complete for a person this session (see `RewardInventoryTrust`).
    public var rewardInventoryTrust = RewardInventoryTrust()
    /// True when circles live on the server (two accounts can share one); false when they are on this device only.
    public var circlesSyncedWithServer = false
    public var goals: any GoalRepository
    public var circles: any CircleRepository
    public var profiles: any ProfileRepository
    public var auth: any AuthRepository
    /// Sign-in by SMS code. `nil` where there is no sign-in service to send one (local development).
    public var phoneAuth: (any PhoneAuthenticating)?
    /// Forgotten-password codes by email. `nil` when the backend can't send them (no backend configured).
    public var passwordRecovery: (any PasswordRecovering)?
    /// The owner-only server copy of goals and check-ins. `nil` when not configured (`SUPABASE_GOAL_SYNC`).
    public var goalSync: GoalSyncEngine?
    /// Confirms a new email account with its emailed code. `nil` without a backend.
    public var signUpConfirmation: (any SignUpConfirming)?
    /// Beta feedback (Profile → Send feedback). `nil` when not configured (`SUPABASE_BETA_REPORTS`).
    public var feedback: (any FeedbackSubmitting)?
    /// Crash, hang and handled-error reports. Queued on the device; sent only when beta reports are configured.
    public var diagnostics: DiagnosticsReporter?
    public var milo: any MiloGuidanceProviding
    public var dateProvider: any DateProviding
    public var engine: ProgressionEngine
    public var buildInfo: BuildInfo
    public var media: any MediaRepository
    /// Where a person's own photo and banner go so other people can see them (the `profile-media` bucket). `nil` keeps
    /// pictures on this device only (no sync, previews).
    public var profileMediaUploads: (any ProfileMediaUploading)?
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
    /// InIt AI (the authenticated gateway, or the development mock). `nil` = AI is off in this build.
    public var ai: AIServices?
    /// Milo's saved conversations, on this device per account (with or without AI). `nil` = not kept.
    public var miloConversations: (any MiloConversationStore)?
    /// Milo's development tools (sample history). Off in every build friends get (`AppConfiguration.aiDevTools`).
    public var miloDeveloperTools = false

    /// Milo for the signed-in person: InIt AI when this build has it, built-in rules underneath and otherwise.
    /// Views and view models use this; which gateway sits behind it is decided only in `AppContainer`.
    public var conversationalMilo: any MiloModelProvider {
        ai?.miloProvider(for: currentUserID, fallback: miloProvider) ?? miloProvider
    }

    /// Circle conversations. `nil` where messaging isn't available.
    public var messages: (any MessageRepository)?
    public var friends: (any FriendRepository)?
    /// What an accepted friend's profile shows beyond their name: shared circles, challenges, mutual friends, the
    /// achievements and goals they share. `nil` without friends.
    public var friendProfileDetails: (any FriendProfileDetailsRepository)?
    /// Matching contacts against accounts that chose to be found. `nil` without the backend.
    public var contactMatcher: (any ContactMatching)?
    /// Challenges with friends, kept on the server. `nil` without the backend.
    public var groupChallenges: (any GroupChallengeRepository)?
    /// One-to-one messages between friends. `nil` without the backend.
    public var directMessages: (any DirectMessageRepository)?
    /// Group commitments: together, side by side, competitive (ADR 0017). On the device alone when there is no backend.
    public var groupCommitments: any GroupCommitmentRepository = InMemoryGroupCommitmentRepository()
    /// Which of the person's own tracking sources feeds each group commitment on this device (`nil`: by hand).
    /// Device-local and never uploaded; the server only sees derived daily contributions.
    public var groupTrackingLinks: any GroupCommitmentTrackingLinking = InMemoryGroupCommitmentTrackingLinks()
    /// Circle activity: events, reactions, encouragement, notification preferences, unread counts.
    public var circleActivity: any CircleActivityRepository = InMemoryCircleActivityRepository()
    /// The device's address book. `nil` where Contacts isn't available.
    public var contactBook: (any ContactBookReading)?
    /// Shared focus rooms. Solo-only on the device; friends, circle and invited rooms need the backend.
    public var focusRooms: any FocusRoomRepository = FocusLedger { _, _ in FocusLedger.Access(
        isFriend: false,
        isCircleMember: false,
        isBlocked: false
    ) }
    /// Full circle lifecycle (create, join, roles). `nil` when the backing store can't manage circles.
    public var circleManager: (any CircleManaging)?
    /// Owner-side goal maintenance (delete an entry, list archived goals).
    public var goalMaintenance: (any EntryDeleting & ArchivedGoalsProviding)?
    /// Earned achievements and the cosmetics they unlock.
    public var achievements: any AchievementRepository = InMemoryAchievementRepository()
    /// The achievement engine's state: events seen, unlocks, what waits to be celebrated, what waits to sync.
    public var achievementLedger: any AchievementLedgerStore = InMemoryAchievementLedgerStore()
    /// Sends unlock ids (never events or health values) to the server and reads them back. `nil` without the backend.
    public var achievementSync: (any AchievementRemoteSyncing)?
    /// What circles have earned together (ADR 0023): decided on the server from the circle's own commitments, cached for offline.
    /// When each circle was last asked about (memory only), so evaluations are spent where something happened.
    public var circleEvaluations = CircleEvaluationLedger()
    public var circleAchievements: any CircleAchievementRepository = InMemoryCircleAchievementRepository()
    /// Which circle unlocks this person has been shown, so each is celebrated once.
    public var circleCelebrations: any CircleCelebrationStoring = InMemoryCircleCelebrationStore()
    /// What the person owns from the reward system (achievements, consistency, growth, seasons). Local.
    public var rewardInventory: any RewardInventoryStore = InMemoryRewardInventoryStore()
    /// Confirms achievement-sourced rewards against the server's own records. `nil` without the backend.
    public var rewardRemote: (any RewardRemoteSyncing)?
    /// Every reward there is.
    public var rewardCatalog: RewardCatalog = .standard
    /// Milo's reactions to things that really happened, waiting to be spoken. In memory.
    public var miloReactions = MiloReactionFeed()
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
    /// The device-local stores to clear on sign-out (Health and location data) and on account deletion (everything).
    public var dataWipers = LocalDataWipers()
    /// Marks a deletion as started (before the server is asked), so a deletion whose answer was lost is still finished.
    public var deletionMarker: any AccountDeletionMarking = InMemoryAccountDeletionMarker()
    /// Which outfit each kind of goal counts toward.
    public var costumes: CostumeTrackCatalog = .standard
    /// Wrapped: device-local sharing preferences and the optional "your week is ready" notification (ADR 0019).
    public var wrapped = WrappedServices()
    /// The focus session in progress on this device, saved so it survives a force quit.
    public var focusSessionStore: any ActiveFocusSessionStoring = InMemoryActiveFocusSessionStore()
    /// Finished focus sessions, per account, for stats, rewards and Wrapped.
    public var focusHistory: any FocusHistoryStoring = InMemoryFocusHistory()
    /// The steady-plus-wall clock focus timers read. Tests and previews swap it.
    public var focusTime: any FocusTimeSource = SystemFocusTimeSource()
    /// Break and session-end notifications for focus. `nil` where they can't be delivered.
    public var focusNotifier: (any FocusNotifying)?
    /// Each account's notification history, delivery log and preferences on this device.
    public var notificationBook: any NotificationBookStoring = InMemoryNotificationBookStore()
    /// The server's notification history, preferences and push tokens. `nil` without the backend.
    public var notificationRemote: (any NotificationRemoteServicing)?
    /// Advisory personalisation for notifications that can wait. On-device rules unless a server-mediated provider is
    /// wired; `NotificationPolicy` decides either way.
    public var notificationIntelligence: any NotificationIntelligenceProviding = RuleBasedNotificationIntelligence()
    /// System notification permission and push registration. `nil` where there is none (macOS package builds, UI tests).
    public var systemNotifications: (any SystemNotificationControlling)?
    /// Goals people have chosen to make discoverable, as derived signals only. In memory unless a backend is wired.
    public var goalDiscovery: any GoalDiscoveryRepository = EmptyGoalDiscovery()
    /// Matches dismissed, and who the person has engaged with, for ranking.
    public var matchDismissals: any MatchDismissalStore = EphemeralMatchDismissals()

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
        sponsoredChallenges: (any SponsoredChallengeRepository)? = nil,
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
        self.sponsoredChallenges = sponsoredChallenges
        self.circleManager = circleManager
        self.goalMaintenance = goalMaintenance
        self.messages = messages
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
