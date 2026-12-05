import Foundation
import InItCore
import Observation

/// Owns the signed-in state for the whole app and the profile that goes with it.
@MainActor
@Observable
public final class SessionController {
    public enum Phase: Sendable, Equatable {
        case loading
        case signedOut
        case onboarding(AuthSession)
        case ready(AuthSession)
        /// Signed in, but the profile couldn't be loaded (offline, server error). Never read as "not onboarded":
        /// finishing onboarding again would overwrite the real profile.
        case profileUnavailable(AuthSession)
        /// Preview/test builds without any auth: run as the fixture user.
        case offline
    }

    public private(set) var phase: Phase = .loading
    /// The First Leaf has been earned and is waiting to be claimed on its reveal.
    public private(set) var firstLeafPending = false
    /// Counts claims, so screens showing Milo reload his look when the leaf goes on.
    public private(set) var firstLeafRevision = 0
    public private(set) var profile: UserProfile?
    public private(set) var isBusy = false
    public private(set) var errorMessage: String?
    /// An email account waiting for the code from its confirmation email (sign-up with confirmation on).
    public var pendingConfirmationEmail: String?
    /// Name, email and photo offered by the identity provider on the most recent sign-in; prefills onboarding.
    public private(set) var identityHint: IdentityHint?
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var dependencies_: AppDependencies {
        dependencies
    }

    /// Phone sign-in is offered only when the backend can deliver codes (`SUPABASE_PHONE_AUTH`).
    public var offersPhoneSignIn: Bool {
        dependencies.phoneAuth != nil
    }

    /// A ways-in button is shown only for a provider this build can actually use.
    public func offers(_ provider: IdentityProvider) -> Bool {
        dependencies.identityProviders.contains { $0.provider == provider && $0.isConfigured }
    }

    /// Dependencies scoped to the signed-in user.
    public var scopedDependencies: AppDependencies {
        var deps = dependencies
        if let session = phase.session {
            deps.currentUserID = session.userID
        }
        return deps
    }

    public func refresh() async {
        let state = await dependencies.auth.currentState()
        await finishInterruptedDeletions(given: state)
        await apply(state)
    }

    /// A deletion that was started on this device but never finished here: the server may have removed the account
    /// while the answer was lost. With no session for that account any more (or another account signed in), the same
    /// wipe as after a confirmed deletion runs now. If the account is still signed in nothing was deleted: the mark just goes.
    private func finishInterruptedDeletions(given state: AuthState) async {
        let marker = dependencies.deletionMarker
        for user in await marker.pending() {
            var stillSignedIn = false
            switch state {
            case let .signedIn(session): stillSignedIn = session.userID == user
            case .offline: stillSignedIn = true
            case .signedOut: break
            }
            if !stillSignedIn {
                await dependencies.dataWipers.wipeAfterDeletion(for: user)
            }
            await marker.clear(user)
        }
    }

