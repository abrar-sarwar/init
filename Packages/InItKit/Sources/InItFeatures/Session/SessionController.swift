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
    /// Name, email and photo offered by the identity provider on the most recent sign-in; prefills onboarding.
    public private(set) var identityHint: IdentityHint?
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var dependencies_: AppDependencies {
        dependencies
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
        await apply(state)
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
            await dependencies.tracking.store.bindAccount(nil)
            profile = nil
            phase = .signedOut
        case let .signedIn(session):
            await dependencies.reminders?.activate(for: session.userID)
            await dependencies.tracking.store.bindAccount(session.userID)
            profile = try? await dependencies.profiles.profile(for: session.userID)
            phase = (profile?.hasCompletedOnboarding ?? false) ? .ready(session) : .onboarding(session)
            if profile?.hasCompletedOnboarding == true {
                await reconcileFirstLeaf(for: session)
            }
        }
    }

    public func signUp(email: String, password: String) async {
        await perform { try await self.dependencies.auth.signUp(email: email, password: password) }
    }

    public func signIn(email: String, password: String) async {
        await perform { try await self.dependencies.auth.signIn(email: email, password: password) }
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
        } catch {
            errorMessage = "Couldn't sign in with \(provider.displayName). Please try again."
        }
    }

    /// A session obtained another way (a verified phone code) becomes the signed-in session, through
    /// the same path as every other way in.
    public func completeSignIn(with authSession: AuthSession) async {
        await apply(.signedIn(authSession))
    }

    private func perform(_ action: @escaping () async throws -> AuthSession) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let session = try await action()
            await apply(.signedIn(session))
        } catch let error as AuthError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Something went wrong. Please try again."
        }
    }

    public func signOut() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let leaving = phase.session?.userID
        try? await dependencies.auth.signOut()
        dependencies.identityProviders.forEach { $0.signOut() }
        if let leaving {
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
        do {
            try await dependencies.auth.deleteAccount()
        } catch let error as AccountDeletionError {
            return .failed(error.errorDescription ?? AccountDeletionError.failed.errorDescription ?? "")
        } catch {
            return .failed(AccountDeletionError.failed.errorDescription ?? "")
        }
        // The server confirmed. From here on nothing can bring the account back, so remove what this device holds:
        // goals, check-ins, achievements, rewards, Health and location data, onboarding draft, Wrapped choices,
        // Milo's look, and (through `apply`) reminders and the tracking binding.
        dependencies.identityProviders.forEach { $0.signOut() }
        if let leaving {
            await dependencies.dataWipers.wipeAfterDeletion(for: leaving)
        }
        identityHint = nil
        errorMessage = nil
        landingTab = nil
        await apply(.signedOut)
        return .deleted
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
    case failed(String)
    /// Another sign-in, sign-out or deletion was already running.
    case ignored
}

public extension SessionController.Phase {
    var session: AuthSession? {
        switch self {
        case let .onboarding(session), let .ready(session): session
        default: nil
        }
    }
}
