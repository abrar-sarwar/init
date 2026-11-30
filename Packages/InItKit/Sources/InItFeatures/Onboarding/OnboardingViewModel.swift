import Foundation
import InItCore
import InItDesignSystem
import Observation

/// Onboarding's state and rules. The view draws scenes; Milo's reactions come from
/// `MiloInteractionEngine`; everything that validates, saves or signs in happens here, against the
/// real repositories. Nothing in this flow is a mock-up: the goal you make is a goal, the look you
/// pick is saved on your profile.
@MainActor
@Observable
public final class OnboardingViewModel {
    public enum HandleStatus: Equatable, Sendable { case idle, checking, available, taken, invalid, unverifiable }

    /// A haptic or flourish to play once. The counter makes repeated identical ones distinct.
    public struct Pulse<Value: Sendable & Hashable>: Sendable, Hashable {
        public let value: Value
        public let count: Int
    }

    // MARK: State

    public private(set) var scene: OnboardingScene = .meetMilo
    public private(set) var isLoaded = false
    public var displayName = ""
    public var handle = ""
    public private(set) var handleStatus: HandleStatus = .idle
    public var useProviderPhoto = true
    public private(set) var photoURL: URL?
    /// In the order they were picked.
    public private(set) var interests: [GoalCategory] = []
    public private(set) var suggestion: GoalSuggestion?
    public private(set) var commitment: Double = 0
    public var customGoalTitle = ""
    /// The goal created in the first-goal scene. A real goal in the goal repository.
    public private(set) var goal: Goal?
    /// The person asked to replace the goal they saved; the picker is open again until they
    /// confirm a replacement or decide to keep it.
    public private(set) var isChangingGoal = false
    public private(set) var appearance: MiloAppearance = .default
    public private(set) var participation: ParticipationPreference?
    public private(set) var isWorking = false
    public private(set) var errorMessage: String?

    // MARK: Milo

    public let animator: MiloAnimator
    public private(set) var line = ""
    /// Which of the scene's opening lines is showing.
    public private(set) var dialogueIndex = 0
    public private(set) var haptic: Pulse<MiloHaptic>?
    public private(set) var flourish: Pulse<MiloFlourish>?
    private var engine = MiloInteractionEngine()
    private var pulseCount = 0

    private let dependencies: AppDependencies
    private let session: SessionController
    private var lastCheckedHandle: String?

    public init(dependencies: AppDependencies, session: SessionController, reduceMotion: Bool = false) {
        self.dependencies = dependencies
        self.session = session
        animator = MiloAnimator(resting: .happy, reduceMotion: reduceMotion)
    }

    // MARK: Derived

    public var style: MiloStyle {
        MiloStyle(appearance)
    }

    public var identityHint: IdentityHint? {
        session.identityHint
    }

    /// The picture shown and saved: one the person picked wins over the sign-in provider's.
    public var avatarURL: URL? {
        photoURL ?? (useProviderPhoto ? session.identityHint?.avatarURL : nil)
    }

    /// Stores a picked picture through the media repository. Optional: skipping it is fine.
    public func setPhoto(data: Data) async {
        do {
            photoURL = try await dependencies.media.store(data, kind: .avatar, fileExtension: "jpg", ownerID: dependencies.currentUserID)
            errorMessage = nil
        } catch {
            errorMessage = (error as? MediaError)?.errorDescription ?? "Couldn't use that picture. You can add one later from your profile."
        }
    }

    public func removePhoto() {
        photoURL = nil
    }

    public var initials: String {
        let parts = displayName.split(separator: " ").prefix(2).compactMap(\.first)
        return parts.isEmpty ? "?" : parts.map { String($0).uppercased() }.joined()
    }

    public var firstName: String? {
        MiloInteractionEngine.firstName(from: displayName)
    }

    /// Starter goals for the interests that were explicitly picked.
    public var suggestions: [GoalSuggestion] {
        GoalSuggestionCatalog.suggestions(for: interests, limit: 8)
    }

    public var commitmentSummary: String? {
        suggestion.map { $0.summary(for: commitment) }
    }

    /// Lines the current scene opens with.
    public var openingLineCount: Int {
        MiloScript.opening(scene).count
    }

    public var hasMoreDialogue: Bool {
        dialogueIndex + 1 < openingLineCount
    }

    public var canContinue: Bool {
        switch scene {
        case .meetMilo, .personalize, .circles, .ready: true
        // The username must have passed a real availability check. "Checking" is not "available".
        case .name: !displayName.trimmingCharacters(in: .whitespaces).isEmpty && handleStatus == .available
        case .interests: !interests.isEmpty
        // A first goal is encouraged, never required.
        case .firstGoal: true
        case .participation: participation != nil
        }
    }