    private func apply(_ state: AuthState) async {
        switch state {
        case .offline:
            await dependencies.reminders?.activate(for: dependencies.currentUserID)
            await dependencies.tracking.store.bindAccount(dependencies.currentUserID)
            phase = .offline
            profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID)
        case .signedOut:
            await dependencies.reminders?.activate(for: nil)
            await dependencies.goalSync?.activate(for: nil)
            await dependencies.diagnostics?.setUser(nil)
            await dependencies.tracking.store.bindAccount(nil)
            profile = nil
            phase = .signedOut
        case let .signedIn(session):
            // Being able to sign in proves the account exists: an unfinished deletion mark for it no longer applies.
            await dependencies.deletionMarker.clear(session.userID)
            await dependencies.reminders?.activate(for: session.userID)
            await dependencies.diagnostics?.setUser(session.userID)
            await dependencies.tracking.store.bindAccount(session.userID)
            do {
                let loaded = try await dependencies.profiles.profile(for: session.userID)
                profile = loaded
                phase = loaded.hasCompletedOnboarding ? .ready(session) : .onboarding(session)
            } catch RepositoryError.notFound {
                // A new account: no profile yet.
                profile = nil
                phase = .onboarding(session)
            } catch {
                profile = nil
                phase = .profileUnavailable(session)
            }
            if profile?.hasCompletedOnboarding == true {
                await reconcileFirstLeaf(for: session)
            }
        }
    }

    /// A failure as its type and case only: never the message, which can hold an email address.
    static func label(_ error: any Error) -> String {
        let text = String(describing: error)
        let caseName = text.prefix { $0 != "(" && $0 != ":" && $0 != " " }
        return "\(type(of: error)).\(caseName) \((error as NSError).code)"
    }

    /// Tries the profile again after `.profileUnavailable`.
    public func retryProfile() async {
        guard case let .profileUnavailable(session) = phase, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await apply(.signedIn(session))
    }

    public func signUp(email: String, password: String) async {
        await perform(email: email) { try await self.dependencies.auth.signUp(email: email, password: password) }
    }

    public func signIn(email: String, password: String) async {
        await perform(email: email) { try await self.dependencies.auth.signIn(email: email, password: password) }
    }

    /// Whether this build can confirm an email account in the app.
    public var confirmsSignUpInApp: Bool {
        dependencies.signUpConfirmation != nil
    }

    /// The emailed code for `pendingConfirmationEmail`. Signs in on success; otherwise explains and keeps the screen.
    public func confirmSignUp(code: String) async {
        guard let email = pendingConfirmationEmail, let confirming = dependencies.signUpConfirmation, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let session = try await confirming.confirmSignUp(email: email, code: code)
            pendingConfirmationEmail = nil
            await apply(.signedIn(session))
        } catch {
            errorMessage = (error as? PasswordRecoveryError ?? .unavailable).errorDescription
            if (error as? PasswordRecoveryError) == .unavailable {
                await dependencies.diagnostics?.record(.error, area: "sign-up.confirm", detail: Self.label(error))
            }
        }
    }

    public func resendConfirmation() async {
        guard let email = pendingConfirmationEmail, let confirming = dependencies.signUpConfirmation else { return }
        do {
            try await confirming.resendSignUpCode(to: email)
            errorMessage = nil
        } catch {
            errorMessage = (error as? PasswordRecoveryError ?? .unavailable).errorDescription
        }
    }

    /// Native provider flow → token exchange. Cancelling is silent; everything else is explained.
    public func signIn(with provider: IdentityProvider) async {
        guard !isBusy else { return }
        guard let flow = dependencies.identityProviders.first(where: { $0.provider == provider }), flow.isConfigured else {
            errorMessage = "\(provider.displayName) sign-in isn't set up for this build yet. Use email for now."
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let credential = try await flow.signIn()
            let session: AuthSession
            do {
                session = try await dependencies.auth.signIn(with: credential)
            } catch {
                // Google may have cached the selected account before the backend rejected the token.
                flow.signOut()
                throw error
            }
            identityHint = credential.hint
            await apply(.signedIn(session))
        } catch AuthError.cancelled {
            // The user closed the sheet. Nothing to say.
        } catch let error as AuthError {
            errorMessage = error.errorDescription
            await dependencies.diagnostics?.record(.error, area: "sign-in.\(provider.rawValue)", detail: Self.label(error))
        } catch {
            errorMessage = "Couldn't sign in with \(provider.displayName). Please try again."
            await dependencies.diagnostics?.record(.error, area: "sign-in.\(provider.rawValue)", detail: Self.label(error))
        }
    }

    /// A session obtained another way (a verified phone code) becomes the signed-in session, through
    /// the same path as every other way in.
    public func completeSignIn(with authSession: AuthSession) async {
        await apply(.signedIn(authSession))
    }

    private func perform(email: String? = nil, _ action: @escaping () async throws -> AuthSession) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let session = try await action()
            await apply(.signedIn(session))
        } catch let AuthError.confirmationRequired(address) {
            // Not an error: the code screen takes over.
            pendingConfirmationEmail = address.isEmpty ? email : address
        } catch let error as AuthError {
            errorMessage = error.errorDescription
            // Wrong passwords and taken emails are the person's to fix; service failures are the owner's to know about.
            if case .unavailable = error {
                await dependencies.diagnostics?.record(.error, area: "sign-in.email", detail: Self.label(error))
            }
        } catch {
            errorMessage = "Something went wrong. Please try again."
            await dependencies.diagnostics?.record(.error, area: "sign-in.email", detail: Self.label(error))
        }
    }

    public func signOut() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let leaving = phase.session?.userID
        // While the session is still valid: this phone stops receiving the departing account's pushes.
        if let leaving, let token = await dependencies.systemNotifications?.currentPushToken() {
            try? await dependencies.notificationRemote?.unregisterDevice(token: token, viewer: leaving)
        }
        try? await dependencies.auth.signOut()
        dependencies.identityProviders.forEach { $0.signOut() }
        if let leaving {
            // Signing out after a deletion that failed is a choice to keep the account: no wipe is owed.
            await dependencies.deletionMarker.clear(leaving)
            // Health readings, saved places and visits belong to the person, not to whoever signs in next.
            await dependencies.dataWipers.wipeAfterSignOut(for: leaving)
        }
        identityHint = nil
        errorMessage = nil
        await apply(.signedOut)
    }

    /// Confirm (the sheet) -> server delete -> only on success, wipe this device -> welcome screen.
    ///
    /// The server is asked first and is the only step that can fail the operation. When it fails (offline,
    /// refused, signed out) nothing local is touched: the account, the data on this device and the session are
    /// exactly as they were, so there is never a half-deleted state and the person can try again. A second call
    /// while one is running does nothing.
    @discardableResult
    public func deleteAccount() async -> AccountDeletionOutcome {
        guard !isBusy else { return .ignored }
        isBusy = true
        defer { isBusy = false }
        let leaving = phase.session?.userID
        let marker = dependencies.deletionMarker
        // Written BEFORE the server is asked: if the server deletes the account but the answer is lost, the next launch
        // still knows this device owes a wipe for that account.
        if let leaving {
            await marker.markPending(leaving)
        }
        do {
            try await dependencies.auth.deleteAccount()
        } catch AccountDeletionError.probablyDeleted {
            // The request was sent and the server then no longer recognised the account: treat it as deleted.
            await finishDeletion(of: leaving)
            let note = AccountDeletionError.probablyDeleted.errorDescription ?? ""
            errorMessage = note // the welcome screen carries the note
            return .deletedUnconfirmed(note)
        } catch let error as AccountDeletionError {
            // Offline can still hide a deletion that went through, so that mark stays for the next launch to settle.
            // A refusal or a failure that never reached the account is final: nothing was deleted, the mark goes.
            if error != .offline, let leaving {
                await marker.clear(leaving)
            }
            return .failed(error.errorDescription ?? AccountDeletionError.failed.errorDescription ?? "")
        } catch {
            if let leaving {
                await marker.clear(leaving)
            }
            return .failed(AccountDeletionError.failed.errorDescription ?? "")
        }
        await finishDeletion(of: leaving)
        return .deleted
    }

    /// The server confirmed (or the account is as good as gone). From here nothing can bring the account back, so remove
    /// what this device holds, clear the mark and go to the welcome screen.
    private func finishDeletion(of leaving: UserID?) async {
        dependencies.identityProviders.forEach { $0.signOut() }
        if let leaving {
            await dependencies.dataWipers.wipeAfterDeletion(for: leaving)
            await dependencies.deletionMarker.clear(leaving)
        }
        identityHint = nil
        errorMessage = nil
        landingTab = nil
        await apply(.signedOut)
    }

    /// Show the new commitment on Today immediately after onboarding.
    /// Read once by the shell; every later launch opens on Today.
    public private(set) var landingTab: AppTab?

    /// Called by onboarding once the profile is complete.
    public func completeOnboarding(with profile: UserProfile) async {
        self.profile = profile
        landingTab = .today
        if case let .onboarding(session) = phase {
            phase = .ready(session)
            await reconcileFirstLeaf(for: session)
        }
    }

    /// - Parameter keepingStoredMilo: profile edits made elsewhere must not overwrite a look saved
    ///   by the wardrobe, so by default the stored look wins. Onboarding passes `false`, because
    ///   there the look in hand is the one the person just chose.
    public func updateProfile(_ profile: UserProfile, keepingStoredMilo: Bool = true) async throws {
        var merged = profile
        // The caller's copy may predate a wardrobe save; Milo's look is owned by `MiloLookModel`.
        if keepingStoredMilo, let stored = try? await dependencies.profiles.profile(for: profile.id) {
            merged.miloAppearance = stored.miloAppearance
        }
        try await dependencies.profiles.update(merged)
        self.profile = merged
    }

    /// Changes one picture of the signed-in person's profile (and nothing else), and shows it everywhere at once.
    public func setPicture(_ url: URL?, kind: MediaKind, for userID: UserID) async throws {
        try await dependencies.profiles.setPicture(url, kind: kind, for: userID)
        if profile?.id == userID {
            profile?.setPicture(url, kind: kind)
        }
    }

    // MARK: The First Leaf

    /// Works out whether the reveal is waiting, and gives the leaf to anyone who had it before it
    /// was a reward. Safe to run any number of times.
    private func reconcileFirstLeaf(for session: AuthSession) async {
        let repository = dependencies.achievements
        let earned = await repository.earned(for: session.userID)
        let owned = await repository.ownedCosmetics(for: session.userID)
        if FirstLeaf.needsGrandfathering(earned: earned, owned: owned) {
            await repository.record(
                [EarnedAchievement(achievementID: .firstLeaf, earnedAt: dependencies.dateProvider.now())],
                for: session.userID
            )
            await repository.grant([FirstLeaf.reward], to: session.userID)
            if var current = profile, (current.miloAppearance ?? MiloAppearance()).headLeafID != FirstLeaf.reward.id {
                // A profile that never chose a look is Milo as he always was, leaf included.
                var look = current.miloAppearance ?? MiloAppearance()
                look.headLeafID = FirstLeaf.reward.id
                current.miloAppearance = look
                try? await updateProfile(current, keepingStoredMilo: false)
            }
            firstLeafPending = false
            return
        }
        firstLeafPending = FirstLeaf.isPending(earned: earned, owned: owned)
    }

    /// Claims the leaf: records the achievement, grants the cosmetic and puts it on Milo. Each step
    /// is idempotent, so claiming twice, or replaying the reveal, changes nothing the second time.
    public func claimFirstLeaf() async {
        guard let session = phase.session else { return }
        let repository = dependencies.achievements
        await repository.record(
            [EarnedAchievement(achievementID: .firstLeaf, earnedAt: dependencies.dateProvider.now())],
            for: session.userID
        )
        await repository.grant([FirstLeaf.reward], to: session.userID)
        if var current = profile {
            var look = current.miloAppearance ?? MiloAppearance()
            look.headLeafID = FirstLeaf.reward.id
            current.miloAppearance = look
            try? await updateProfile(current, keepingStoredMilo: false)
        }
        firstLeafPending = false
        firstLeafRevision += 1
    }

    public func clearError() {
        errorMessage = nil
    }
}

/// What happened to a request to delete the account. `failed` carries the final wording for the person.
public enum AccountDeletionOutcome: Sendable, Equatable {
    case deleted
    /// The account is almost certainly deleted (the server stopped recognising it after the request was sent). The device
    /// was wiped like after a confirmed deletion; the text explains it.
    case deletedUnconfirmed(String)
    case failed(String)
    /// Another sign-in, sign-out or deletion was already running.
    case ignored
}

public extension SessionController.Phase {
    var session: AuthSession? {
        switch self {
        case let .onboarding(session), let .ready(session), let .profileUnavailable(session): session
        default: nil
        }
    }
}
