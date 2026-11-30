import Foundation
import InItConfiguration
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import InItSupabase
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
            return .ready(make(configuration: try loader.load(), storeDirectory: storeDirectory))
        } catch let error as ConfigurationError {
            logger.error("Configuration failed: \(error.description, privacy: .public)")
            switch error {
            case .privilegedKeyDetected, .productionRequiresBackend, .invalidEnvironment:
                return .failed(error)
            case .missingKey, .invalidURL:
                #if DEBUG
                let fallback = make(configuration: .offlineDevelopment, storeDirectory: storeDirectory)
                return .ready(AppContainer(configuration: fallback.configuration, dependencies: fallback.dependencies, warnings: [error.description]))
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
                buildInfo: BuildInfo(environmentName: configuration.environment.rawValue, isDevelopment: isDevelopment, version: configuration.appVersion, build: configuration.buildNumber, backendDescription: backendDescription)
            )
        } else {
            // No backend: the full product runs on the local development store (JSON files in
            // Application Support). Accounts, goals, circles and progress persist across launches.
            let store = LocalStore(directory: storeDirectory ?? LocalStore.defaultDirectory(namespace: configuration.environment.rawValue))
            let circles = LocalCircleRepository(store: store)
            let profiles = LocalProfileRepository(store: store)
            Task {
                await circles.seedIfEmpty(circles: DevelopmentFixtures.discoverableCircles + [DevelopmentFixtures.morningRunners])
                await profiles.seedIfEmpty([DevelopmentFixtures.currentProfile])
            }
            backendDescription = "Local development store"
            dependencies = AppDependencies(
                currentUserID: DevelopmentFixtures.currentUserID,
                goals: LocalGoalRepository(store: store),
                circles: circles,
                profiles: profiles,
                auth: LocalAuthRepository(store: store),
                milo: FixtureMiloGuidance(),
                buildInfo: BuildInfo(environmentName: configuration.environment.rawValue, isDevelopment: isDevelopment, version: configuration.appVersion, build: configuration.buildNumber, backendDescription: backendDescription),
                media: LocalMediaRepository(store: store)
            )
        }

        logger.info("Bootstrapped \(configuration.environment.rawValue, privacy: .public) · \(backendDescription, privacy: .public)")
        return AppContainer(configuration: configuration, dependencies: dependencies, warnings: [])
    }

    init(configuration: AppConfiguration, dependencies: AppDependencies, warnings: [String]) {
        self.configuration = configuration
        self.dependencies = dependencies
        self.warnings = warnings
    }
}
