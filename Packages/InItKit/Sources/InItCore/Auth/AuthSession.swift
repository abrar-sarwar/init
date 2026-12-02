import Foundation

/// A minimal, provider-agnostic view of an authenticated session.
public struct AuthSession: Sendable, Hashable {
    public let userID: UserID
    public let email: String?
    public let expiresAt: Date?

    public init(userID: UserID, email: String? = nil, expiresAt: Date?) {
        self.userID = userID
        self.email = email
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
    /// No backend and no local auth configured (previews). The app runs on fixtures.
    case offline

    public var session: AuthSession? {
        if case let .signedIn(session) = self {
            return session
        }
        return nil
    }
}

public enum AuthError: Error, Sendable, Hashable, LocalizedError {
    case invalidEmail
    case weakPassword(minimumLength: Int)
    case emailAlreadyRegistered
    case invalidCredentials
    case notSignedIn
    /// The user backed out of a provider's sign-in sheet. Not an error worth showing.
    case cancelled
    case unavailable(reason: String)

    public var errorDescription: String? {
        switch self {
        case .invalidEmail: "That doesn't look like an email address."
        case let .weakPassword(minimumLength): "Use at least \(minimumLength) characters."
        case .emailAlreadyRegistered: "An account with this email already exists. Try signing in."
        case .invalidCredentials: "Email or password didn't match."
        case .notSignedIn: "You're not signed in."
        case .cancelled: "Sign-in was cancelled."
        case let .unavailable(reason): "Sign-in isn't available right now. \(reason)"
        }
    }
}

/// Why an account deletion did not happen. In every case nothing was deleted, on the server or on this device,
/// and the person can try again.
public enum AccountDeletionError: Error, Sendable, Hashable, LocalizedError {
    /// No connection to the server (or it timed out).
    case offline
    /// The server refused or failed. Not a reason to guess: the account is as it was.
    case failed
    case notSignedIn

    public var errorDescription: String? {
        switch self {
        case .offline:
            "You're offline, so nothing was deleted. Your account and everything on this device are exactly as they were. "
                + "Connect to the internet and try again."
        case .failed:
            "Something went wrong on our side, so nothing was deleted. Your account and everything on this device are "
                + "unchanged. Please try again in a moment."
        case .notSignedIn:
            "You're signed out, so there is nothing to delete from here. Sign in again to delete your account."
        }
    }
}

public enum AuthValidation {
    public static let minimumPasswordLength = 8

    public static func validate(email: String) throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@"), trimmed.contains("."), !trimmed.hasPrefix("@"),
              !trimmed.hasSuffix(".") else { throw AuthError.invalidEmail }
    }

    public static func validate(password: String) throws {
        guard password.count >= minimumPasswordLength else { throw AuthError.weakPassword(minimumLength: minimumPasswordLength) }
    }

    /// How many more characters a password needs before it meets the policy. Zero means it does.
    /// The sign-up form shows this as the person types, so the rule is never a surprise on submit.
    public static func charactersShort(password: String) -> Int {
        max(0, minimumPasswordLength - password.count)
    }

    public static func normalize(email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
