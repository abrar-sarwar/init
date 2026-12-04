import Foundation
import InItConfiguration
import InItCore
import Supabase

/// `AuthRepository` backed by Supabase Auth (email + password). Sessions are persisted by the SDK.
/// Tokens are never logged or surfaced.
public struct SupabaseAuthRepository: AuthRepository {
    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func currentState() async -> AuthState {
        do {
            return try await .signedIn(Self.map(client.auth.session))
        } catch {
            // No network to refresh an expired token is not a sign-out: keep the stored session so the person stays
            // in their account offline; requests refresh it once the connection is back.
            if Self.isConnectivity(error), let stored = client.auth.currentSession {
                return .signedIn(Self.map(stored))
            }
            return .signedOut
        }
    }

    static func isConnectivity(_ error: any Error) -> Bool {
        if let url = error as? URLError {
            return [
                .notConnectedToInternet,
                .networkConnectionLost,
                .timedOut,
                .cannotFindHost,
                .cannotConnectToHost,
                .dnsLookupFailed,
                .internationalRoamingOff,
                .dataNotAllowed
            ].contains(url.code)
        }
        return (error as NSError).domain == NSURLErrorDomain
    }

    public func signUp(email: String, password: String) async throws -> AuthSession {
        try AuthValidation.validate(email: email)
        try AuthValidation.validate(password: password)
        do {
            let response = try await client.auth.signUp(email: AuthValidation.normalize(email: email), password: password)
            if let session = response.session {
                return Self.map(session)
            }
            // Email confirmation is on: no session until the emailed code is entered in the app.
            throw InItCore.AuthError.confirmationRequired(email: AuthValidation.normalize(email: email))
        } catch let error as InItCore.AuthError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    public func signIn(email: String, password: String) async throws -> AuthSession {
        do {
            return try await Self.map(client.auth.signIn(email: AuthValidation.normalize(email: email), password: password))
        } catch {
            // An account that never entered its confirmation code: send a fresh code and ask for it.
            if case .confirmationRequired = Self.map(error) {
                let address = AuthValidation.normalize(email: email)
                try? await client.auth.resend(email: address, type: .signup)
                throw InItCore.AuthError.confirmationRequired(email: address)
            }
            throw Self.map(error)
        }
    }

    public func signIn(with credential: FederatedCredential) async throws -> AuthSession {
        let provider: OpenIDConnectCredentials.Provider = switch credential.provider {
        case .google: .google
        case .apple: .apple
        }
        do {
            // Supabase verifies the token's signature, audience and nonce server-side, creates the user
            // on first sign-in, and links identities that share a verified email.
            return try await Self.map(client.auth.signInWithIdToken(credentials: OpenIDConnectCredentials(
                provider: provider, idToken: credential.idToken, accessToken: credential.accessToken, nonce: credential.rawNonce
            )))
        } catch {
            throw Self.map(error)
        }
    }

    public func signOut() async throws {
        try await client.auth.signOut()
    }

    /// Deletes the signed-in account on the server (`delete_my_account`, migration 0025), then ends every session.
    /// The server call is the only step that can fail the operation; nothing local is touched here beyond the
    /// SDK's own stored session, and only after the server has confirmed. The caller wipes the rest.
    public func deleteAccount() async throws {
        let userID: UserID
        let api: PostgrestClient
        do {
            userID = try await UserID(client.auth.session.user.id)
            api = try await SupabaseRPC(client: client, configuration: configuration).database(userID)
        } catch {
            throw Self.deletionError(error, signedOutIsKnown: true)
        }
        do {
            // True when this call deleted the account, false when a retry found it already gone. Both are done. The
            // session is NOT checked afterwards: deleting the account is what ends it, so a check would report
            // "signed out" for a deletion that succeeded.
            let params: [String: RPCValue] = [:]
            let _: Bool = try await api.rpc("delete_my_account", params: params).execute().value
        } catch {
            throw Self.deletionError(error, signedOutIsKnown: false)
        }
        // Best effort: the account no longer exists, so its tokens are already dead. A global sign-out asks the
        // server to end any other session too; the local one then clears the SDK's stored (Keychain) session even
        // when that request cannot be made.
        try? await client.auth.signOut(scope: .global)
        try? await client.auth.signOut(scope: .local)
    }

    /// - Parameter signedOutIsKnown: `true` while looking up the session, before anything was sent (so "unauthorized" means
    ///   nothing was deleted); `false` once the request was sent, where an "unauthorized" answer means the account is
    ///   probably gone (`probablyDeleted`) rather than that the person was signed out.
    static func deletionError(_ error: any Error, signedOutIsKnown: Bool) -> AccountDeletionError {
        if (error as NSError).domain == NSURLErrorDomain {
            return .offline
        }
        let unauthorized: Bool = {
            if case RepositoryError.unauthorized = error {
                return true
            }
            if let postgrest = error as? PostgrestError, let code = postgrest.code {
                return code.hasPrefix("PGRST30") || code == "401"
            }
            if let http = error as? HTTPError {
                return http.response.statusCode == 401
            }
            return false
        }()
        if unauthorized {
            return signedOutIsKnown ? .notSignedIn : .probablyDeleted
        }
        if signedOutIsKnown, String(describing: error).lowercased().contains("session") {
            return .notSignedIn
        }
        return .failed
    }

    private static func map(_ session: Session) -> AuthSession {
        AuthSession(userID: UserID(session.user.id), email: session.user.email, expiresAt: Date(timeIntervalSince1970: session.expiresAt))
    }

    private static func map(_ error: any Error) -> InItCore.AuthError {
        let text = String(describing: error).lowercased()
        if text.contains("email_not_confirmed") || text.contains("email not confirmed") {
            return .confirmationRequired(email: "")
        }
        if text.contains("already registered") || text.contains("already exists") {
            return .emailAlreadyRegistered
        }
        if text.contains("invalid login") || text.contains("invalid credentials") {
            return .invalidCredentials
        }
        return .unavailable(reason: "The sign-in service returned an error.")
    }
}

// MARK: - Email confirmation (code)

extension SupabaseAuthRepository: SignUpConfirming {
    public func confirmSignUp(email: String, code: String) async throws -> AuthSession {
        guard let token = RecoveryCode.normalized(code) else { throw PasswordRecoveryError.invalidCode }
        do {
            let response = try await client.auth.verifyOTP(email: AuthValidation.normalize(email: email), token: token, type: .signup)
            guard let session = response.session else { throw PasswordRecoveryError.unavailable }
            return Self.map(session)
        } catch let error as PasswordRecoveryError {
            throw error
        } catch {
            throw Self.recoveryError(error)
        }
    }

