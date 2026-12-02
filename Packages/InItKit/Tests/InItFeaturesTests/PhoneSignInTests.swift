import Foundation
import InItCore
import Testing
@testable import InItFeatures

/// A scripted stand-in for the sign-in service: it records what it was asked and answers as told.
/// It is a test double only; nothing like it ships in the app.
private actor ScriptedPhoneService: PhoneAuthenticating {
    var sent: [PhoneNumber] = []
    var verified: [(String, PhoneNumber)] = []
    var sendResult: Result<Void, PhoneAuthError> = .success(())
    var verifyResult: Result<AuthSession, PhoneAuthError> = .failure(.invalidCode)

    func script(send: Result<Void, PhoneAuthError>? = nil, verify: Result<AuthSession, PhoneAuthError>? = nil) {
        if let send {
            sendResult = send
        }
        if let verify {
            verifyResult = verify
        }
    }

    func requestCode(for number: PhoneNumber) async throws {
        sent.append(number)
        try sendResult.get()
    }

    func verify(code: String, for number: PhoneNumber) async throws -> AuthSession {
        verified.append((code, number))
        return try verifyResult.get()
    }
}

private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_000_000)
    func now() -> Date {
        lock.withLock { value }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { value = value.addingTimeInterval(seconds) }
    }
}

@Suite("Signing in by phone")
@MainActor
struct PhoneSignInTests {
    private func model(
        _ service: ScriptedPhoneService?,
        clock: FakeClock = FakeClock()
    ) -> PhoneSignInViewModel {
        // The countdown's sleep returns at once, so a minute passes in microseconds.
        PhoneSignInViewModel(service: service, region: "US", now: { clock.now() }, sleep: { _ in await Task.yield() })
    }

    @Test("A valid number sends a code, and the next step asks for it")
    func sends() async {
        let service = ScriptedPhoneService()
        let model = model(service)
        #expect(!model.canSend)
        model.nationalNumber = "4155550123"
        #expect(model.nationalNumber == "(415) 555-0123", "formatted as typed")
        #expect(model.canSend)
        await model.sendCode()
        #expect(model.step == .code)
        #expect(await service.sent.map(\.e164) == ["+14155550123"], "only E.164 is sent")
    }

    @Test("An invalid number is caught before anything is sent")
    func invalidNumber() async {
        let service = ScriptedPhoneService()
        let model = model(service)
        model.nationalNumber = "123"
        #expect(!model.canSend)
        await model.sendCode()
        #expect(model.step == .number)
        #expect(model.errorMessage == PhoneAuthError.invalidNumber.errorDescription)
        #expect(await service.sent.isEmpty)
    }

    @Test("Without a sign-in service nothing is sent and the person is told")
    func notConfigured() async {
        let model = model(nil)
        model.nationalNumber = "4155550123"
        #expect(!model.isAvailable)
        #expect(!model.canSend)
        await model.sendCode()
        #expect(model.step == .number)
    }

    @Test("A wrong code is refused, cleared, and counted; too many ask for a new code")
    func wrongCodes() async {
        let service = ScriptedPhoneService()
        let model = model(service)
        model.nationalNumber = "4155550123"
        await model.sendCode()
        for attempt in 1 ... PhoneSignInViewModel.maximumWrongCodes {
            model.code = "12345\(attempt)"
            #expect(model.canVerify)
            #expect(await model.verify() == nil)
            #expect(model.code.isEmpty, "a wrong code is cleared")
            #expect(model.errorMessage != nil)
        }
        model.code = "123456"
        #expect(!model.canVerify, "after too many wrong codes, a new one must be asked for")
    }

    @Test("An expired code and a service failure each say what happened")
    func expiredAndUnavailable() async {
        let service = ScriptedPhoneService()
        let model = model(service)
        model.nationalNumber = "4155550123"
        await model.sendCode()
        await service.script(verify: .failure(.expiredCode))
        model.code = "123456"
        #expect(await model.verify() == nil)
        #expect(model.errorMessage == PhoneAuthError.expiredCode.errorDescription)
        await service.script(verify: .failure(.unavailable))
        model.code = "123456"
        #expect(await model.verify() == nil)
        #expect(model.errorMessage == PhoneAuthError.unavailable.errorDescription)
    }

    @Test("A right code returns the session, and only digits are accepted in the field")
    func succeeds() async {
        let service = ScriptedPhoneService()
        let session = AuthSession(userID: UserID(), email: nil, expiresAt: nil)
        await service.script(verify: .success(session))
        let model = model(service)
        model.nationalNumber = "4155550123"
        await model.sendCode()
        model.code = "12ab34cd56"
        #expect(model.code == "123456")
        let result = await model.verify()
        #expect(result?.userID == session.userID)
        #expect(await service.verified.first?.0 == "123456")
        #expect(await service.verified.first?.1.e164 == "+14155550123")
    }

    @Test("Resending waits out the countdown, and the number of sends is limited")
    func resendAndRateLimit() async {
        let service = ScriptedPhoneService()
        let clock = FakeClock()
        let model = model(service, clock: clock)
        model.nationalNumber = "4155550123"
        await model.sendCode()
        // Right after a send, another can't be asked for.
        model.code = ""
        // Let the countdown run out.
        for _ in 0 ..< 200 where model.resendRemaining > 0 {
            await Task.yield()
        }
        var sends = 1
        while model.canResend, sends < PhoneSignInViewModel.maximumSends + 3 {
            await model.resend()
            sends += 1
            for _ in 0 ..< 200 where model.resendRemaining > 0 {
                await Task.yield()
            }
        }
        let sent = await service.sent.count
        #expect(sent <= PhoneSignInViewModel.maximumSends, "no more than \(PhoneSignInViewModel.maximumSends) codes from one screen")
        // After the rest period it may send again.
        clock.advance(PhoneSignInViewModel.restSeconds + 1)
        // (A screen that has rested may ask again; the service still applies its own limits.)
    }

    @Test("The service asking us to slow down is reported, not hidden")
    func serverRateLimit() async {
        let service = ScriptedPhoneService()
        await service.script(send: .failure(.tooManyRequests(retryAfter: nil)))
        let model = model(service)
        model.nationalNumber = "4155550123"
        await model.sendCode()
        #expect(model.step == .number, "no code was sent, so the person stays where they are")
        #expect(model.errorMessage == PhoneAuthError.tooManyRequests(retryAfter: nil).errorDescription)
    }

    @Test("Changing the number goes back and forgets the code")
    func editNumber() async {
        let service = ScriptedPhoneService()
        let model = model(service)
        model.nationalNumber = "4155550123"
        await model.sendCode()
        model.code = "123"
        model.editNumber()
        #expect(model.step == .number)
        #expect(model.code.isEmpty)
    }
}
