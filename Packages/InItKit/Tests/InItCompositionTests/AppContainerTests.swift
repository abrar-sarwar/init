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

    @Test("With a backend, profiles stay on the device until profile sync is switched on")
    func profilesFollowTheSyncSwitch() async throws {
        func container(sync: String?) throws -> AppContainer {
            var values = [
                ConfigurationKey.environment: "development",
                ConfigurationKey.supabaseURL: "https://abc.supabase.co",
                ConfigurationKey.supabaseAnonKey: "sb_publishable_ok",
            ]
            values[ConfigurationKey.supabaseProfileSync] = sync
            guard case let .ready(container) = AppContainer.bootstrap(values: values, storeDirectory: tempStore()) else {
                throw ConfigurationError.missingKey("expected ready")
            }
            return container
        }
        // Off (the default): a signed-in account can still save a profile and have a username
        // checked, with no request to a server that may not have the profile tables yet.
        let local = try container(sync: nil)
        #expect(local.dependencies.buildInfo.backendDescription.contains("profiles on this device"))
        let profile = UserProfile(handle: "kept.here", displayName: "Kept Here", onboardingCompletedAt: Date())
        try await local.dependencies.profiles.update(profile)
        #expect(try await local.dependencies.profiles.profile(for: profile.id).hasCompletedOnboarding)
        #expect(try await !local.dependencies.profiles.isHandleAvailable("kept.here", excluding: nil))
        #expect(try await local.dependencies.profiles.isHandleAvailable("still.free", excluding: nil))

        let synced = try container(sync: "YES")
        #expect(synced.dependencies.buildInfo.backendDescription.contains("Supabase auth and profiles"))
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

    @Test("A development-environment archive does not start, whatever the build configuration was")
    func archivedDevelopmentDoesNotStart() {
        let result = AppContainer.bootstrap(
            values: [ConfigurationKey.environment: "development", ConfigurationKey.buildAction: "install"], storeDirectory: tempStore()
        )
        guard case let .failed(error) = result else {
            Issue.record("a development archive must be refused")
            return
        }
        #expect(error == .developmentBuildArchived)
        #expect(error.description.contains("InIt-Production"))
    }
}

@Suite("Where circles live")
struct CircleWiringTests {
    private func container(_ extra: [String: String]) throws -> AppContainer {
        var values = [ConfigurationKey.environment: "development"]
        values.merge(extra) { _, new in new }
        guard case let .ready(container) = AppContainer.bootstrap(values: values, storeDirectory: tempStore()) else {
            throw ConfigurationError.missingKey("expected ready")
        }
        return container
    }

    private let backend = [
        ConfigurationKey.supabaseURL: "https://abc.supabase.co",
        ConfigurationKey.supabaseAnonKey: "sb_publishable_ok",
    ]

    @Test("No backend: circles stay on this device (the local repository, with its development seeds)")
    func noBackend() async throws {
        let container = try container([:])
        #expect(container.dependencies.circlesSyncedWithServer == false)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(try await container.dependencies.circles.discoverableCircles().count >= 3)
    }

    @Test("A backend without the social migrations keeps circles local")
    func backendWithoutSocialSync() throws {
        #expect(try container(backend).dependencies.circlesSyncedWithServer == false)
        #expect(try container(backend.merging([ConfigurationKey.supabaseProfileSync: "YES"]) { $1 }).dependencies
            .circlesSyncedWithServer == false)
    }

    @Test("Backend with friends sync on: circles are the server-backed repository, and every consumer reads that one source")
    func backendWithSocialSync() async throws {
        let synced = try container(backend.merging([
            ConfigurationKey.supabaseProfileSync: "YES",
            ConfigurationKey.supabaseFriendsSync: "YES",
        ]) { $1 })
        #expect(synced.dependencies.circlesSyncedWithServer)
        #expect(synced.dependencies.circleManager != nil)
        // Signed out there is no viewer, so the server-backed repository refuses; the local seeds are not shown instead.
        await #expect(throws: RepositoryError.unauthorized) { _ = try await synced.dependencies.circles.discoverableCircles() }
    }
}
