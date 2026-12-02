import Foundation
import InItCore
import Observation

/// Signing in with a phone number: the number, then the code that was texted to it.
///
/// The code is checked by the sign-in service and nowhere else; it is never kept after it is sent
/// on. This model only decides what the screen shows, counts down until another code may be asked
/// for, and limits how often one can be asked for so a screen can't be used to flood a phone with
/// messages (the service applies its own limits too).
@MainActor
@Observable
public final class PhoneSignInViewModel {
    public enum Step: Equatable, Sendable { case number, code }

    /// How long to wait between two codes.
    public static let resendInterval = 60
    /// Codes that can be asked for from one screen before it rests for a while.
    public static let maximumSends = 5
    /// How long it rests.
    public static let restSeconds: TimeInterval = 15 * 60
    /// Wrong codes allowed before a new one has to be asked for.
    public static let maximumWrongCodes = 5
    /// Digits in a code (set by the project's SMS OTP length; see docs/PHONE_AUTH_SETUP.md).
    public static let codeLength = 6

    public var country: PhoneCountry
    public var nationalNumber = "" {
        didSet {
            let formatted = PhoneNumber.formatAsTyped(nationalNumber, country: country)
            if country.dialCode == "1", formatted != nationalNumber {
                nationalNumber = formatted
            }
            errorMessage = nil
        }
    }

    public var code = "" {
        didSet {
            let digits = String(code.filter { $0.isNumber && $0.isASCII }.prefix(Self.codeLength))
            if digits != code {
                code = digits
            }
            if oldValue != code {
                errorMessage = nil
            }
        }
    }

    public private(set) var step: Step = .number
    public private(set) var number: PhoneNumber?
    public private(set) var errorMessage: String?
    public private(set) var isWorking = false
    /// Seconds until another code may be asked for. 0 when it may.
    public private(set) var resendRemaining = 0

    private let service: (any PhoneAuthenticating)?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Double) async -> Void
    private var sends = 0
    private var restingUntil: Date?
    private var wrongCodes = 0
    private var countdown: Task<Void, Never>?

    public init(
        service: (any PhoneAuthenticating)?,
        region: String? = Locale.current.region?.identifier,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        self.service = service
        country = PhoneCountry.country(forRegion: region)
        self.now = now
        self.sleep = sleep
    }

    /// Whether this build can send a code at all.
    public var isAvailable: Bool {
        service != nil
    }

    /// The number as typed, if it can be a real one in the chosen country.
    public var parsedNumber: PhoneNumber? {
        PhoneNumber.parse(nationalNumber, country: country)
    }

    public var canSend: Bool {
        isAvailable && !isWorking && parsedNumber != nil && !isResting
    }

    public var canVerify: Bool {
        !isWorking && code.count == Self.codeLength && wrongCodes < Self.maximumWrongCodes
    }

    public var canResend: Bool {
        isAvailable && !isWorking && resendRemaining == 0 && !isResting
    }

    private var isResting: Bool {
        guard let restingUntil else { return false }
        if now() >= restingUntil {
            self.restingUntil = nil
            sends = 0
            return false
        }
        return true
    }

    // MARK: Actions

    /// Sends the first code, or a new one to the same number.
    public func sendCode() async {
        guard let parsed = parsedNumber, canSend else {
            if parsedNumber == nil {
                errorMessage = PhoneAuthError.invalidNumber.errorDescription
            }
            return
        }
        await send(to: parsed)
    }

    public func resend() async {
        guard canResend, let number else { return }
        await send(to: number)
    }

    private func send(to target: PhoneNumber) async {
        guard let service else {
            errorMessage = PhoneAuthError.notConfigured.errorDescription
            return
        }
        guard sends < Self.maximumSends else {
            restingUntil = now().addingTimeInterval(Self.restSeconds)
            errorMessage = PhoneAuthError.tooManyRequests(retryAfter: Self.restSeconds).errorDescription
            return
        }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await service.requestCode(for: target)
            sends += 1
            number = target
            wrongCodes = 0
            code = ""
            step = .code
            startCountdown()
        } catch let error as PhoneAuthError {
            errorMessage = error.errorDescription
            if case .tooManyRequests = error {
                startCountdown()
            }
        } catch {
            errorMessage = PhoneAuthError.unavailable.errorDescription
        }
    }

    /// Checks the code. Returns the session on success; the caller signs the person in with it.
    public func verify() async -> AuthSession? {
        guard let service, let number, canVerify else { return nil }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let session = try await service.verify(code: code, for: number)
            countdown?.cancel()
            code = ""
            return session
        } catch let error as PhoneAuthError {
            // Clear the field first: editing the code clears any message, and this one must stay.
            code = ""
            if error == .invalidCode {
                wrongCodes += 1
                errorMessage = wrongCodes >= Self.maximumWrongCodes
                    ? "That's too many wrong codes. Ask for a new one."
                    : error.errorDescription
            } else {
                errorMessage = error.errorDescription
            }
            return nil
        } catch {
            errorMessage = PhoneAuthError.unavailable.errorDescription
            return nil
        }
    }

    /// Back to the number, to fix a typo.
    public func editNumber() {
        countdown?.cancel()
        step = .number
        code = ""
        errorMessage = nil
    }

    private func startCountdown() {
        countdown?.cancel()
        resendRemaining = Self.resendInterval
        let sleep = sleep
        countdown = Task { [weak self] in
            while let self, resendRemaining > 0 {
                await sleep(1)
                guard !Task.isCancelled else { return }
                resendRemaining -= 1
            }
        }
    }
}