    public var canGoBack: Bool {
        scene.previous != nil
    }

    /// A suggested commitment is on screen, waiting for a yes. The main button then accepts it.
    public var isChoosingCommitment: Bool {
        scene == .firstGoal && suggestion != nil
    }

    /// What the main button says in each scene.
    public var continueTitle: String {
        switch scene {
        case .meetMilo: "Let's grow"
        case .firstGoal: isChoosingCommitment ? "Sounds good" : (goal == nil ? "Skip for now" : "Continue")
        case .personalize: appearance == .default ? "Keep me as I am" : "Looks good"
        case .ready: "Let's get InIt"
        default: "Continue"
        }
    }

    // MARK: Lifecycle

    /// Restores an interrupted onboarding, or starts at the beginning.
    public func start() async {
        guard !isLoaded else { return }
        if let draft = await dependencies.onboardingDrafts.draft(for: dependencies.currentUserID) {
            displayName = draft.displayName
            handle = draft.handle
            useProviderPhoto = draft.useProviderPhoto
            photoURL = draft.photoURL
            interests = draft.interests
            appearance = dependencies.cosmetics.portable(draft.appearance)
            participation = draft.participation
            if let id = draft.goalID, let saved = try? await dependencies.goals.goal(id: id), saved.ownerID == dependencies.currentUserID {
                goal = saved
            }
            scene = draft.resumeScene
        }
        prefillFromSignIn()
        isLoaded = true
        enter(scene)
    }

    /// Offers what sign-in already told us. Everything stays editable, and nothing typed is overwritten.
    private func prefillFromSignIn() {
        if displayName.isEmpty, let name = session.identityHint?.displayName {
            displayName = name
        }
        if handle.isEmpty {
            let fromEmail = session.phase.session?.email.flatMap(UserProfile.suggestedHandle(from:))
            handle = session.identityHint?.suggestedHandle ?? fromEmail ?? ""
        }
    }

    private func enter(_ next: OnboardingScene) {
        scene = next
        dialogueIndex = 0
        errorMessage = nil
        apply(engine.handle(.sceneAppeared(next)))
        if next == .firstGoal, let goal {
            line = "\(goal.title). That's a good place to start."
        }
    }

    private func saveDraft() async {
        let draft = OnboardingDraft(
            scene: scene,
            displayName: displayName,
            handle: handle,
            useProviderPhoto: useProviderPhoto,
            photoURL: photoURL,
            interests: interests,
            goalID: goal?.id,
            appearance: appearance,
            participation: participation,
            updatedAt: dependencies.dateProvider.now()
        )
        await dependencies.onboardingDrafts.save(draft, for: dependencies.currentUserID)
    }

    // MARK: Milo

    private func apply(_ reaction: MiloReaction) {
        if let text = reaction.line {
            line = text
        }
        animator.react(MiloAnimationState(cue: reaction.cue.rawValue))
        pulseCount += 1
        if let kind = reaction.haptic {
            haptic = Pulse(value: kind, count: pulseCount)
        }
        if let kind = reaction.flourish {
            flourish = Pulse(value: kind, count: pulseCount)
        }
    }

    /// Steps through a scene's opening lines. Returns false when there was nothing more to say.
    @discardableResult
    public func advanceDialogue() -> Bool {
        guard hasMoreDialogue else { return false }
        dialogueIndex += 1
        apply(engine.handle(.dialogueAdvanced(scene, line: dialogueIndex)))
        return true
    }

    /// Jumps to a scene's last opening line (skipping an intro animation).
    public func finishDialogue() {
        guard hasMoreDialogue else { return }
        dialogueIndex = openingLineCount - 1
        apply(engine.handle(.dialogueAdvanced(scene, line: dialogueIndex)))
    }

    // MARK: Navigation

    public func back() {
        guard let previous = scene.previous else { return }
        enter(previous)
        Task { await saveDraft() }
    }

    /// The main button. Moves on when the scene's requirement is met; finishes on the last scene.
    public func advance() async {
        guard !isWorking else { return }
        if isChoosingCommitment {
            await confirmGoal()
            return
        }
        guard canContinue else {
            apply(engine.handle(.validationFailed(blockedReason)))
            return
        }
        if scene == .ready {
            await finish()
            return
        }
        apply(engine.handle(.continuePressed(scene)))
        guard let next = scene.next else { return }
        enter(next)
        await saveDraft()
    }

