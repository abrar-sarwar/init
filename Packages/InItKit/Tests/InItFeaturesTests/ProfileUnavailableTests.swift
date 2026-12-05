import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// A profile store that can be told to fail like a dropped connection. Test double only.
private actor FlakyProfiles: ProfileRepository {
    let base: LocalProfileRepository
    var failing = false

    init(base: LocalProfileRepository) {
        self.base = base
    }

    func setFailing(_ value: Bool) {
        failing = value
    }

    func profile(for userID: UserID) async throws -> UserProfile {
        if failing {
            throw URLError(.notConnectedToInternet)
        }
        return try await base.profile(for: userID)
    }

    func update(_ profile: UserProfile) async throws {
        try await base.update(profile)
    }

    func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        try await base.isHandleAvailable(handle, excluding: userID)
    }

    func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        try await base.profiles(for: userIDs)
    }
}

/// Friends-beta audit gap 3: a profile that fails to load must never look like "not onboarded".
@Suite("A failed profile load never restarts onboarding")
@MainActor
struct ProfileUnavailableTests {
    @Test("a returning account whose profile can't be loaded gets a retry, then lands on Today")
    func retryInsteadOfOnboarding() async throws {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("unavail-\(UUID().uuidString)"))
        let profiles = FlakyProfiles(base: LocalProfileRepository(store: store))
        var deps = AppDependencies.preview
        deps.auth = LocalAuthRepository(store: store)
        deps.profiles = profiles
        let session = SessionController(dependencies: deps)

        await session.signUp(email: "friend@example.com", password: "password123")
        let account = try #require(session.phase.session)
        try await session.updateProfile(UserProfile(
            id: account.userID, handle: "friend", displayName: "Friend", onboardingCompletedAt: Date()
        ))
        await session.signOut()

        await profiles.setFailing(true)
        await session.signIn(email: "friend@example.com", password: "password123")
        #expect(session.phase == .profileUnavailable(account) || session.phase.session?.userID == account.userID)
        guard case .profileUnavailable = session.phase else {
            Issue.record("expected profileUnavailable, got \(session.phase)")
            return
        }

        await profiles.setFailing(false)
        await session.retryProfile()
        guard case .ready = session.phase else {
            Issue.record("expected ready after retry, got \(session.phase)")
            return
        }
        #expect(session.profile?.handle == "friend")
    }

    @Test("a brand-new account with no profile still goes to onboarding")
    func newAccountOnboards() async {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("new-\(UUID().uuidString)"))
        var deps = AppDependencies.preview
        deps.auth = LocalAuthRepository(store: store)
        deps.profiles = LocalProfileRepository(store: store)
        let session = SessionController(dependencies: deps)
        await session.signUp(email: "new@example.com", password: "password123")
        guard case .onboarding = session.phase else {
            Issue.record("expected onboarding, got \(session.phase)")
            return
        }
    }
}
