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
    public static func bootstrap(values: [String: String]) -> BootstrapResult {
        bootstrap(loader: ConfigurationLoader(values: values))
    }

    static func bootstrap(loader: ConfigurationLoader) -> BootstrapResult {
        do {
            return try .ready(make(configuration: loader.load()))
        } catch let error as ConfigurationError {
            logger.error("Configuration failed: \(error.description, privacy: .public)")
            switch error {
            case .privilegedKeyDetected, .productionRequiresBackend, .invalidEnvironment:
                // Never recover from these.
                return .failed(error)
            case .missingKey, .invalidURL:
                #if DEBUG
                    // Debug builds may fall back to fixtures so development is never blocked by config.
                    let fallback = make(configuration: .offlineDevelopment)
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

    public static func make(configuration: AppConfiguration) -> AppContainer {
        let isDevelopment = configuration.environment == .development

        // Phase 00: all domain repositories are local. Development builds are seeded with
        // clearly labelled fixtures; production builds start empty. Remote (Supabase-backed)
        // repositories replace these in Phase 01 behind the same protocols.
        let goals = InMemoryGoalRepository(
            goals: isDevelopment ? DevelopmentFixtures.goals : [],
            entries: isDevelopment ? DevelopmentFixtures.entries : []
        )
        let circles = InMemoryCircleRepository(
            memberships: isDevelopment ? [DevelopmentFixtures.currentUserID: DevelopmentFixtures.memberCircles] : [:],
            discoverable: isDevelopment ? DevelopmentFixtures.discoverableCircles : []
        )
        let profiles = InMemoryProfileRepository(profiles: isDevelopment ? [DevelopmentFixtures.currentProfile] : [])

        let auth: any AuthRepository
        let backendDescription: String
        if let supabase = configuration.supabase {
            let client = SupabaseClientFactory.makeClient(supabase)
            auth = SupabaseAuthRepository(client: client)
            backendDescription = "Supabase · \(supabase.url.host() ?? "unknown host")"
        } else {
            auth = OfflineAuthRepository()
            backendDescription = "Offline fixtures"
        }

        let dependencies = AppDependencies(
            currentUserID: DevelopmentFixtures.currentUserID, // Replaced by the auth session in Phase 01.
            goals: goals,
            circles: circles,
            profiles: profiles,
            auth: auth,
            milo: FixtureMiloGuidance(),
            dateProvider: SystemDateProvider(),
            engine: ProgressionEngine(),
            buildInfo: BuildInfo(
                environmentName: configuration.environment.rawValue,
                isDevelopment: isDevelopment,
                version: configuration.appVersion,
                build: configuration.buildNumber,
                backendDescription: backendDescription
            )
        )

        logger.info("Bootstrapped \(configuration.environment.rawValue, privacy: .public) · \(backendDescription, privacy: .public)")
        return AppContainer(configuration: configuration, dependencies: dependencies, warnings: [])
    }
}
