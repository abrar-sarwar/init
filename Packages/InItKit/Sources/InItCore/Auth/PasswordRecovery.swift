import Foundation

/// Resets a forgotten email password with a one-time code sent by email. A code, not a link: the app has no
/// universal links, so the person types the code where they already are.
public protocol PasswordRecovering: Sendable {
    /// Emails a one-time code. Says nothing about whether the address has an account.
    func sendRecoveryCode(to email: String) async throws
    /// Checks the code, sets the new password and returns the signed-in session.
    func resetPassword(email: String, code: String, newPassword: String) async throws -> AuthSession
}

public enum PasswordRecoveryError: Error, Equatable, Sendable, LocalizedError {
    case invalidEmail
    case invalidCode
    case expiredCode
    case weakPassword(minimumLength: Int)
    case tooManyRequests
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .invalidEmail: "That doesn't look like an email address."
        case .invalidCode: "That code didn't match. Check the latest email and try again."
        case .expiredCode: "That code has expired. Send a new one."
        case let .weakPassword(minimumLength): "Use at least \(minimumLength) characters."
        case .tooManyRequests: "Too many tries. Wait a minute, then try again."
        case .unavailable: "Password reset isn't available right now. Please try again later."
        }
    }
}

public enum RecoveryCode {
    /// Supabase email codes are 6 digits by default and can be configured up to 10.
    public static func normalized(_ raw: String) -> String? {
        let digits = raw.filter(\.isNumber)
        return (6 ... 10).contains(digits.count) && digits.count == raw.filter { !$0.isWhitespace }.count ? digits : nil
    }
}

/// Confirms a new email account with the code from its confirmation email, in the app (no web page, no link).
public protocol SignUpConfirming: Sendable {
    /// Checks the code and returns the signed-in session.
    func confirmSignUp(email: String, code: String) async throws -> AuthSession
    /// Sends the confirmation email again.
    func resendSignUpCode(to email: String) async throws
}
