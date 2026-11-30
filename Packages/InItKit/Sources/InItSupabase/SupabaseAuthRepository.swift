import Foundation
import InItCore
import Supabase

/// `AuthRepository` backed by Supabase Auth. Sign-in flows land in a later phase; this only reads
/// the persisted session and signs out.
public struct SupabaseAuthRepository: AuthRepository {
    private let client: SupabaseClient

    public init(client: SupabaseClient) {
        self.client = client
    }

    public func currentState() async -> AuthState {
        do {
            let session = try await client.auth.session
            let expires = Date(timeIntervalSince1970: session.expiresAt)
            return .signedIn(AuthSession(userID: UserID(session.user.id), expiresAt: expires))
        } catch {
            return .signedOut
        }
    }

    public func signOut() async throws {
        try await client.auth.signOut()
    }
}
