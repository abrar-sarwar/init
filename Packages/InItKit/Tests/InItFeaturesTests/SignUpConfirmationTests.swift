import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// Email confirmation turned on: sign-up gives no session until the emailed code is entered. Test double only.
private actor ConfirmingAuth: AuthRepository, SignUpConfirming {
    let base: LocalAuthRepository
    var pending: [String: String] = [:]
    let code = "123456"
    private(set) var resent = 0

    init(base: LocalAuthRepository) {
        self.base = base
    }

    func currentState() async -> AuthState {
        await base.currentState()
    }

    func signUp(email: String, password: String) async throws -> AuthSession {
        pending[email.lowercased()] = password
        throw AuthError.confirmationRequired(email: email.lowercased())
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        if pending[email.lowercased()] != nil {
            throw AuthError.confirmationRequired(email: "")
        }
        return try await base.signIn(email: email, password: password)
    }

    func signIn(with credential: FederatedCredential) async throws -> AuthSession {
        try await base.signIn(with: credential)
    }

    func signOut() async throws {
        try await base.signOut()
    }

    func deleteAccount() async throws {
        try await base.deleteAccount()
    }

    func confirmSignUp(email: String, code: String) async throws -> AuthSession {
        guard code == self.code, let password = pending.removeValue(forKey: email) else { throw PasswordRecoveryError.invalidCode }
        return try await base.signUp(email: email, password: password)
    }

    func resendSignUpCode(to _: String) async throws {
        resent += 1
    }
}

@Suite("Email confirmation with an in-app code")
@MainActor
struct SignUpConfirmationTests {
    private func session() -> (SessionController, ConfirmingAuth) {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("confirm-\(UUID().uuidString)"))
        let auth = ConfirmingAuth(base: LocalAuthRepository(store: store))
        var deps = AppDependencies.preview
        deps.auth = auth
        deps.signUpConfirmation = auth
        deps.profiles = LocalProfileRepository(store: store)
        return (SessionController(dependencies: deps), auth)
    }

    @Test("sign-up asks for the code (no error), a wrong code explains, the right code signs in")
    func confirmFlow() async {
        let (session, _) = session()
        await session.signUp(email: "Friend@Example.com", password: "password123")
        #expect(session.pendingConfirmationEmail == "friend@example.com")
        #expect(session.errorMessage == nil, "a confirmation step is not an error")
        #expect(session.phase.session == nil)

        await session.confirmSignUp(code: "000000")
        #expect(session.errorMessage == PasswordRecoveryError.invalidCode.errorDescription)
        #expect(session.pendingConfirmationEmail != nil, "the code screen stays")

        await session.confirmSignUp(code: "123456")
        #expect(session.phase.session != nil, "signed in")
        #expect(session.pendingConfirmationEmail == nil)
    }

    @Test("signing in before confirming leads back to the code, for the address typed")
    func signInUnconfirmed() async {
        let (session, auth) = session()
        await session.signUp(email: "pal@example.com", password: "password123")
        session.pendingConfirmationEmail = nil // left the code screen
        await session.signIn(email: "pal@example.com", password: "password123")
        #expect(session.pendingConfirmationEmail == "pal@example.com")
        await session.resendConfirmation()
        #expect(await auth.resent == 1)
    }

    @Test("without a backend there is no in-app confirmation (the code screen is never shown)")
    func offlineBuild() {
        #expect(!SessionController(dependencies: .preview).confirmsSignUpInApp)
    }
}