    public func resendSignUpCode(to email: String) async throws {
        do {
            try await client.auth.resend(email: AuthValidation.normalize(email: email), type: .signup)
        } catch {
            throw Self.recoveryError(error)
        }
    }
}

// MARK: - Phone (SMS one-time code)

extension SupabaseAuthRepository: PhoneAuthenticating {
    /// Asks Supabase Auth to text a one-time code. Requires a phone provider (Twilio, MessageBird,
    /// Vonage or TextLocal) to be configured for the project: see docs/PHONE_AUTH_SETUP.md.
    public func requestCode(for number: PhoneNumber) async throws {
        do {
            try await client.auth.signInWithOTP(phone: number.e164, shouldCreateUser: true)
        } catch {
            throw Self.phoneError(error)
        }
    }

    public func verify(code: String, for number: PhoneNumber) async throws -> AuthSession {
        do {
            let response = try await client.auth.verifyOTP(phone: number.e164, token: code, type: .sms)
            guard let session = response.session else { throw PhoneAuthError.unavailable }
            return Self.map(session)
        } catch let error as PhoneAuthError {
            throw error
        } catch {
            throw Self.phoneError(error)
        }
    }

    /// The service's wording is read only to choose a message; it is never shown or logged.
    static func phoneError(_ error: any Error) -> PhoneAuthError {
        let text = String(describing: error).lowercased()
        if text.contains("rate limit") || text.contains("too many") || text.contains("over_sms_send_rate_limit") || text.contains("429") {
            return .tooManyRequests(retryAfter: nil)
        }
        if text.contains("expired") {
            return .expiredCode
        }
        if text.contains("invalid") && (text.contains("token") || text.contains("otp") || text.contains("code")) {
            return .invalidCode
        }
        if text.contains("invalid") && text.contains("phone") {
            return .invalidNumber
        }
        if text.contains("provider") || text.contains("sms") && text.contains("disabled") || text.contains("unsupported phone provider") {
            return .notConfigured
        }
        return .unavailable
    }
}

// MARK: - Forgotten password (emailed one-time code)

extension SupabaseAuthRepository: PasswordRecovering {
    /// Needs the project's "Reset password" email template to include `{{ .Token }}` (see docs/FRIENDS_BETA.md).
    public func sendRecoveryCode(to email: String) async throws {
        do {
            try AuthValidation.validate(email: email)
        } catch {
            throw PasswordRecoveryError.invalidEmail
        }
        do {
            try await client.auth.resetPasswordForEmail(email)
        } catch {
            throw Self.recoveryError(error)
        }
    }

    public func resetPassword(email: String, code: String, newPassword: String) async throws -> AuthSession {
        guard newPassword.count >= AuthValidation.minimumPasswordLength else {
            throw PasswordRecoveryError.weakPassword(minimumLength: AuthValidation.minimumPasswordLength)
        }
        let session: Session
        do {
            let response = try await client.auth.verifyOTP(email: email, token: code, type: .recovery)
            guard let verified = response.session else { throw PasswordRecoveryError.unavailable }
            session = verified
        } catch let error as PasswordRecoveryError {
            throw error
        } catch {
            throw Self.recoveryError(error)
        }
        do {
            try await client.auth.update(user: UserAttributes(password: newPassword))
        } catch {
            throw Self.recoveryError(error)
        }
        return Self.map(session)
    }

    /// The service's wording is read only to choose a message; it is never shown or logged.
    static func recoveryError(_ error: any Error) -> PasswordRecoveryError {
        let text = String(describing: error).lowercased()
        if text.contains("rate limit") || text.contains("too many") || text.contains("429") {
            return .tooManyRequests
        }
        if text.contains("expired") {
            return .expiredCode
        }
        if text.contains("weak") || text.contains("password should") {
            return .weakPassword(minimumLength: AuthValidation.minimumPasswordLength)
        }
        if text.contains("invalid") || text.contains("otp") || text.contains("token") {
            return .invalidCode
        }
        return .unavailable
    }
}
