import CryptoKit
import Foundation
import InItCore

/// ⚠️ DEVELOPMENT AUTH ⚠️
/// Local accounts for running the full product without a backend. Passwords are salted and hashed
/// (SHA-256) so plain text never touches disk, but this is not a production authentication system:
/// production uses Supabase Auth. Sessions persist until sign-out.
public actor LocalAuthRepository: AuthRepository {
    struct Account: Codable, Sendable {
        let id: UserID
        let email: String
        let salt: String
        let hash: String
        let createdAt: Date
    }

    struct Persisted: Codable, Sendable {
        var accounts: [String: Account] = [:]
        var sessionUserID: UserID?
    }

    private let store: LocalStore
    private var state: Persisted?
    private static let key = "auth"

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> Persisted {
        if let state {
            return state
        }
        let value = await store.load(Persisted.self, key: Self.key) ?? Persisted()
        state = value
        return value
    }

    private func persist(_ value: Persisted) async {
        state = value
        await store.save(value, key: Self.key)
    }

    public func currentState() async -> AuthState {
        let data = await loaded()
        guard let id = data.sessionUserID, let account = data.accounts.values.first(where: { $0.id == id }) else { return .signedOut }
        return .signedIn(AuthSession(userID: account.id, email: account.email, expiresAt: nil))
    }

    public func signUp(email: String, password: String) async throws -> AuthSession {
        try AuthValidation.validate(email: email)
        try AuthValidation.validate(password: password)
        let normalized = AuthValidation.normalize(email: email)
        var data = await loaded()
        guard data.accounts[normalized] == nil else { throw AuthError.emailAlreadyRegistered }
        let salt = UUID().uuidString
        let account = Account(id: UserID(), email: normalized, salt: salt, hash: Self.hash(password, salt: salt), createdAt: Date())
        data.accounts[normalized] = account
        data.sessionUserID = account.id
        await persist(data)
        return AuthSession(userID: account.id, email: normalized, expiresAt: nil)
    }

    public func signIn(email: String, password: String) async throws -> AuthSession {
        let normalized = AuthValidation.normalize(email: email)
        var data = await loaded()
        guard let account = data.accounts[normalized], !account.hash.isEmpty, account.hash == Self.hash(password, salt: account.salt) else {
            throw AuthError.invalidCredentials
        }
        data.sessionUserID = account.id
        await persist(data)
        return AuthSession(userID: account.id, email: normalized, expiresAt: nil)
    }

    /// Development-only: there is no backend to verify the provider token, so the local store trusts
    /// the native SDK's result and links by email. Production verification happens in Supabase Auth.
    public func signIn(with credential: FederatedCredential) async throws -> AuthSession {
        guard let email = credential.email.map(AuthValidation.normalize(email:)), !email.isEmpty else {
            throw AuthError.unavailable(reason: "\(credential.provider.displayName) didn't share an email address.")
        }
        var data = await loaded()
        let account: Account
        if let existing = data.accounts[email] {
            account = existing
        } else {
            // Passwordless: an empty hash can never match a password sign-in.
            account = Account(id: UserID(), email: email, salt: "federated:\(credential.provider.rawValue)", hash: "", createdAt: Date())
            data.accounts[email] = account
        }
        data.sessionUserID = account.id
        await persist(data)
        return AuthSession(userID: account.id, email: email, expiresAt: nil)
    }

    public func signOut() async throws {
        var data = await loaded()
        data.sessionUserID = nil
        await persist(data)
    }

    public func deleteAccount() async throws {
        var data = await loaded()
        guard let id = data.sessionUserID else { throw AccountDeletionError.notSignedIn }
        data.accounts = data.accounts.filter { $0.value.id != id }
        data.sessionUserID = nil
        await persist(data)
    }

    static func hash(_ password: String, salt: String) -> String {
        let digest = SHA256.hash(data: Data((salt + password).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