    private var blockedReason: String {
        switch scene {
        case .name:
            if displayName.trimmingCharacters(in: .whitespaces).isEmpty {
                return "Tell me what to call you first."
            }
            return switch handleStatus {
            case .taken: MiloScript.usernameTaken
            case .invalid, .idle: MiloScript.usernameInvalid
            case .checking: MiloScript.usernameChecking
            case .unverifiable: MiloScript.usernameUnverifiable
            case .available: ""
            }
        case .interests: return MiloScript.noInterests
        case .participation: return "Pick whichever feels right. You can change it any time."
        default: return ""
        }
    }

    // MARK: Name

    /// Called once the name field has been still for a moment.
    public func nameSettled() {
        guard scene == .name else { return }
        let reaction = engine.handle(.nameEntered(displayName))
        // Don't talk over the username check.
        if reaction.line != nil, handleStatus != .checking {
            apply(reaction)
        }
    }

    public func sanitizeHandle() {
        let cleaned = String(handle.lowercased().filter { "abcdefghijklmnopqrstuvwxyz0123456789_.".contains($0) }.prefix(20))
        if cleaned != handle {
            handle = cleaned
        }
    }

    /// Validates the username against the profile repository. A username is only ever reported as
    /// available after that check succeeds; a failed check is reported as unverifiable.
    public func checkHandle() async {
        let candidate = handle
        guard !candidate.isEmpty else {
            handleStatus = .idle
            lastCheckedHandle = nil
            return
        }
        guard UserProfile.isValidHandle(candidate) else {
            handleStatus = .invalid
            report(.usernameRejected(.invalid), for: candidate)
            return
        }
        handleStatus = .checking
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, candidate == handle else { return }
        do {
            let available = try await dependencies.profiles.isHandleAvailable(candidate, excluding: dependencies.currentUserID)
            guard !Task.isCancelled, candidate == handle else { return }
            handleStatus = available ? .available : .taken
            report(available ? .usernameValidated(candidate) : .usernameRejected(.taken), for: candidate)
        } catch {
            guard !Task.isCancelled, candidate == handle else { return }
            handleStatus = .unverifiable
            report(.usernameRejected(.unverifiable), for: candidate)
        }
    }

    /// Milo comments on a username once, not on every re-check of the same one.
    private func report(_ event: OnboardingEvent, for candidate: String) {
        guard scene == .name, lastCheckedHandle != "\(candidate)|\(handleStatus)" else { return }
        lastCheckedHandle = "\(candidate)|\(handleStatus)"
        apply(engine.handle(event))
    }

    // MARK: Interests

    public func toggleInterest(_ category: GoalCategory) {
        if let index = interests.firstIndex(of: category) {
            interests.remove(at: index)
            apply(engine.handle(.interestDeselected(category, total: interests.count)))
        } else {
            interests.append(category)
            apply(engine.handle(.interestSelected(category, total: interests.count)))
        }
    }

    // MARK: First goal

    public func choose(_ picked: GoalSuggestion) {
        suggestion = picked
        commitment = picked.suggested
        apply(engine.handle(.commitmentSuggested(summary: picked.summary(for: picked.suggested))))
    }

