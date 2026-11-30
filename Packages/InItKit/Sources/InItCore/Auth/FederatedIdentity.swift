import Foundation

/// Third-party identity providers InIt can sign in with. Apple is reserved for later; adding it is
/// a new `FederatedSignInProviding` implementation, not a change to the auth architecture.
public enum IdentityProvider: String, Sendable, Codable, CaseIterable {
    case google
    case apple

    public var displayName: String {
        switch self {
        case .google: "Google"
        case .apple: "Apple"
        }
    }
}

/// What a provider hands back after the user picks an account. Tokens are short-lived, are passed
/// straight to the auth backend, and are never logged or persisted by the app.
public struct FederatedCredential: Sendable, Hashable {
    public let provider: IdentityProvider
    public let idToken: String
    public let accessToken: String?
    /// The un-hashed nonce whose SHA-256 was embedded in the ID token (replay protection).
    public let rawNonce: String?
    public let email: String?
    public let displayName: String?
    public let avatarURL: URL?

    public init(
        provider: IdentityProvider,
        idToken: String,
        accessToken: String? = nil,
        rawNonce: String? = nil,
        email: String? = nil,
        displayName: String? = nil,
        avatarURL: URL? = nil
    ) {
        self.provider = provider
        self.idToken = idToken
        self.accessToken = accessToken
        self.rawNonce = rawNonce
        self.email = email
        self.displayName = displayName
        self.avatarURL = avatarURL
    }

    public var hint: IdentityHint {
        IdentityHint(provider: provider, displayName: displayName, email: email, avatarURL: avatarURL)
    }
}

/// Non-secret profile details from the identity provider, used to prefill onboarding.
public struct IdentityHint: Sendable, Hashable, Codable {
    public let provider: IdentityProvider
    public let displayName: String?
    public let email: String?
    public let avatarURL: URL?

    public init(provider: IdentityProvider, displayName: String?, email: String?, avatarURL: URL?) {
        self.provider = provider
        self.displayName = displayName
        self.email = email
        self.avatarURL = avatarURL
    }

    /// A username suggestion derived from the name or email, valid per `UserProfile.isValidHandle`.
    public var suggestedHandle: String? {
        let source = email?.split(separator: "@").first.map(String.init) ?? displayName ?? ""
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_.")
        var handle = String(source.lowercased().replacingOccurrences(of: " ", with: ".").filter { allowed.contains($0) }.prefix(20))
        while handle.hasPrefix(".") {
            handle.removeFirst()
        }
        while handle.hasSuffix(".") {
            handle.removeLast()
        }
        return handle.count >= 3 ? handle : nil
    }
}

/// A native sign-in flow for one identity provider (account picker, token retrieval).
@MainActor
public protocol FederatedSignInProviding: AnyObject, Sendable {
    var provider: IdentityProvider { get }
    /// False when the provider isn't configured for this build (e.g. no client ID).
    var isConfigured: Bool { get }
    /// Presents the provider's native UI. Throws `AuthError.cancelled` when the user backs out.
    func signIn() async throws -> FederatedCredential
    func signOut()
}
