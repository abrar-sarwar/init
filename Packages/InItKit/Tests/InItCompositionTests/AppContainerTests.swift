import InItComposition
import InItConfiguration
import InItCore
import Testing

@Suite("AppContainer bootstrap")
struct AppContainerTests {
    @Test("Development without a backend boots offline with fixtures")
    func developmentOffline() async throws {
        let result = AppContainer.bootstrap(values: [ConfigurationKey.environment: "development"])
        guard case let .ready(container) = result else {
            Issue.record("expected ready")
            return
        }
        #expect(container.configuration.hasBackend == false)
        #expect(container.dependencies.buildInfo.backendDescription == "Offline fixtures")
        #expect(container.warnings.isEmpty)
        let goals = try await container.dependencies.goals.goals(ownedBy: container.dependencies.currentUserID)
        #expect(goals.count == 4)
        #expect(await container.dependencies.auth.currentState() == .offline)
    }

    @Test("Production without a backend refuses to start")
    func productionRequiresBackend() {
        let result = AppContainer.bootstrap(values: [ConfigurationKey.environment: "production"])
        guard case let .failed(error) = result else {
            Issue.record("expected failure")
            return
        }
        #expect(error == .productionRequiresBackend)
    }

    @Test("A privileged key is fatal even in development")
    func privilegedKey() {
        let result = AppContainer.bootstrap(values: [
            ConfigurationKey.environment: "development",
            ConfigurationKey.supabaseURL: "https://abc.supabase.co",
            ConfigurationKey.supabaseAnonKey: "sb_secret_oops",
        ])
        guard case let .failed(error) = result else {
            Issue.record("expected failure")
            return
        }
        #expect(error == .privilegedKeyDetected)
    }

    @Test("Production with a backend wires Supabase auth and starts with no fixture data")
    func productionWithBackend() async throws {
        let result = AppContainer.bootstrap(values: [
            ConfigurationKey.environment: "production",
            ConfigurationKey.supabaseURL: "https://abc.supabase.co",
            ConfigurationKey.supabaseAnonKey: "sb_publishable_ok",
        ])
        guard case let .ready(container) = result else {
            Issue.record("expected ready")
            return
        }
        #expect(container.dependencies.buildInfo.backendDescription.contains("abc.supabase.co"))
        #expect(container.dependencies.buildInfo.isDevelopment == false)
        #expect(try await container.dependencies.goals.goals(ownedBy: container.dependencies.currentUserID).isEmpty)
    }

    @Test("Missing environment key falls back to offline in debug builds, with a warning")
    func missingEnvironmentFallsBack() {
        let result = AppContainer.bootstrap(values: [:])
        guard case let .ready(container) = result else {
            Issue.record("expected ready fallback in DEBUG")
            return
        }
        #expect(container.warnings.count == 1)
        #expect(container.configuration == .offlineDevelopment)
    }
}
