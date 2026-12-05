import Foundation
import InItConfiguration
import InItCore
import InItFeatures
import InItFixtures
import InItGoogleAuth
import InItPersistence
import InItSupabase
import InItTracking
import OSLog

/// Outcome of app bootstrap. Production builds that cannot load configuration must not run.
public enum BootstrapResult: Sendable {
    case ready(AppContainer)
    case failed(ConfigurationError)
}

/// The composition root: the one place that knows about concrete implementations.
public struct AppContainer: Sendable {
    public let configuration: AppConfiguration
    public let dependencies: AppDependencies
    /// Non-fatal problems found during bootstrap, surfaced in development builds.
    public let warnings: [String]

    private static let logger = Logger(subsystem: "com.initapp.ios", category: "bootstrap")

    // MARK: Bootstrap

    public static func bootstrap(bundle: Bundle = .main) -> BootstrapResult {
        bootstrap(loader: ConfigurationLoader(bundle: bundle))
    }

    /// Testable entry point.
    public static func bootstrap(values: [String: String], storeDirectory: URL? = nil) -> BootstrapResult {
        bootstrap(loader: ConfigurationLoader(values: values), storeDirectory: storeDirectory)
    }

    static func bootstrap(loader: ConfigurationLoader, storeDirectory: URL? = nil) -> BootstrapResult {
        do {
            var configuration = try loader.load()
            #if DEBUG
                // Automated tests must never touch a real backend, even when credentials are configured locally.
                if ProcessInfo.processInfo.arguments.contains("--ui-test-local-backend") {
                    configuration = AppConfiguration(
                        environment: configuration.environment,
                        supabase: nil,
                        google: nil,
                        aiMode: configuration.aiMode, // without a backend only the development mock stays on
                        appVersion: configuration.appVersion,
                        buildNumber: configuration.buildNumber
                    )
                }
            #endif
            return .ready(make(configuration: configuration, storeDirectory: storeDirectory))
        } catch let error as ConfigurationError {
            logger.error("Configuration failed: \(error.description, privacy: .public)")
            switch error {
            case .privilegedKeyDetected, .productionRequiresBackend, .invalidEnvironment, .developmentBuildArchived:
                return .failed(error)
            case .missingKey, .invalidURL:
                #if DEBUG
                    let fallback = make(configuration: .offlineDevelopment, storeDirectory: storeDirectory)
                    return .ready(AppContainer(
                        configuration: fallback.configuration,
                        dependencies: fallback.dependencies,
                        warnings: [error.description]
                    ))
                #else
                    return .failed(error)
                #endif
            }
        } catch {
            return .failed(.missingKey(ConfigurationKey.environment))
        }
    }

    // MARK: Assembly

    /// Circle achievements. With a backend the server decides and this device caches the last answer (so the gallery works
    /// offline); without one the same rules run here over the local circles and commitments.
    private static func makeCircleAchievements(
        remote: (any CircleAchievementRepository)?,
        store: LocalStore,
        circles: any CircleManaging,
        blocks: any BlockRepository,
        commitments: any GroupCommitmentRepository,
        activity: any CircleActivityRepository,
        cache: LocalCircleAchievementCache,
        isDevelopment: Bool
    ) -> (repository: any CircleAchievementRepository, local: InMemoryCircleAchievementRepository?) {
        if let remote {
            return (CachedCircleAchievementRepository(live: remote, cache: cache), nil)
        }
        let local = InMemoryCircleAchievementRepository(
            seed: isDevelopment ? [DevelopmentFixtures.sampleCircleAchievementState()] : [],
            environment: CircleAchievementEnvironment(
                circles: { user in await ((try? circles.circles(containing: user)) ?? []).map(\.id) },
                role: { user, circleID in
                    if case let .member(role) = await circles.membership(of: user, in: circleID) {
                        return role
                    }
                    return nil
                },
                snapshots: { circleID, viewer in
                    var result: [CommitmentSnapshot] = []
                    for item in await ((try? commitments.commitments(viewer: viewer, circleID: circleID)) ?? []) {
                        if let snapshot = try? await commitments.snapshot(item.id, viewer: viewer) {
                            result.append(snapshot)
                        }
                    }
                    return result
                },
                hidden: { await blocks.hidden(from: $0) },
                setPodDecoration: { circleID, decoration in
                    guard var circle = try? await circles.circle(id: circleID) else { return }
                    circle.podDecorationID = decoration
                    try? await circles.update(circle, by: circle.ownerID)
                },
                publish: { event, viewer in _ = try? await activity.publish(event, viewer: viewer) }
            ),
            load: { await store.load(InMemoryCircleAchievementRepository.Book.self, key: "circle-achievements") },
            save: { await store.save($0, key: "circle-achievements") }
        )
        return (local, local)
    }

