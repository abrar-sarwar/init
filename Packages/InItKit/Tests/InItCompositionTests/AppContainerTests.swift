import Foundation
import InItComposition
import InItConfiguration
import InItCore
import Testing

private func tempStore() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("init-tests-\(UUID().uuidString)", isDirectory: true)
}

@Suite("AppContainer bootstrap")
struct AppContainerTests {
    @Test("Development without a backend boots on the local store with sign-up available")
    func developmentLocal() async throws {
        let result = AppContainer.bootstrap(values: [ConfigurationKey.environment: "development"], storeDirectory: tempStore())
        guard case let .ready(container) = result else {
            Issue.record("expected ready")
            return
        }
        #expect(container.configuration.hasBackend == false)
        #expect(container.dependencies.buildInfo.backendDescription == "Local development store")
        #expect(container.warnings.isEmpty)
        #expect(await container.dependencies.auth.currentState() == .signedOut)
        let session = try await container.dependencies.auth.signUp(email: "new@example.com", password: "password123")
        #expect(await container.dependencies.auth.currentState() == .signedIn(session))
        #expect(try await container.dependencies.goals.goals(ownedBy: session.userID).isEmpty, "a new account starts with no goals")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(try await container.dependencies.circles.discoverableCircles().count >= 3, "communities are seeded for discovery")
    }

    @Test("Local accounts and data persist across container relaunches")
    func localPersistence() async throws {
        let dir = tempStore()
        guard case let .ready(first) = AppContainer.bootstrap(values: [ConfigurationKey.environment: "development"], storeDirectory: dir)
        else { return }
        let session = try await first.dependencies.auth.signUp(email: "persist@example.com", password: "password123")
        try await first.dependencies.goals.save(Goal(
            ownerID: session.userID,
            title: "Persisted",
            category: .reading,
            target: .completion()
        ))
        guard case let .ready(second) = AppContainer.bootstrap(values: [ConfigurationKey.environment: "development"], storeDirectory: dir)
        else { return }
        #expect(await second.dependencies.auth.currentState() == .signedIn(session))
        #expect(try await second.dependencies.goals.goals(ownedBy: session.userID).map(\.title) == ["Persisted"])
        try await second.dependencies.auth.signOut()
        #expect(await second.dependencies.auth.currentState() == .signedOut)
        await #expect(throws: AuthError.invalidCredentials) { try await second.dependencies.auth.signIn(
            email: "persist@example.com",
            password: "wrong"
        ) }
        #expect(try await second.dependencies.auth.signIn(email: "Persist@Example.com", password: "password123") == session)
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
        let result = AppContainer.bootstrap(values: [:], storeDirectory: tempStore())
        guard case let .ready(container) = result else {
            Issue.record("expected ready fallback in DEBUG")
            return
        }
        #expect(container.warnings.count == 1)
        #expect(container.configuration == .offlineDevelopment)
    }
}

@Suite("Capabilities wired by the container")
struct CapabilityWiringTests {
    @Test("Local development container supports circle management, entry deletion and archives")
    func capabilities() {
        guard case let .ready(container) = AppContainer.bootstrap(
            values: [ConfigurationKey.environment: "development"],
            storeDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("cap-\(UUID().uuidString)")
        ) else {
            Issue.record("expected ready")
            return
        }
        #expect(container.dependencies.circles is any CircleManaging)
        #expect(container.dependencies.goals is any EntryDeleting)
        #expect(container.dependencies.goals is any ArchivedGoalsProviding)
    }
}
