import Foundation
import InItConfiguration
import InItCore
import Supabase

/// `AuthRepository` backed by Supabase Auth (email + password). Sessions are persisted by the SDK.
/// Tokens are never logged or surfaced.
public struct SupabaseAuthRepository: AuthRepository {
    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func currentState() async -> AuthState {
        do {
            return try await .signedIn(Self.map(client.auth.session))
        } catch {
            return .signedOut
        }
    }

    public func signUp(email: String, password: String) async throws -> AuthSession {
        try AuthValidation.validate(email: email)
        try AuthValidation.validate(password: password)
        do {
            let response = try await client.auth.signUp(email: AuthValidation.normalize(email: email), password: password)
            if let session = response.session {
                return Self.map(session)
            }
            // Email confirmation required: no session yet. Surface as a clear, non-secret message.
            throw InItCore.AuthError.unavailable(reason: "Check your email to confirm your account, then sign in.")
        } catch let error as InItCore.AuthError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    public func signIn(email: String, password: String) async throws -> AuthSession {
        do {
            return try await Self.map(client.auth.signIn(email: AuthValidation.normalize(email: email), password: password))
        } catch {
            throw Self.map(error)
        }
    }

    public func signIn(with credential: FederatedCredential) async throws -> AuthSession {
        let provider: OpenIDConnectCredentials.Provider = switch credential.provider {
        case .google: .google
        case .apple: .apple
        }
        do {
            // Supabase verifies the token's signature, audience and nonce server-side, creates the user
            // on first sign-in, and links identities that share a verified email.
            return try await Self.map(client.auth.signInWithIdToken(credentials: OpenIDConnectCredentials(
                provider: provider, idToken: credential.idToken, accessToken: credential.accessToken, nonce: credential.rawNonce
            )))
        } catch {
            throw Self.map(error)
        }
    }

    public func signOut() async throws {
        try await client.auth.signOut()
    }

    /// Deletes the signed-in account on the server (`delete_my_account`, migration 0025), then ends every session.
    /// The server call is the only step that can fail the operation; nothing local is touched here beyond the
    /// SDK's own stored session, and only after the server has confirmed. The caller wipes the rest.
    public func deleteAccount() async throws {
        let userID: UserID
        do {
            userID = try await UserID(client.auth.session.user.id)
        } catch {
            throw Self.deletionError(error, signedOutIsKnown: true)
        }
        do {
            // True when this call deleted the account, false when a retry found it already gone. Both are done.
            _ = try await SupabaseRPC(client: client, configuration: configuration).flag("delete_my_account", [:], viewer: userID)
        } catch {
            throw Self.deletionError(error, signedOutIsKnown: false)
        }
        // Best effort: the account no longer exists, so its tokens are already dead. A global sign-out asks the
        // server to end any other session too; the local one then clears the SDK's stored (Keychain) session even
        // when that request cannot be made.
        try? await client.auth.signOut(scope: .global)
        try? await client.auth.signOut(scope: .local)
    }

    static func deletionError(_ error: any Error, signedOutIsKnown: Bool) -> AccountDeletionError {
        if (error as NSError).domain == NSURLErrorDomain {
            return .offline
        }
        if case RepositoryError.unauthorized = error {
            return .notSignedIn
        }
        if signedOutIsKnown, String(describing: error).lowercased().contains("session") {
            return .notSignedIn
        }
        return .failed
    }

    private static func map(_ session: Session) -> AuthSession {
        AuthSession(userID: UserID(session.user.id), email: session.user.email, expiresAt: Date(timeIntervalSince1970: session.expiresAt))
    }

    private static func map(_ error: any Error) -> InItCore.AuthError {
        let text = String(describing: error).lowercased()
        if text.contains("already registered") || text.contains("already exists") {
            return .emailAlreadyRegistered
        }
        if text.contains("invalid login") || text.contains("invalid credentials") {
            return .invalidCredentials
        }
        return .unavailable(reason: "The sign-in service returned an error.")
    }
}