    /// The shared local worlds: removed as a whole when an account is deleted, with their in-memory copies, because they
    /// can't be split per account on this device (see `LocalDataRegistry`).
    private static func sharedWorldWipers(
        store: LocalStore,
        circles: LocalCircleRepository,
        messages: LocalMessageRepository,
        blocks: LocalBlockRepository,
        challenges: ChallengeLedger,
        sponsored: LocalSponsoredChallengeRepository,
        collective: LocalCollectiveRepository,
        focus: FocusLedger,
        commitments: InMemoryGroupCommitmentRepository,
        activity: InMemoryCircleActivityRepository,
        circleAchievements: InMemoryCircleAchievementRepository?,
        videos: LocalVideoRepository,
        completions: LocalCompletionRepository
    ) -> [any LocalDataWiping] {
        [
            LocalStoreKeyWiper(store: store, keys: { _ in ["completions"] }, discard: { await completions.discardCache() }),
            LocalStoreKeyWiper(store: store, keys: { _ in ["circles"] }, discard: { await circles.discardCache() }),
            LocalStoreKeyWiper(
                store: store, keys: { _ in ["messages"] }, prefixes: { ["inbox-\($0.description)-"] },
                discard: { await messages.discardCache() }
            ),
            LocalStoreKeyWiper(store: store, keys: { _ in ["blocks"] }, discard: { await blocks.discardCache() }),
            LocalStoreKeyWiper(store: store, keys: { _ in ["challenges"] }, discard: { await challenges.discardCache() }),
            LocalStoreKeyWiper(store: store, keys: { _ in ["sponsored-challenges"] }, discard: { await sponsored.discardCache() }),
            LocalStoreKeyWiper(store: store, keys: { _ in ["collective"] }, discard: { await collective.discardCache() }),
            LocalStoreKeyWiper(store: store, keys: { _ in ["focus-rooms"] }, discard: { await focus.discardCache() }),
            LocalStoreKeyWiper(store: store, keys: { _ in ["group-commitments"] }, discard: { await commitments.discardCache() }),
            LocalStoreKeyWiper(store: store, keys: { _ in ["circle-activity"] }, discard: { await activity.discardCache() }),
            LocalStoreKeyWiper(
                store: store, keys: { _ in ["circle-achievements"] }, discard: { await circleAchievements?.discardCache() }
            ),
            LocalStoreKeyWiper(store: store, keys: { _ in ["videos"] }, discard: { await videos.discardCache() }),
        ]
    }

