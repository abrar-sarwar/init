import Foundation

/// A minimal, provider-agnostic view of an authenticated session.
public struct AuthSession: Sendable, Hashable {
    public let userID: UserID
    public let expiresAt: Date?

    public init(userID: UserID, expiresAt: Date?) {
        self.userID = userID
        self.expiresAt = expiresAt
    }

    public func isValid(asOf now: Date = Date()) -> Bool {
        guard let expiresAt else { return true }
        return expiresAt > now
    }
}

public enum AuthState: Sendable, Hashable {
    case signedOut
    case signedIn(AuthSession)
    /// No backend configured (development/offline mode). The app runs on local fixtures.
    case offline
}
