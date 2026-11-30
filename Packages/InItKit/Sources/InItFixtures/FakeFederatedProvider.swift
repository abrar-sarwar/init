import Foundation
import InItCore

/// ⚠️ TEST DOUBLE ⚠️ A scripted identity provider for UI tests and previews. It never contacts
/// Google and its token is a labelled placeholder that only the local development store accepts.
@MainActor
public final class FakeFederatedSignInProvider: FederatedSignInProviding {
    public enum Behaviour: Sendable { case succeed, cancel, fail }
    public let provider: IdentityProvider
    public let behaviour: Behaviour
    public private(set) var signOutCount = 0
    public nonisolated let isConfiguredValue = true
    public var isConfigured: Bool {
        isConfiguredValue
    }

    public nonisolated init(provider: IdentityProvider = .google, behaviour: Behaviour = .succeed) {
        self.provider = provider
        self.behaviour = behaviour
    }

    public func signIn() async throws -> FederatedCredential {
        switch behaviour {
        case .cancel: throw AuthError.cancelled
        case .fail: throw AuthError.unavailable(reason: "Check your connection and try again.")
        case .succeed:
            FederatedCredential(
                provider: provider,
                idToken: "fake-development-token",
                email: "jordan.lee@example.com",
                displayName: "Jordan Lee",
                avatarURL: nil
            )
        }
    }

    public func signOut() {
        signOutCount += 1
    }
}