    public static func make(configuration: AppConfiguration, storeDirectory: URL? = nil) -> AppContainer {
        let isDevelopment = configuration.environment == .development
        // Sample people, circles, goals and Health readings only in a development build with no backend (previews,
        // UI tests, offline demos). A build signed in to a real project, like the friends beta, starts empty:
        // fake data must never mix with a real account's.
        let seedsSampleData = isDevelopment && !configuration.hasBackend

        // Features without a remote repository still use the local store.
        // Local repositories apply development seeds on first load.
        let store = LocalStore(directory: storeDirectory ?? LocalStore.defaultDirectory(namespace: configuration.environment.rawValue))
        let circles = LocalCircleRepository(
            store: store,
            seed: seedsSampleData ? (DevelopmentFixtures.discoverableCircles, DevelopmentFixtures.sampleMemberships) : nil
        )
        // Circle creation and joining publish achievement events through this wrapper (set up at the end).
        let achievementHook = AchievementPublishingHook()
        var localProfiles: LocalProfileRepository?
        let profiles: any ProfileRepository
        let ledgerStore = LocalAchievementLedgerStore(store: store)
        let inventoryStore = LocalRewardInventoryStore(store: store)
        // Shared with the dependencies below: whether this device's reward inventory is known to be complete this session.
        let inventoryTrust = RewardInventoryTrust()
        let goalChangeRelay = GoalChangeRelay()
        let goals = LocalGoalRepository(
            store: store,
            seed: seedsSampleData ? (
                DevelopmentFixtures.sampleGoals + DevelopmentFixtures.challengeSampleGoals,
                DevelopmentFixtures.sampleEntries(now: Date()) + DevelopmentFixtures.challengeSampleEntries(now: Date())
            ) : nil,
            changeObserver: { change in await goalChangeRelay.forward(change) }
        )

        // Sign-in uses Supabase Auth as soon as a backend is configured; otherwise local development accounts.
        let auth: any AuthRepository
        var friends: (any FriendRepository)?
        var friendProfileDetails: (any FriendProfileDetailsRepository)?
        var focusRooms: (any FocusRoomRepository)?
        var contactMatcher: (any ContactMatching)?
        var groupChallenges: (any GroupChallengeRepository)?
        var directMessages: (any DirectMessageRepository)?
        var groupCommitments: (any GroupCommitmentRepository)?
        var goalDiscovery: (any GoalDiscoveryRepository)?
        var circleActivity: (any CircleActivityRepository)?
        var circleRemote: SupabaseCircleRepository?
        let circleSnapshots = LocalCircleSnapshotStore(store: store)
        var achievementSync: (any AchievementRemoteSyncing)?
        var circleAchievementsRemote: (any CircleAchievementRepository)?
        var rewardRemote: (any RewardRemoteSyncing)?
        var notificationRemote: (any NotificationRemoteServicing)?
        let localBlocks = LocalBlockRepository(store: store)
        var profileMediaUploads: (any ProfileMediaUploading)?
        var blocks: any BlockRepository = localBlocks
        var phoneAuth: (any PhoneAuthenticating)?
        var passwordRecovery: (any PasswordRecovering)?
        var signUpConfirmation: (any SignUpConfirming)?
        var goalSync: GoalSyncEngine?
        var goalSyncRemote: SupabaseGoalBackup?
        let goalSyncOutbox = LocalGoalSyncOutboxStore(store: store)
        var betaReporting: SupabaseBetaReporting?
        let diagnosticsQueue = LocalDiagnosticsQueueStore(store: store)
        let backendDescription: String
        var aiServices: AIServices?
        // Milo's explicit preferences: on this device, per account, removed with the account.
        let miloPreferences = UserDefaultsMiloPreferenceStore()
        // Milo's conversations: on this device only, per account, protected file, never in backups.
        let miloConversations = LocalMiloConversationStore(store: store)
        if let supabase = configuration.supabase {
            let client = SupabaseClientFactory.makeClient(supabase)
            if configuration.aiMode == .gateway {
                // The app talks only to InIt's authenticated gateway; the provider and its key are server-side.
                aiServices = AIServices(
                    gateway: SupabaseAIGateway(client: client),
                    settings: SupabaseAISettingsStore(client: client, configuration: supabase),
                    memories: SupabaseMiloMemoryRepository(client: client, configuration: supabase),
                    label: "InIt AI",
                    isMock: false,
                    preferences: miloPreferences
                )
            }
            let supabaseAuth = SupabaseAuthRepository(client: client, configuration: supabase)
            auth = supabaseAuth
            if supabase.offersPhoneSignIn {
                phoneAuth = supabaseAuth
            }
            passwordRecovery = supabaseAuth
            signUpConfirmation = supabaseAuth
            if supabase.syncsGoals {
                goalSyncRemote = SupabaseGoalBackup(client: client, configuration: supabase)
            }
            if supabase.collectsBetaReports {
                betaReporting = SupabaseBetaReporting(client: client, configuration: supabase)
            }
            if supabase.syncsFriends {
                friends = SupabaseFriendRepository(client: client, configuration: supabase)
                // Needs migration 0035; the server answers only for an accepted friend, never across a block.
                friendProfileDetails = SupabaseFriendProfileDetailsRepository(client: client, configuration: supabase)
                focusRooms = SupabaseFocusRoomRepository(client: client, configuration: supabase)
                // With friends on the server, blocks have to be there too, where they're enforced.
                blocks = SupabaseBlockRepository(client: client, configuration: supabase, local: localBlocks)
                contactMatcher = SupabaseContactMatcher(client: client, configuration: supabase)
                groupChallenges = SupabaseGroupChallengeRepository(client: client, configuration: supabase)
                directMessages = SupabaseDirectMessageRepository(client: client, configuration: supabase)
                groupCommitments = SupabaseGroupCommitmentRepository(client: client, configuration: supabase)
                goalDiscovery = SupabaseGoalDiscoveryRepository(client: client, configuration: supabase)
                circleActivity = SupabaseCircleActivityRepository(client: client, configuration: supabase)
                // Needs migration 0029: circles, members, requests and invite codes live on the server so two accounts share
                // one. Circles this person made on this device before are uploaded once (same ids). Offline copy per account.
                circleRemote = SupabaseCircleRepository(
                    client: client, configuration: supabase, snapshots: circleSnapshots,
                    localCircles: { user in await ((try? circles.circles(containing: user)) ?? []).filter { $0.ownerID == user } }
                )
                // Needs migration 0017; gated with the other server-side social features.
                achievementSync = SupabaseAchievementRepository(client: client, configuration: supabase)
                // Needs migration 0023; the server decides every circle unlock, the device only reads (and caches) them.
                circleAchievementsRemote = SupabaseCircleAchievementRepository(client: client, configuration: supabase)
                // Needs migration 0018; confirms achievement-sourced rewards against the server's own records.
                rewardRemote = SupabaseRewardRepository(client: client, configuration: supabase)
                // Needs migration 0032: notification history, preferences and push tokens on the server.
                notificationRemote = SupabaseNotificationService(client: client, configuration: supabase)
            }
            if supabase.syncsProfiles {
                // A look worn on the server never shows a private, Health-derived piece; this device keeps the full one.
                profiles = ShareableLookProfileRepository(
                    wrapping: SupabaseProfileRepository(client: client, configuration: supabase),
                    sharedAchievements: { userID in
                        let ledger = await ledgerStore.ledger(for: userID)
                        return Set(ledger.unlocks.values.filter { $0.visibility != .privateOnly }.map(\.achievementID))
                    },
                    loadLocalLook: { await store.load(MiloAppearance.self, key: "milo-look-\($0.description)") },
                    saveLocalLook: { await store.save($1, key: "milo-look-\($0.description)", excludedFromBackup: true) },
                    // Frames and banners: only what is owned goes out, nothing from a private Health-derived achievement,
                    // and the owner's full choice stays on this device.
                    ownedRewardIDs: { await inventoryStore.inventory(for: $0).ownedRewardIDs },
                    loadLocalCosmetics: { await store.load(ProfileCosmetics.self, key: "profile-cosmetics-\($0.description)") },
                    saveLocalCosmetics: { await store.save($1, key: "profile-cosmetics-\($0.description)", excludedFromBackup: true) },
                    inventoryIsComplete: { inventoryTrust.isComplete(for: $0) },
                    // Photo and banner: a file on this device never goes to the server (ADR 0036); the owner's copy
                    // stays here, pointed back into the media folder if the app's container moved.
                    loadLocalPictures: { [mediaDirectory = store.mediaDirectory] in
                        guard var pictures = await store.load(LocalProfilePictures.self, key: "profile-pictures-\($0.description)") else {
                            return nil
                        }
                        pictures.avatarURL = MediaLocation.rebased(pictures.avatarURL, into: mediaDirectory)
                        pictures.bannerURL = MediaLocation.rebased(pictures.bannerURL, into: mediaDirectory)
                        return pictures
                    },
                    saveLocalPictures: { await store.save($1, key: "profile-pictures-\($0.description)", excludedFromBackup: true) }
                )
                if supabase.storesProfileMedia {
                    // Pictures other people can see (0034): uploaded to the owner's folder; the device file stays as
                    // the owner's cached copy.
                    profileMediaUploads = SupabaseProfileMediaStore(
                        client: client,
                        configuration: supabase,
                        loadLocalCopies: { await store.load([URL: URL].self, key: "profile-media-copies") ?? [:] },
                        saveLocalCopies: { await store.save($0, key: "profile-media-copies", excludedFromBackup: true) }
                    )
                }
                backendDescription = "Supabase auth and profiles · \(supabase.url.host() ?? "unknown host")"
            } else {
                // The project has not been given the profile-sync migration: signing in works, but
                // the server could not return a full profile or check a username. Profiles stay here.
                let local = LocalProfileRepository(store: store, seed: seedsSampleData ? DevelopmentFixtures.sampleProfiles : [])
                localProfiles = local
                profiles = local
                backendDescription = "Supabase auth · profiles on this device · \(supabase.url.host() ?? "unknown host")"
            }
        } else {
            auth = LocalAuthRepository(store: store)
            let local = LocalProfileRepository(store: store, seed: seedsSampleData ? DevelopmentFixtures.sampleProfiles : [])
            localProfiles = local
            profiles = local
            backendDescription = "Local development store"
        }

        // THE circle source for everything that reads circles or membership (messages, commitments, challenges, feed,
        // achievements, Wrapped, the screens): the server-backed repository when circles sync, else this device's.
        let remoteCircles = circleRemote
        let circleSource = remoteCircles.map(CircleSource.init) ?? CircleSource(circles)
        let sponsored = LocalSponsoredChallengeRepository(
            store: store,
            goals: goals,
            seed: seedsSampleData ? DevelopmentFixtures.sampleSponsoredChallenges(now: Date()) : []
        )
        let localMedia = LocalMediaRepository(store: store)
        let localVideos = LocalVideoRepository(store: store, seed: seedsSampleData ? DevelopmentFixtures.sampleClips(now: Date()) : [])
        let localMessages = LocalMessageRepository(
            store: store,
            membership: circleSource,
            seed: seedsSampleData ? DevelopmentFixtures.sampleMessages(now: Date()) : []
        )
        var wired = AppDependencies(
            currentUserID: DevelopmentFixtures.currentUserID,
            goals: goals,
            circles: AchievementCircleManager(circleSource, hook: achievementHook),
            profiles: profiles,
            auth: auth,
            milo: FixtureMiloGuidance(),
            buildInfo: BuildInfo(
                environmentName: configuration.environment.rawValue,
                isDevelopment: isDevelopment,
                version: configuration.appVersion,
                build: configuration.buildNumber,
                backendDescription: backendDescription,
                supportURL: configuration.support.url,
                supportEmail: configuration.support.email
            ),
            media: localMedia,
            videos: localVideos,
            sponsoredChallenges: sponsored,
            circleManager: AchievementCircleManager(circleSource, hook: achievementHook),
            goalMaintenance: goals,
            messages: localMessages
        )
        wired.rewardInventoryTrust = inventoryTrust
        if configuration.aiMode == .mock, isDevelopment {
            // Development only: deterministic answers on the device, no model, labelled as such in the app.
            aiServices = AIServices(
                gateway: MockAIGateway(),
                settings: InMemoryAISettingsStore(),
                memories: InMemoryMiloMemoryRepository(),
                label: "Development mock (no AI model)",
                isMock: true,
                preferences: miloPreferences
            )
        }
        wired.ai = aiServices
        wired.miloConversations = miloConversations
        wired.miloDeveloperTools = configuration.aiDevTools
        let checkIns = aiServices?.dailyCheckIn
        wired.circlesSyncedWithServer = remoteCircles != nil
        #if DEBUG
            // UI walkthroughs without a server: the sample people are already this account's friends.
            if friends == nil, ProcessInfo.processInfo.arguments.contains("--ui-test-sample-friends") {
                let people = DevelopmentFixtures.sampleFriendProfiles
                friends = InMemoryFriendRepository(people: people, blocks: localBlocks, friendsOfEveryone: Set(people.map(\.id)))
            }
        #endif
        wired.friends = friends
        // Without the backend, focus rooms live on this device and are solo: nobody else can be
        // shown as present, because nobody else's activity is known here.
        let localFocus = FocusLedger(
            access: { _, _ in FocusLedger.Access(isFriend: false, isCircleMember: false, isBlocked: false) },
            load: { await store.load(FocusBook.self, key: "focus-rooms") },
            save: { await store.save($0, key: "focus-rooms") }
        )
        wired.focusRooms = focusRooms ?? localFocus
        // The session in progress and the finished ones are kept per account, so a force quit loses nothing.
        wired.focusSessionStore = UserDefaultsActiveFocusSessionStore()
        wired.focusHistory = UserDefaultsFocusHistory()
        let earnedStore = LocalAchievementRepository(store: store)
        wired.achievements = earnedStore
        wired.achievementLedger = ledgerStore
        wired.achievementSync = achievementSync
        wired.rewardInventory = inventoryStore
        wired.rewardRemote = rewardRemote
        let notificationBook = LocalNotificationBookStore(store: store)
        wired.notificationBook = notificationBook
        wired.notificationRemote = notificationRemote
        let challengeLedger = ChallengeLedger(
            seed: seedsSampleData ? DevelopmentFixtures.sampleChallengeBook(now: Date()) : ChallengeBook(),
            access: ChallengeLedger.access(from: circleSource),
            load: {
                // Sponsored challenges used this file name first; let them carry their data over before it is reused.
                await sponsored.prepare()
                return await store.load(ChallengeBook.self, key: "challenges")
            },
            save: { await store.save($0, key: "challenges") }
        )
        wired.challenges = challengeLedger
        let trackingStore = LocalTrackingStore(store: store)
        wired.tracking = makeTracking(store: trackingStore, isDevelopment: seedsSampleData)
        let onboardingDrafts = LocalOnboardingDraftStore(store: store)
        wired.onboardingDrafts = onboardingDrafts
        wired.blocks = blocks
        wired.profileMediaUploads = profileMediaUploads
        wired.phoneAuth = phoneAuth
        wired.passwordRecovery = passwordRecovery
        let diagnostics = DiagnosticsReporter(
            uploader: betaReporting,
            queue: diagnosticsQueue,
            context: .current(appVersion: configuration.appVersion, build: configuration.buildNumber)
        )
        #if os(iOS) && canImport(MetricKit)
            MetricKitCollector.install(reporter: diagnostics)
        #endif
        if let goalSyncRemote {
            goalSync = GoalSyncEngine(
                remote: goalSyncRemote,
                local: goals,
                outboxStore: goalSyncOutbox,
                reportFailure: { label in await diagnostics.record(.error, area: "goal-sync", detail: label) }
            )
        }
        wired.goalSync = goalSync
        wired.signUpConfirmation = signUpConfirmation
        wired.diagnostics = diagnostics
        wired.feedback = betaReporting
        goalChangeRelay.connect(goalSync)
        wired.contactMatcher = contactMatcher
        wired.groupChallenges = groupChallenges
        wired.directMessages = directMessages
        // Without the backend, commitments and circle activity live on this device, among the people this device knows.
        let blockStore = blocks
        let profileStore = wired.profiles
        let commitmentWorld = CommitmentEnvironment(
            role: { user, circleID in
                if case let .member(role) = await circleSource.membership(of: user, in: circleID) {
                    return role
                }
                return nil
            },
            hidden: { await blockStore.hidden(from: $0) },
            name: { try? await profileStore.profile(for: $0).displayName },
            areFriends: { _, _ in false },
            now: { Date() },
            circleMembers: { await circleSource.members(of: $0) }
        )
        wired.goalDiscovery = goalDiscovery ?? EmptyGoalDiscovery()
        let localCommitments = InMemoryGroupCommitmentRepository(
            seed: seedsSampleData ? DevelopmentFixtures.sampleGroupCommitmentBook : GroupCommitmentBook(),
            environment: commitmentWorld,
            load: { await store.load(GroupCommitmentBook.self, key: "group-commitments") },
            save: { await store.save($0, key: "group-commitments") }
        )
        wired.groupCommitments = groupCommitments ?? localCommitments
        let localActivity = InMemoryCircleActivityRepository(
            seed: seedsSampleData ? DevelopmentFixtures.sampleCircleActivityBook : CircleActivityBook(),
            environment: ActivityEnvironment(
                isMember: { user, circleID in await circleSource.membership(of: user, in: circleID).isMember },
                circles: { user in await ((try? circleSource.circles(containing: user)) ?? []).map(\.id) },
                hidden: { await blockStore.hidden(from: $0) },
                name: { try? await profileStore.profile(for: $0).displayName },
                now: { Date() }
            ),
            load: { await store.load(CircleActivityBook.self, key: "circle-activity") },
            save: { await store.save($0, key: "circle-activity") }
        )
        wired.circleActivity = circleActivity ?? localActivity
        #if DEBUG
            // UI walkthroughs without a server: the sample friends' profiles, worked out from what this device holds.
            if friendProfileDetails == nil, let sampleFriends = friends,
               ProcessInfo.processInfo.arguments.contains("--ui-test-sample-friends") {
                let goalStore = goals
                friendProfileDetails = InMemoryFriendProfileDetailsRepository(world: FriendProfileWorld(
                    friends: FriendProfileWorld.friends(from: sampleFriends),
                    hidden: { await blockStore.hidden(from: $0) },
                    circles: { await (try? circleSource.circles(containing: $0)) ?? [] },
                    challenges: FriendProfileWorld.challenges(from: wired.groupCommitments),
                    goals: { await (try? goalStore.goals(ownedBy: $0)) ?? [] },
                    entries: { await (try? goalStore.entries(for: $0)) ?? [] },
                    unlocks: { DevelopmentFixtures.sampleFriendAchievements[$0] ?? [] }
                ))
            }
        #endif
        wired.friendProfileDetails = friendProfileDetails
        // Kept, not created inline: both are wiped with the rest of the account's data.
        let circleCelebrations = LocalCircleCelebrationStore(store: store)
        wired.circleCelebrations = circleCelebrations
        let circleAchievementCache = LocalCircleAchievementCache(store: store)
        let circleAchievementWiring = makeCircleAchievements(
            remote: circleAchievementsRemote, store: store, circles: circleSource, blocks: blockStore,
            commitments: wired.groupCommitments, activity: wired.circleActivity, cache: circleAchievementCache,
            isDevelopment: seedsSampleData
        )
        wired.circleAchievements = circleAchievementWiring.repository
        let localCircleAchievements = circleAchievementWiring.local
        #if canImport(Contacts) && os(iOS)
            if !ProcessInfo.processInfo.arguments.contains("--ui-test-local-backend") {
                wired.contactBook = DeviceContactBook()
            }
        #endif
        let localCollective = LocalCollectiveRepository(
            store: store,
            seed: seedsSampleData ? DevelopmentFixtures.sampleCollectiveBook(now: Date()) : nil
        )
        wired.collective = localCollective
        let nutritionStore = LocalNutritionRepository(store: store)
        let dashboardStore = LocalDashboardStore(store: store)
        wired.nutrition = nutritionStore
        wired.dashboards = dashboardStore
        let localCompletions = LocalCompletionRepository(store: store)
        wired.completions = localCompletions
        #if os(iOS)
            if !ProcessInfo.processInfo.arguments.contains("--ui-test-local-backend") {
                wired.reminders = LocalGoalReminderScheduler()
                wired.focusNotifier = LocalFocusNotifier()
            } else if ProcessInfo.processInfo.arguments.contains("--ui-test-reminders") {
                // UI tests that need reminders get an in-memory scheduler: no system permission prompt.
                wired.reminders = InMemoryReminderScheduler(authorization: .authorized)
            }
            // Asks for permission only when the person presses "Turn on", so it is safe in UI tests too.
            wired.systemNotifications = PushNotificationController.shared
        #endif
        let healthRecordsStore = LocalHealthRecordsRepository(store: store)
        let trackingLinks = LocalGroupCommitmentTrackingLinks(store: store)
        wired.groupTrackingLinks = trackingLinks
        // Days already sent for group commitments, per person: cleared on sign-out and deletion with the Health data.
        let contributionOutbox = LocalGroupContributionOutboxStore(store: store)
        wired.tracking.groupContributionOutbox = contributionOutbox
        let rewardStore = LocalRewardRepository(store: store)
        let wrappedStore = LocalWrappedPreferencesStore(store: store)
        wired.healthRecords = healthRecordsStore
        wired.rewards = rewardStore
        wired.wrapped = WrappedServices(preferences: wrappedStore)
        let sharedWorlds = sharedWorldWipers(
            store: store, circles: circles, messages: localMessages, blocks: localBlocks, challenges: challengeLedger,
            sponsored: sponsored, collective: localCollective, focus: localFocus, commitments: localCommitments,
            activity: localActivity, circleAchievements: localCircleAchievements, videos: localVideos,
            completions: localCompletions
        )
        wired.dataWipers = LocalDataWipers(
            health: [
                trackingStore,
                trackingLinks,
                contributionOutbox,
                healthRecordsStore,
                nutritionStore,
                GoalHealthEntryWiper(goals: goals)
            ],
            account: [
                // Timers are found through the account's goals, so this runs before the goals are removed.
                ClosureDataWiper { user in
                    let owned = await ((try? goals.goals(ownedBy: user)) ?? []).map(\.id)
                    UserDefaultsFocusTimerStore().removeTimers(for: owned)
                },
                ledgerStore, earnedStore, inventoryStore, rewardStore, wrappedStore, dashboardStore, goals,
                circleAchievementCache, circleCelebrations, localMedia, goalSyncOutbox, diagnosticsQueue, miloPreferences,
                miloConversations, notificationBook,
                ClosureDataWiper { _ in await store.removeQuarantined() },
                TutorialProgressStore(),
                PresenceDeviceWiper(),
                ClosureDataWiper { user in
                    await store.remove(key: LocalCircleSnapshotStore.key(for: user))
                    await remoteCircles?.discardCache()
                },
                ClosureDataWiper { await store.remove(key: "milo-look-\($0.description)") },
                ClosureDataWiper { await store.remove(key: "profile-cosmetics-\($0.description)") },
                ClosureDataWiper { await store.remove(key: "profile-pictures-\($0.description)") },
                ClosureDataWiper { _ in await store.remove(key: "profile-media-copies") },
                ClosureDataWiper { await onboardingDrafts.clear(for: $0) },
                ClosureDataWiper { _ in UserDefaultsSavedIdeas.clear() },
                // Server-side AI data (settings, memories, usage, cache) goes with the account (migration 0031 cascades).
                ClosureDataWiper { _ in await checkIns?.clear() },
            ] + sharedWorlds + (localProfiles.map { [$0 as any LocalDataWiping] } ?? [])
        )
        wired.deletionMarker = UserDefaultsAccountDeletionMarker()
        #if os(iOS)
            if !ProcessInfo.processInfo.arguments.contains("--ui-test-local-backend") {
                wired.wrapped.readyScheduler = LocalWrappedReadyScheduler()
            }
        #endif
        wired.identityProviders = identityProviders(for: configuration)
        wired.activity = activityProvider(tracking: wired.tracking)
        (wired.bodyMeasurements, wired.nutritionHealth) = healthReaders(tracking: wired.tracking)
        let published = wired
        achievementHook.connect { userID, events in
            // Scoped to whoever the circle change belongs to, not to whoever was signed in at launch.
            var scoped = published
            scoped.currentUserID = userID
            await AchievementEventPublisher(dependencies: scoped).publish(events)
        }
        logger.info("Bootstrapped \(configuration.environment.rawValue, privacy: .public) · \(backendDescription, privacy: .public)")
        return AppContainer(configuration: configuration, dependencies: wired, warnings: [])
    }