    /// Shapes something the person typed. Asks Milo's provider for a proposal (the offline rules by
    /// default, a model when one is configured) and falls back to a small daily commitment.
    public func proposeCustomGoal() async {
        let title = customGoalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            apply(engine.handle(.validationFailed("Type what you'd like to do and I'll help shape it.")))
            return
        }
        isWorking = true
        defer { isWorking = false }
        animator.react(.thinking)
        let context = MiloContext(displayName: displayName, interests: interests, goals: [], now: dependencies.dateProvider.now())
        let reply = try? await dependencies.miloProvider.reply(to: "I want to \(title)", history: [], context: context)
        var shaped = reply?.proposal.map(GoalSuggestion.init(proposal:)) ?? .custom(title: title, category: interests.first ?? .other)
        // Their words, not ours.
        shaped.title = title
        choose(shaped)
    }

    public func stepCommitment(_ direction: Int) {
        guard let suggestion else { return }
        let next = suggestion.stepped(from: commitment, by: direction)
        guard next != commitment else { return }
        commitment = next
        apply(engine.handle(.commitmentChanged(summary: suggestion.summary(for: next))))
    }

    public func clearSuggestion() {
        suggestion = nil
        apply(engine.handle(.goalCleared))
    }

    /// Creates the goal for real. Changing your mind edits the same goal instead of leaving a stray one.
    public func confirmGoal() async {
        guard let suggestion, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        var candidate = suggestion.makeGoal(ownerID: dependencies.currentUserID, amount: commitment, now: dependencies.dateProvider.now())
        if let goal {
            candidate = Goal(
                id: goal.id,
                ownerID: goal.ownerID,
                title: candidate.title,
                category: candidate.category,
                target: candidate.target,
                createdAt: goal.createdAt
            )
        }
        do {
            try await dependencies.goals.save(candidate)
            goal = candidate
            self.suggestion = nil
            isChangingGoal = false
            customGoalTitle = ""
            errorMessage = nil
            apply(engine.handle(.goalSaved(title: candidate.title)))
            await saveDraft()
        } catch {
            errorMessage = "Couldn't save that goal. Check your connection and try again."
            apply(MiloReaction(cue: .concerned, haptic: .warning))
        }
    }

    /// A goal made in the full editor counts just the same.
    public func adopt(_ saved: Goal) {
        goal = saved
        suggestion = nil
        isChangingGoal = false
        apply(engine.handle(.goalSaved(title: saved.title)))
        Task { await saveDraft() }
    }

    /// Lets the person pick again. The goal stays until they confirm a replacement.
    public func changeGoal() {
        suggestion = nil
        isChangingGoal = true
        apply(engine.handle(.goalCleared))
    }

    /// Changed their mind about changing: the saved goal stands as it is.
    public func keepGoal() {
        guard let goal else { return }
        suggestion = nil
        isChangingGoal = false
        apply(engine.handle(.goalSaved(title: goal.title)))
    }

    // MARK: Personalise

    /// A short, free starter selection. The full wardrobe is one tap away after onboarding.
    public static let starterIDs: [CosmeticSlot: [String]] = [
        .bodyColor: ["matcha", "peach", "lilac", "sky", "butter", "berry", "oat", "cocoa"],
        .expression: ["auto", "happy", "curious", "excited", "focused"],
        .accessory: ["none", "glasses", "headphones", "bow", "scarf", "leaf"],
        .hat: ["none", "beanie", "cap", "flower"],
        .outfit: ["classic", "gym", "scholar", "explorer", "cozy"],
    ]

    public static let starterSlots: [CosmeticSlot] = [.bodyColor, .accessory, .hat, .outfit, .expression]

    /// Starter pieces that are free for everyone. Earned and seasonal pieces are left for the wardrobe.
    public func starterItems(in slot: CosmeticSlot) -> [CosmeticItem] {
        (Self.starterIDs[slot] ?? []).compactMap { dependencies.cosmetics.item(slot, $0) }.filter { $0.unlock == .free }
    }

    public func isWearing(_ item: CosmeticItem) -> Bool {
        appearance[item.slot] == item.id
    }

    public func wear(_ item: CosmeticItem) {
        guard item.unlock == .free else { return }
        var next = appearance
        if isWearing(item), !item.isDefault, item.slot != .bodyColor, item.slot != .expression {
            next[item.slot] = item.slot.defaultID
        } else {
            dependencies.cosmetics.equip(item, on: &next)
        }
        guard next != appearance else { return }
        appearance = next
        apply(engine.handle(.cosmeticEquipped(slot: item.slot, id: next[item.slot], name: item.name)))
    }

    public func resetLook() {
        guard appearance != .default else { return }
        appearance = .default
        apply(MiloReaction(line: "Back to basics. A classic.", cue: .relaxed, haptic: .selection))
    }

    // MARK: Participation

    public func choose(_ preference: ParticipationPreference) {
        guard participation != preference else { return }
        participation = preference
        apply(engine.handle(.participationSelected(preference)))
    }

    // MARK: Finish

    private func finish() async {
        isWorking = true
        defer { isWorking = false }
        var profile = UserProfile(
            id: dependencies.currentUserID,
            handle: handle,
            displayName: displayName.trimmingCharacters(in: .whitespaces),
            avatarURL: avatarURL,
            interests: interests,
            participation: participation,
            onboardingCompletedAt: dependencies.dateProvider.now()
        )
        // Only free pieces can be chosen here, and the catalog drops anything that doesn't fit together.
        profile.miloAppearance = dependencies.cosmetics.sanitized(
            appearance,
            owned: [],
            earned: [],
            now: dependencies.dateProvider.now(),
            calendar: dependencies.engine.calendar
        )
        do {
            try await session.updateProfile(profile, keepingStoredMilo: false)
            await dependencies.onboardingDrafts.clear(for: dependencies.currentUserID)
            apply(engine.handle(.onboardingCompleted))
            // A beat for the send-off, skipped when motion is reduced.
            if !animator.reduceMotion {
                try? await Task.sleep(for: .milliseconds(700))
            }
            await session.completeOnboarding(with: profile)
        } catch {
            errorMessage = "Couldn't save your profile. Check your connection and try again."
            apply(MiloReaction(cue: .concerned, haptic: .warning))
        }
    }
}
