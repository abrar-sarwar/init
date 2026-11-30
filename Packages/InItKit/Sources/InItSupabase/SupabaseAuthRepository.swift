import Foundation
import InItCore
import Supabase

/// `AuthRepository` backed by Supabase Auth (email + password). Sessions are persisted by the SDK.
/// Tokens are never logged or surfaced.
public struct SupabaseAuthRepository: AuthRepository {
    private let client: SupabaseClient

    public init(client: SupabaseClient) {
        self.client = client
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

    public func deleteAccount() async throws {
        // Deletion requires a privileged server-side function (Phase 01 task 01-17). Never attempted from the client.
        throw InItCore.AuthError.unavailable(reason: "Account deletion is handled by the server and is not available yet.")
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
