import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("Federated sign-in")
@MainActor
struct FederatedSignInTests {
    private func makeDependencies(_ provider: FakeFederatedSignInProvider?) -> AppDependencies {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("fed-\(UUID().uuidString)"))
        var deps = AppDependencies.preview
        deps.auth = LocalAuthRepository(store: store)
        deps.profiles = LocalProfileRepository(store: store)
        deps.identityProviders = provider.map { [$0] } ?? []
        return deps
    }

    @Test("A new Google user goes to onboarding with a hint; the same account returns on the next sign-in")
    func newThenReturning() async throws {
        let provider = FakeFederatedSignInProvider()
        let deps = makeDependencies(provider)
        let session = SessionController(dependencies: deps)
        await session.signIn(with: .google)
        guard case let .onboarding(first) = session.phase else { Issue.record("expected onboarding, got \(session.phase)")
            return
        }
        #expect(session.identityHint?.displayName == "Jordan Lee")
        #expect(session.identityHint?.suggestedHandle == "jordan.lee")
        try await session.updateProfile(UserProfile(
            id: first.userID,
            handle: "jordan.lee",
            displayName: "Jordan Lee",
            onboardingCompletedAt: Date()
        ))
        await session.signOut()
        #expect(provider.signOutCount == 1)
        #expect(session.phase == .signedOut)
        await session.signIn(with: .google)
        guard case let .ready(second) = session.phase else { Issue.record("expected ready")
            return
        }
        #expect(second.userID == first.userID, "no duplicate account")
    }

    @Test("Google links to an existing email account instead of creating a duplicate, and never creates a password")
    func linking() async throws {
        let deps = makeDependencies(FakeFederatedSignInProvider())
        let emailAccount = try await deps.auth.signUp(email: "Jordan.Lee@example.com", password: "password123")
        try await deps.auth.signOut()
        let session = SessionController(dependencies: deps)
        await session.signIn(with: .google)
        #expect(session.phase.session?.userID == emailAccount.userID)

        let fresh = makeDependencies(FakeFederatedSignInProvider())
        _ = try await fresh.auth.signIn(with: FederatedCredential(provider: .google, idToken: "t", email: "new@example.com"))
        await #expect(throws: AuthError.invalidCredentials) { _ = try await fresh.auth.signIn(email: "new@example.com", password: "") }
    }

    @Test("Cancelling is silent; failures and missing configuration are explained")
    func errors() async {
        let cancelled = SessionController(dependencies: makeDependencies(FakeFederatedSignInProvider(behaviour: .cancel)))
        await cancelled.signIn(with: .google)
        #expect(cancelled.errorMessage == nil)
        let failed = SessionController(dependencies: makeDependencies(FakeFederatedSignInProvider(behaviour: .fail)))
        await failed.signIn(with: .google)
        #expect(failed.errorMessage?.contains("connection") == true)
        let unconfigured = SessionController(dependencies: makeDependencies(nil))
        await unconfigured.signIn(with: .google)
        #expect(unconfigured.errorMessage?.contains("isn't set up") == true)
        #expect(IdentityHint(provider: .google, displayName: "A", email: nil, avatarURL: nil).suggestedHandle == nil)
    }
}
