import Foundation
import InItCore
import Testing
@testable import InItFeatures

/// A scripted stand-in for the recovery service. Test double only.
private actor ScriptedRecovery: PasswordRecovering {
    var sentTo: [String] = []
    var resets: [(String, String, String)] = []
    var sendResult: Result<Void, PasswordRecoveryError> = .success(())
    var resetResult: Result<AuthSession, PasswordRecoveryError> = .failure(.invalidCode)

    func script(send: Result<Void, PasswordRecoveryError>? = nil, reset: Result<AuthSession, PasswordRecoveryError>? = nil) {
        if let send {
            sendResult = send
        }
        if let reset {
            resetResult = reset
        }
    }

    func sendRecoveryCode(to email: String) async throws {
        sentTo.append(email)
        try sendResult.get()
    }

    func resetPassword(email: String, code: String, newPassword: String) async throws -> AuthSession {
        resets.append((email, code, newPassword))
        return try resetResult.get()
    }
}

@MainActor
@Suite("Password reset")
struct PasswordResetTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    @Test("without a backend the reset isn't offered")
    func unavailableWithoutService() {
        #expect(!PasswordResetViewModel(service: nil).isAvailable)
    }

    @Test("sends a code to the normalized email and moves to the code step")
    func sendsCode() async {
        let service = ScriptedRecovery()
        let start = start
        let model = PasswordResetViewModel(service: service, email: "  Friend@Example.com ", now: { start })
        await model.sendCode()
        #expect(model.step == .code)
        #expect(await service.sentTo == ["friend@example.com"])
        #expect(model.secondsUntilResend(at: start) == PasswordResetViewModel.resendInterval)
        #expect(model.secondsUntilResend(at: start.addingTimeInterval(61)) == 0)
    }

    @Test("a second code waits for the resend interval")
    func resendWaits() async {
        let service = ScriptedRecovery()
        let start = start
        let model = PasswordResetViewModel(service: service, email: "a@b.co", now: { start })
        await model.sendCode()
        await model.sendCode()
        #expect(await service.sentTo.count == 1)
    }

    @Test("an invalid email sends nothing")
    func invalidEmail() async {
        let service = ScriptedRecovery()
        let model = PasswordResetViewModel(service: service, email: "not-an-email")
        #expect(!model.canSendCode)
        await model.sendCode()
        #expect(await service.sentTo.isEmpty)
        #expect(model.step == .email)
    }

    @Test("reset needs a 6-10 digit code and a policy-length password")
    func resetGate() {
        let model = PasswordResetViewModel(service: ScriptedRecovery(), email: "a@b.co")
        model.code = "12345"
        model.newPassword = "longenough"
        #expect(!model.canReset)
        model.code = "123 456"
        #expect(model.canReset)
        model.newPassword = "short"
        #expect(!model.canReset)
        model.code = "12a456"
        model.newPassword = "longenough"
        #expect(!model.canReset)
    }

    @Test("a successful reset returns the session and clears the secrets")
    func resetSucceeds() async {
        let service = ScriptedRecovery()
        let session = AuthSession(userID: UserID(), email: "a@b.co", expiresAt: nil)
        await service.script(reset: .success(session))
        let model = PasswordResetViewModel(service: service, email: "a@b.co")
        await model.sendCode()
        model.code = "654321"
        model.newPassword = "new-password"
        let result = await model.reset()
        #expect(result == session)
        #expect(model.code.isEmpty && model.newPassword.isEmpty)
        let resets = await service.resets
        #expect(resets.count == 1 && resets[0].1 == "654321")
    }

    @Test("a wrong or expired code explains itself and keeps the step")
    func resetFails() async {
        let service = ScriptedRecovery()
        await service.script(reset: .failure(.expiredCode))
        let model = PasswordResetViewModel(service: service, email: "a@b.co")
        await model.sendCode()
        model.code = "111111"
        model.newPassword = "new-password"
        #expect(await model.reset() == nil)
        #expect(model.errorMessage == PasswordRecoveryError.expiredCode.errorDescription)
        #expect(model.step == .code)
    }

    @Test("rate limiting is reported plainly")
    func rateLimited() async {
        let service = ScriptedRecovery()
        await service.script(send: .failure(.tooManyRequests))
        let model = PasswordResetViewModel(service: service, email: "a@b.co")
        await model.sendCode()
        #expect(model.errorMessage == PasswordRecoveryError.tooManyRequests.errorDescription)
        #expect(model.step == .email)
    }
}