    /// Google is offered when a client id is configured; UI tests swap in a labelled test double.
    private static func identityProviders(for configuration: AppConfiguration) -> [any FederatedSignInProviding] {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-test-google") {
                return [FakeFederatedSignInProvider(provider: .google)]
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-test-google-cancel") {
                return [FakeFederatedSignInProvider(
                    provider: .google,
                    behaviour: .cancel
                )]
            }
        #endif
        #if os(iOS)
            if let google = configuration.google {
                return [GoogleSignInProvider(clientID: google.clientID, serverClientID: google.serverClientID)]
            }
        #endif
        return []
    }

    /// Forward URLs the app is opened with: InIt's own `initapp://` links go to the content, anything else to sign-in
    /// (OAuth redirects).
    @MainActor
    @discardableResult
    public static func handleOpenURL(_ url: URL) -> Bool {
        if let destination = NotificationDestination(url: url) {
            NotificationEventBridge.shared.open(destination)
            return true
        }
        #if os(iOS)
            return GoogleSignInProvider.handle(url)
        #else
            return false
        #endif
    }

    /// Step counts for step goals that predate selectable tracking sources.
    private static func activityProvider(tracking: TrackingServices) -> (any ActivityTrackingProviding)? {
        #if DEBUG
            // UI tests use a labelled scripted source; the system Health sheet can't be driven reliably.
            if ProcessInfo.processInfo.arguments.contains("--ui-test-steps") {
                return FakeStepProvider()
            }
        #endif
        #if canImport(HealthKit) && os(iOS)
            return tracking.providers.compactMap { $0 as? HealthKitTrackingProvider }.first.map(HealthKitStepProvider.init(health:))
        #else
            return nil
        #endif
    }

    /// Weight, height and dietary records, read through the same Health provider as activity. Each
    /// has its own permission, asked for only when the person turns that feature on.
    private static func healthReaders(tracking: TrackingServices) -> ((any BodyMeasurementReading)?, (any NutritionHealthReading)?) {
        #if DEBUG
            // UI tests use a scripted Health with a few labelled readings; the system sheet can't be driven reliably.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--ui-test-body-measurements") {
                return (DevelopmentFixtures.scriptedBodyMeasurements(now: Date()), nil)
            }
            if arguments.contains("--ui-test-apple-health") || arguments.contains("--ui-test-local-backend") {
                return (nil, nil)
            }
        #endif
        #if canImport(HealthKit) && os(iOS)
            guard let health = tracking.providers.compactMap({ $0 as? HealthKitTrackingProvider }).first else { return (nil, nil) }
            return (HealthKitBodyMeasurements(health: health), HealthKitNutrition(health: health))
        #else
            return (nil, nil)
        #endif
    }

    /// Real device frameworks on iOS; nothing on other platforms. Sample data is a development-only extra.
    private static func makeTracking(store: any TrackingStore, isDevelopment: Bool) -> TrackingServices {
        var services = TrackingServices(store: store, sampleProvider: isDevelopment ? SampleHealthTrackingProvider() : nil)
        #if DEBUG
            // End-to-end flow only: a labelled stand-in for the HealthKit read (never in Release builds).
            if let deviceHealth = UITestDeviceHealthProvider.fromLaunch() {
                services.providers = [deviceHealth]
                services.places = FixturePlaceSearch()
                return services
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-test-apple-health") {
                services.providers = [ScriptedAppleHealthProvider()]
                services.places = FixturePlaceSearch()
                return services
            }
        #endif
        #if os(iOS)
            let monitor = GymRegionMonitor(store: store)
            services.gymMonitor = monitor
            services.providers = [HealthKitTrackingProvider(), GymAttendanceProvider(store: store, monitor: monitor)]
            services.places = MapKitPlaceSearch()
        #else
            services.places = FixturePlaceSearch()
        #endif
        return services
    }
}
