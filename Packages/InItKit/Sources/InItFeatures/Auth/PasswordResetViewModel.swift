import Foundation
import InItCore
import Observation

/// Forgotten password: the email, then the emailed code with a new password.
@MainActor
@Observable
public final class PasswordResetViewModel {
    public enum Step: Equatable, Sendable { case email, code }

    /// Seconds before another code may be sent.
    public static let resendInterval = 60

    public var email: String
    public var code = ""
    public var newPassword = ""
    public private(set) var step: Step = .email
    public private(set) var isBusy = false
    public private(set) var errorMessage: String?
    public private(set) var resendAvailableAt: Date?

    private let service: (any PasswordRecovering)?
    private let now: @Sendable () -> Date

    public init(service: (any PasswordRecovering)?, email: String = "", now: @escaping @Sendable () -> Date = { Date() }) {
        self.service = service
        self.email = email
        self.now = now
    }

    public var isAvailable: Bool {
        service != nil
    }

    public var canSendCode: Bool {
        !isBusy && (try? AuthValidation.validate(email: email)) != nil
    }

    public var charactersShort: Int {
        AuthValidation.charactersShort(password: newPassword)
    }

    public var canReset: Bool {
        !isBusy && RecoveryCode.normalized(code) != nil && charactersShort == 0
    }

    public func secondsUntilResend(at date: Date? = nil) -> Int {
        guard let resendAvailableAt else { return 0 }
        return max(0, Int((resendAvailableAt.timeIntervalSince(date ?? now())).rounded(.up)))
    }

    public func sendCode() async {
        guard let service, canSendCode, secondsUntilResend() == 0 else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await service.sendRecoveryCode(to: AuthValidation.normalize(email: email))
            resendAvailableAt = now().addingTimeInterval(TimeInterval(Self.resendInterval))
            step = .code
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    /// Returns the signed-in session when the password was changed; the caller signs the person in with it.
    public func reset() async -> AuthSession? {
        guard let service, canReset, let normalized = RecoveryCode.normalized(code) else { return nil }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let session = try await service.resetPassword(
                email: AuthValidation.normalize(email: email),
                code: normalized,
                newPassword: newPassword
            )
            code = ""
            newPassword = ""
            return session
        } catch {
            errorMessage = Self.message(for: error)
            return nil
        }
    }

    public func changeEmail() {
        step = .email
        code = ""
        errorMessage = nil
    }

    private static func message(for error: any Error) -> String {
        (error as? PasswordRecoveryError ?? .unavailable).errorDescription ?? ""
    }
}
