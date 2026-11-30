import Foundation
import InItConfiguration
import InItCore
import InItFeatures
import InItFixtures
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
            return try .ready(make(configuration: loader.load(), storeDirectory: storeDirectory))
        } catch let error as ConfigurationError {
            logger.error("Configuration failed: \(error.description, privacy: .public)")
            switch error {
            case .privilegedKeyDetected, .productionRequiresBackend, .invalidEnvironment:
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

    public static func make(configuration: AppConfiguration, storeDirectory: URL? = nil) -> AppContainer {
        let isDevelopment = configuration.environment == .development
        let dependencies: AppDependencies
        let backendDescription: String

        if let supabase = configuration.supabase {
            // Backend configured: Supabase Auth now; remote data repositories land with roadmap tasks 01-02…01-04.
            // Until then data repositories are in-memory and clearly not production-ready.
            let client = SupabaseClientFactory.makeClient(supabase)
            backendDescription = "Supabase · \(supabase.url.host() ?? "unknown host")"
            dependencies = AppDependencies(
                currentUserID: DevelopmentFixtures.currentUserID,
                goals: InMemoryGoalRepository(),
                circles: InMemoryCircleRepository(),
                profiles: InMemoryProfileRepository(),
                auth: SupabaseAuthRepository(client: client),
                milo: FixtureMiloGuidance(),
                buildInfo: BuildInfo(
                    environmentName: configuration.environment.rawValue,
                    isDevelopment: isDevelopment,
                    version: configuration.appVersion,
                    build: configuration.buildNumber,
                    backendDescription: backendDescription
                )
            )
        } else {
            // No backend: the full product runs on the local development store (JSON files in
            // Application Support). Accounts, goals, circles and progress persist across launches.
            let store = LocalStore(directory: storeDirectory ?? LocalStore.defaultDirectory(namespace: configuration.environment.rawValue))
            // Seeds are applied inside each repository's first load, so there is no startup race.
            let circles = LocalCircleRepository(
                store: store,
                seed: (DevelopmentFixtures.discoverableCircles, DevelopmentFixtures.sampleMemberships)
            )
            let profiles = LocalProfileRepository(store: store, seed: DevelopmentFixtures.sampleProfiles)
            let goals = LocalGoalRepository(
                store: store,
                seed: (
                    DevelopmentFixtures.sampleGoals + DevelopmentFixtures.challengeSampleGoals,
                    DevelopmentFixtures.sampleEntries(now: Date()) + DevelopmentFixtures.challengeSampleEntries(now: Date())
                )
            )
            backendDescription = "Local development store"
            var local = AppDependencies(
                currentUserID: DevelopmentFixtures.currentUserID,
                goals: goals,
                circles: circles,
                profiles: profiles,
                auth: LocalAuthRepository(store: store),
                milo: FixtureMiloGuidance(),
                buildInfo: BuildInfo(
                    environmentName: configuration.environment.rawValue,
                    isDevelopment: isDevelopment,
                    version: configuration.appVersion,
                    build: configuration.buildNumber,
                    backendDescription: backendDescription
                ),
                media: LocalMediaRepository(store: store),
                circleManager: circles,
                goalMaintenance: goals,
                messages: LocalMessageRepository(store: store, membership: circles, seed: DevelopmentFixtures.sampleMessages(now: Date()))
            )
            local.achievements = LocalAchievementRepository(store: store)
            local.challenges = ChallengeLedger(
                seed: DevelopmentFixtures.sampleChallengeBook(now: Date()),
                access: ChallengeLedger.access(from: circles),
                load: { await store.load(ChallengeBook.self, key: "challenges") },
                save: { await store.save($0, key: "challenges") }
            )
            local.tracking = makeTracking(store: LocalTrackingStore(store: store), isDevelopment: isDevelopment)
            dependencies = local
        }

        logger.info("Bootstrapped \(configuration.environment.rawValue, privacy: .public) · \(backendDescription, privacy: .public)")
        return AppContainer(configuration: configuration, dependencies: dependencies, warnings: [])
    }

    /// Real device frameworks on iOS; nothing on other platforms. Sample data is a development-only extra.
    private static func makeTracking(store: any TrackingStore, isDevelopment: Bool) -> TrackingServices {
        var services = TrackingServices(store: store, sampleProvider: isDevelopment ? SampleHealthTrackingProvider() : nil)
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
