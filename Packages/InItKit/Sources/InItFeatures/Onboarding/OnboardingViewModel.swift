import Foundation
import InItCore
import InItDesignSystem
import Observation

/// Onboarding's state and rules. The view draws scenes; Milo's reactions come from
/// `MiloInteractionEngine`; everything that validates, saves or signs in happens here, against the
/// real repositories. Nothing in this flow is a mock-up: the goal you make is a goal, and the
/// Apple Health request is the system's own (or a labelled stand-in in development previews).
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
    public var useProviderPhoto = false
    public private(set) var photoURL: URL?
    /// In the order they were picked.
    public private(set) var interests: [GoalCategory] = [] {
        didSet { reconcileLeafSlots() }
    }

    /// The place on the stem each picked interest's leaf grows from. A leaf keeps its slot until
    /// its interest is deselected, so picking or removing others never moves it; a freed slot is the
    /// next one handed out. Rebuilt in pick order when a draft is resumed.
    public private(set) var leafSlots: [GoalCategory: Int] = [:] {
        didSet { reconcilePeaSlots() }
    }

    private func reconcileLeafSlots() {
        var slots = leafSlots.filter { interests.contains($0.key) }
        var taken = Set(slots.values)
        for category in interests where slots[category] == nil {
            var slot = 0
            while taken.contains(slot) {
                slot += 1
            }
            slots[category] = slot
            taken.insert(slot)
        }
        if slots != leafSlots {
            leafSlots = slots
        }
    }

    public private(set) var suggestion: GoalSuggestion?
    public private(set) var commitment: Double = 0
    public var customGoalTitle = ""
    /// The goal created in the first-goal scene. A real goal in the goal repository.
    public private(set) var goals: [Goal] = [] {
        didSet { reconcilePeaSlots() }
    }

    /// The first commitment (the one Apple Health tracking and older code paths refer to).
    public var goal: Goal? {
        goals.first
    }

    /// How many commitments onboarding takes: enough to start with, few enough to keep.
    public static let maximumCommitments = 8

    public private(set) var peaSlots: [GoalID: Int] = [:]

    /// The commitment being adjusted in the stepper, when it is one already added.
    public private(set) var editingGoalID: GoalID?

    private func reconcilePeaSlots() {
        var assigned: [GoalID: Int] = [:]
        var used: [Int: Set<Int>] = [:]
        // A pea keeps its place when that place is still free at its leaf.
        for goal in goals {
            let anchor = peaAnchor(for: goal) ?? -1
            if let kept = peaSlots[goal.id], !(used[anchor] ?? []).contains(kept) {
                assigned[goal.id] = kept
                used[anchor, default: []].insert(kept)
            }
        }
        // The rest take the lowest free place at their leaf.
        for goal in goals where assigned[goal.id] == nil {
            let anchor = peaAnchor(for: goal) ?? -1
            var index = 0
            while (used[anchor] ?? []).contains(index) {
                index += 1
            }
            assigned[goal.id] = index
            used[anchor, default: []].insert(index)
        }
        if assigned != peaSlots {
            peaSlots = assigned
        }
    }

    /// The leaf a commitment's pea hangs beside: the one for its own interest, or, when that
    /// interest isn't one of the person's picks, the first leaf. `nil` when there are no leaves.
    func peaAnchor(for goal: Goal) -> Int? {
        leafSlots[goal.category] ?? leafSlots.values.min()
    }

    /// The person asked to replace the goal they saved; the picker is open again until they
    /// confirm a replacement or decide to keep it.
    public private(set) var isChangingGoal = false
    public private(set) var healthStatus: TrackingAuthorization?
    public private(set) var canConnectAppleHealth = false
    public var useHealthForGoal = false
    /// The Apple Health step was answered ("Connect" or "Maybe later"). Saved with the draft so a
    /// resumed onboarding can tell having passed the step from never having seen it.
    public private(set) var answeredAppleHealth = false
    /// Milo's look. Onboarding doesn't ask for one (the wardrobe does, later); this only carries a
    /// look chosen in an earlier build's draft through to the profile.
    public private(set) var appearance: MiloAppearance = .default
    public private(set) var participation: ParticipationPreference?
    public private(set) var isWorking = false
    public private(set) var errorMessage: String?

    // MARK: Milo

    public let animator: MiloAnimator
    public private(set) var line = ""
    /// Which of the scene's opening lines is showing.
    public private(set) var dialogueIndex = 0
    /// Whether the ending (the flourish, then the time-lapse) has begun.
    public private(set) var endingHasBegun = false
    /// Seconds of the ending that have played while the app was in the foreground. Time spent in
    /// the background never counts, so leaving the app can neither skip nor shorten the sequence.
    private var endingActiveSeconds: Double = 0
    /// When the app last became active during the ending. `nil` while inactive.
    private var endingResumedAt: Date?

    /// How far into the ending we are, counting only time the app was active. In DEBUG builds a
    /// launch argument can freeze it at a chosen second for frame-by-frame review.
    public func endingElapsed(now: Date = Date()) -> Double {
        #if DEBUG
            if let held = debugEndingOverride {
                return held
            }
            if let frozen = Self.debugEndingTime {
                return frozen
            }
        #endif
        return endingActiveSeconds + (endingResumedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    /// The app became active or inactive. The ending pauses and resumes from the same position.
    public func endingSceneActivity(isActive: Bool, now: Date = Date()) {
        guard endingHasBegun else { return }
        if isActive {
            if endingResumedAt == nil {
                endingResumedAt = now
            }
        } else if let resumed = endingResumedAt {
            endingActiveSeconds += max(0, now.timeIntervalSince(resumed))
            endingResumedAt = nil
        }
    }

    /// Debug builds only: UI tests that don't exercise the tour and the leaf reveal turn them off.
    static var skipsTour: Bool {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("--ui-test-no-tour")
        #else
            false
        #endif
    }

    #if DEBUG
        /// Developer Tools' scrubber holds the ending at this second. Debug builds only; nothing in
        /// a release build can set or read it.
        public var debugEndingOverride: Double?
        /// `--ui-test-ending-time=7.4` holds the ending at 7.4 seconds. Debug builds only.
        static let debugEndingTime: Double? = ProcessInfo.processInfo.arguments
            .first { $0.hasPrefix("--ui-test-ending-time=") }
            .flatMap { Double($0.dropFirst("--ui-test-ending-time=".count)) }
    #endif
    public private(set) var haptic: Pulse<MiloHaptic>?
    public private(set) var flourish: Pulse<MiloFlourish>?
    var firstGoalID: GoalID {
        GoalID(StableID.uuid("onboarding.first-goal|\(dependencies.currentUserID.description)"))
    }

    private var engine = MiloInteractionEngine()
    private var pulseCount = 0

    private let dependencies: AppDependencies
    private let session: SessionController
    private let firstScene: OnboardingScene
    private var lastCheckedHandle: String?

    public init(
        dependencies: AppDependencies,
        session: SessionController,
        reduceMotion: Bool = false,
        initialScene: OnboardingScene = .meetMilo
    ) {
        scene = initialScene
        firstScene = initialScene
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

    /// A broad outcome the person typed ("I want to lose weight"). While set, the ideas are Milo's supporting
    /// commitments for it instead of the interest starters. Nothing is added until the person adds one.
    public private(set) var objective: GoalObjective?
    /// The words the objective was recognised in. They stay the first idea, so the person can always add their own goal.
    private var objectiveTitle = ""
    /// A similar commitment the person was already told about; confirming again adds this one alongside it.
    private var acknowledgedSimilarID: GoalID?

    /// Starter goals for the interests that were explicitly picked, or the commitments for a typed objective.
    public var suggestions: [GoalSuggestion] {
        if let objective {
            let own = objective.healthKind.map { $0.commitment.adopting(words: objectiveTitle) }
                ?? .custom(title: objectiveTitle, category: interests.first ?? .other)
            return [own] + objective.commitments
        }
        return GoalSuggestionCatalog.suggestions(for: interests, limit: 8)
    }

    /// Goes back to the ideas for the person's interests.
    public func clearObjective() {
        objective = nil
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
        // Apple Health never blocks: connecting is optional, and so is having Health at all.
        case .meetMilo, .appleHealth, .circles, .friends, .habit, .ready: true
        // The username must have passed a real availability check. "Checking" is not "available".
        case .name: !displayName.trimmingCharacters(in: .whitespaces).isEmpty
        case .username: handleStatus == .available
        case .interests: !interests.isEmpty
        // A first goal is encouraged, never required.
        case .firstGoal: true
        // Retired: how to grow is chosen inside `circles`, and it is optional there.
        case .participation: true
        }
    }

    public var canGoBack: Bool {
        scene.previous != nil && scene != firstScene && scene != .ready
    }

    /// A suggested commitment is on screen, waiting for a yes. The main button then accepts it.
    public var isChoosingCommitment: Bool {
        scene == .firstGoal && suggestion != nil
    }

    /// What the main button says in each scene.
    public var continueTitle: String {
        switch scene {
        case .meetMilo: "Let's grow"
        case .firstGoal: isChoosingCommitment ? (isStreakSuggestion ? "Add to goals" : "Sounds good") :
            (goals.isEmpty ? "Skip for now" : "Continue")
        // "Later" only makes sense where there is something to connect to.
        case .appleHealth: (isAppleHealthUnavailable || healthCategories.isEmpty) ? "Continue" : "Maybe later"
        case .circles, .participation: "I'm ready"
        case .ready: "I'm InIt"
        default: "Continue"
        }
    }

    // MARK: The garden

    /// The circles scene has played its arrival once. Coming back to it shows the finished picture.
    public private(set) var hasSeenCircles = false

    public func circlesArrived() {
        hasSeenCircles = true
    }

    /// The garden as it stands, computed from what the person has actually done. Nothing in it is
    /// remembered separately, so it can't disagree with their answers.
    public var garden: GardenState {
        let leaves = interests.map { OnboardingArt.leaf(for: $0, slot: leafSlots[$0] ?? -1) }
        var state = GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: 0))
        guard scene.index >= OnboardingScene.interests.index else { return state }
        state.leaves = leaves
        state.growth = GardenState.growth(forSlots: state.leaves.map(\.slot))
        guard scene.index >= OnboardingScene.firstGoal.index else { return state }
        state.peas = goals.map { goal in
            GardenState.Pea(
                id: goal.id.description,
                anchorSlot: peaAnchor(for: goal),
                index: peaSlots[goal.id] ?? 0,
                accent: OnboardingArt.accent(for: goal.category)
            )
        }
        // A commitment is a pea on the plant, nothing else: the stem is exactly as tall as its
        // leaves need, with no support stick or bud that nobody asked for.
        guard scene.index >= OnboardingScene.circles.index else { return state }
        // Who else is in the garden follows how the person wants to grow, and changes with it.
        state.gathering = switch participation {
        case nil: .none
        case .independently: .alone
        case .withFriends: .friends
        case .findCommunity: .circle
        }
        if scene == .ready {
            state.hasPod = true
        }
        return state
    }

    // MARK: Rhythm

    /// Which days a daily commitment is on. Weekly commitments are counted over the week and need
    /// no days picked.
    public enum Rhythm: String, CaseIterable, Sendable, Identifiable {
        case everyDay
        case weekdays
        case chosenDays
        case everyFewDays

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .everyDay: "Every day"
            case .weekdays: "Weekdays"
            case .chosenDays: "Pick days"
            case .everyFewDays: "Every few days"
            }
        }
    }

    public var rhythm: Rhythm = .everyDay {
        didSet {
            if rhythm == .weekdays {
                rhythmDays = [2, 3, 4, 5, 6]
            }
        }
    }

    /// Calendar weekdays (1 is Sunday) the commitment is on, for `.chosenDays` and `.weekdays`.
    public var rhythmDays: Set<Int> = [2, 4, 6]
    public var rhythmInterval = 2

    /// Whether the commitment on screen is daily, so its days can be chosen.
    var isStreakSuggestion: Bool {
        if case .streak = suggestion?.style {
            return true
        }
        return false
    }

    public var asksForRhythm: Bool {
        suggestion?.cadence == .daily && suggestion?.style == .standard
    }

    /// What the added list says about a commitment whose set-up is not an amount and a rhythm.
    public private(set) var commitmentNotes: [GoalID: String] = [:]

    public func toggleRhythmDay(_ weekday: Int) {
        if rhythmDays.contains(weekday) {
            guard rhythmDays.count > 1 else { return }
            rhythmDays.remove(weekday)
        } else {
            rhythmDays.insert(weekday)
        }
        rhythm = rhythmDays == [2, 3, 4, 5, 6] ? .weekdays : .chosenDays
    }

    /// The schedule the first goal is saved with: its days, and the time zone it was made in.
    var rhythmSchedule: GoalSchedule {
        let zone = TimeZone.autoupdatingCurrent.identifier
        guard asksForRhythm else { return GoalSchedule(timeZoneIdentifier: zone) }
        switch rhythm {
        case .everyDay: return GoalSchedule(timeZoneIdentifier: zone)
        case .weekdays, .chosenDays: return GoalSchedule(weekdays: rhythmDays, timeZoneIdentifier: zone)
        case .everyFewDays: return GoalSchedule(dayInterval: rhythmInterval, timeZoneIdentifier: zone)
        }
    }

    // MARK: Friends

    /// Contacts can be matched against InIt accounts here. Without a backend there is nothing to
    /// match against, so the step says so instead of offering a button that can't work.
    public var canFindFriends: Bool {
        dependencies.contactMatcher != nil
    }

    // MARK: Costume

    /// The outfit the first goal could earn one day, if one is tied to it. Shown, never given:
    /// it takes 30 days of consistency.
    public var costumeTrack: CostumeTrack? {
        goal.flatMap { dependencies.costumes.track(for: $0) }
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
            // Interests onboarding no longer offers can't be shown or taken back, so a draft drops them;
            // goals and profiles that already use those categories are not touched.
            interests = draft.interests.filter { !GoalCategory.retiredFromOnboarding.contains($0) }
            answeredAppleHealth = draft.answeredAppleHealth
            appearance = dependencies.cosmetics.portable(draft.appearance)
            participation = draft.participation
            if draft.scene.index >= OnboardingScene.firstGoal.index {
                let ids = draft.goalIDs.isEmpty ? [draft.goalID ?? firstGoalID] : draft.goalIDs
                var restored: [Goal] = []
                for id in ids {
                    // The same goals by id: resuming never makes a second copy of anything.
                    if let saved = try? await dependencies.goals.goal(id: id),
                       saved.ownerID == dependencies.currentUserID, !saved.isArchived,
                       !restored.contains(where: { $0.id == saved.id }) {
                        restored.append(saved)
                    }
                }
                goals = restored
            }
            scene = draft.resumeScene.index < firstScene.index ? firstScene : draft.resumeScene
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
        // A draft saved where "how to grow" used to be asked resumes where it is asked now.
        let next = next == .participation ? .circles : next
        scene = next
        if next == .ready, !endingHasBegun {
            endingHasBegun = true
            endingActiveSeconds = 0
            endingResumedAt = Date()
        }
        dialogueIndex = 0
        errorMessage = nil
        // Settle where Milo should be for this scene before his opening reaction starts, so the
        // reaction settles into the new pose and not the previous scene's.
        updateMiloResting()
        apply(engine.handle(.sceneAppeared(next)))
        if next == .appleHealth {
            healthStatus = nil
            canConnectAppleHealth = false
            useHealthForGoal = goals.contains { $0.trackingSource.flatMap(TrackingSource.source)?.permission == .health }
        }
        if next == .firstGoal, let goal {
            line = "\(goal.title). That's a good place to start."
        }
        updateMiloResting()
    }

    private func saveDraft() async {
        let draft = OnboardingDraft(
            scene: scene,
            displayName: displayName,
            handle: handle,
            useProviderPhoto: useProviderPhoto,
            photoURL: photoURL,
            interests: interests,
            goalID: goals.first?.id,
            goalIDs: goals.map(\.id),
            answeredAppleHealth: answeredAppleHealth,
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
        guard !isWorking, canGoBack, let previous = scene.previous else { return }
        enter(previous)
        Task { await saveDraft() }
    }

    /// The main button. Moves on when the scene's requirement is met; finishes on the last scene.
    public func advance() async {
        guard !isWorking else { return }
        if isChoosingCommitment {
            // "Sounds good" adds the commitment and returns to the list, so more can be added. The
            // next press of the same button (now "Continue") moves on.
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
        if scene == .appleHealth {
            // "Maybe later" is an answer too.
            answeredAppleHealth = true
        }
        enter(next)
        await saveDraft()
    }

    private var suitableTrackingSources: [TrackingSource] {
        guard let goal, goal.visibility == .private else { return [] }
        return TrackingImporter.suitableSources(metric: goal.target.metric, category: goal.category)
            .compactMap(TrackingSource.source)
    }

    public var suggestedHealthSource: TrackingSource? {
        goals.lazy.compactMap { self.healthSource(for: $0) }.first
    }

    /// The Apple Health reading that could count toward `goal`, when there is one and the goal is
    /// private (health data is never attached to something shared).
    private func healthSource(for goal: Goal) -> TrackingSource? {
        guard goal.visibility == .private else { return nil }
        return TrackingImporter.suitableSources(metric: goal.target.metric, category: goal.category)
            .compactMap(TrackingSource.source)
            .first { $0.permission == .health }
    }

    /// Turned on by the person on the Health step: also read when they were asleep. Off by default;
    /// never implied by choosing other commitments.
    public var wantsSleep = false

    /// The Health readings the chosen commitments use, one per commitment, before anything optional.
    var commitmentHealthSources: [TrackingSourceID] {
        goals.compactMap { healthSource(for: $0)?.id }
    }

    /// The optional Sleep row is offered unless a chosen commitment already is a sleep commitment
    /// (then sleep is simply one of its readings).
    public var offersOptionalSleep: Bool {
        !commitmentHealthSources.contains(TrackingRegistry.onboardingOptionalHealthSource)
    }

    /// The Health readings onboarding asks for: exactly what the chosen commitments use, plus sleep
    /// only when the person turned that row on. Never the whole set. Empty means no Health prompt.
    public var healthSourcesToRequest: [TrackingSourceID] {
        TrackingRegistry.onboardingHealthRequest(commitmentSources: commitmentHealthSources, includeSleep: wantsSleep)
    }

    /// How many of the chosen commitments Apple Health could count automatically.
    public var healthMatchCount: Int {
        goals.filter { healthSource(for: $0) != nil }.count
    }

    public var canUseFocusTimer: Bool {
        suitableTrackingSources.contains { $0.id == .focusTimer }
    }

    public func chooseFocusTimer() async {
        guard scene == .appleHealth, canUseFocusTimer, !isWorking else { return }
        isWorking = true
        let saved = await attachTracking(.focusTimer)
        isWorking = false
        if saved {
            await advance()
        }
    }

    private func attachTracking(_ source: TrackingSourceID, to id: GoalID? = nil) async -> Bool {
        guard let index = goals.firstIndex(where: { id == nil || $0.id == id }) else { return false }
        var updated = goals[index]
        if updated.trackingSource == source {
            return true
        }
        updated.tracking = .automaticWhenAuthorized
        updated.trackingSource = source
        updated.trackingSince = dependencies.dateProvider.now()
        do {
            try await dependencies.goals.save(updated)
            goals[index] = updated
            return true
        } catch {
            errorMessage = "Couldn't update your goal. Manual check-ins are still available."
            return false
        }
    }

    public var isHealthAuthorizationFixture: Bool {
        TrackingCoordinator(dependencies: dependencies).isHealthAuthorizationFixture
    }

    /// Apple Health can't be used here (no Health on this device, or it could not be reached),
    /// as opposed to a request that failed and can be tried again.
    public var isAppleHealthUnavailable: Bool {
        guard case .unavailable = healthStatus else { return false }
        return !canConnectAppleHealth
    }

    /// Why Apple Health can't be connected right now, in words for the screen.
    public var healthNotice: String? {
        guard case let .unavailable(reason) = healthStatus else { return nil }
        return canConnectAppleHealth
            ? "\(reason) Manual check-ins work either way."
            : "\(reason) You can keep going: manual check-ins and the focus timer work without it."
    }

    /// The Apple Health readings that would be asked for, in the order they are listed on screen:
    /// the chosen commitments' readings, plus sleep only when the person turned it on. Empty when
    /// everything is checked in by hand and nothing optional is on.
    public var healthCategories: [TrackingSource] {
        healthSourcesToRequest.compactMap(TrackingSource.source)
    }

    public func refreshHealthStatus() async {
        let status = await TrackingCoordinator(dependencies: dependencies).healthAuthorizationStatus()
        guard scene == .appleHealth, !isWorking, !Task.isCancelled else { return }
        healthStatus = status
        canConnectAppleHealth = status.canAsk || status == .requested
    }

    public func connectAppleHealth() async {
        guard scene == .appleHealth, !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        // Only the readings the chosen commitments could use are asked for. With none (everything
        // is checked in by hand) nothing is asked, and the step simply moves on.
        let sources = healthSourcesToRequest
        guard !sources.isEmpty else {
            answeredAppleHealth = true
            guard let next = scene.next else { return }
            enter(next)
            await saveDraft()
            return
        }
        let status = await coordinator.connectAppleHealth(for: sources)
        healthStatus = status
        guard status == .requested else { return }
        if useHealthForGoal {
            // Each commitment gets the reading that suits it; the others stay on manual check-ins.
            for goal in goals {
                if let source = healthSource(for: goal), await !attachTracking(source.id, to: goal.id) {
                    return
                }
            }
        }
        answeredAppleHealth = true
        guard let next = scene.next else { return }
        enter(next)
        // Milo confirms, then carries on with what the next scene opens with.
        apply(MiloReaction(line: [MiloScript.healthRequested, line].joined(separator: " "), cue: .happy))
        await saveDraft()
    }

    private var blockedReason: String {
        switch scene {
        case .name:
            "Tell me what to call you first."
        case .username:
            switch handleStatus {
            case .taken: MiloScript.usernameTaken
            case .invalid, .idle: MiloScript.usernameInvalid
            case .checking: MiloScript.usernameChecking
            case .unverifiable: MiloScript.usernameUnverifiable
            case .available: ""
            }
        case .interests: MiloScript.noInterests
        case .participation: "Pick whichever feels right. You can change it any time."
        default: ""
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
        guard scene == .username, lastCheckedHandle != "\(candidate)|\(handleStatus)" else { return }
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
        updateMiloResting()
    }

    /// While leaves are growing Milo sits and watches the plant between reactions, instead of
    /// idling: his attention is on what the person just grew. Elsewhere he is simply happy.
    private func updateMiloResting() {
        let watching = !interests.isEmpty && (scene == .interests || scene == .firstGoal)
        // On the Apple Health step Milo waters the tree he has been growing with the person.
        let tending = scene == .appleHealth || (scene == .circles && participation == .independently)
        animator.rest(in: tending ? .watering : (watching ? .watching : .happy))
    }

    // MARK: First goal

    public func choose(_ picked: GoalSuggestion) {
        suggestion = picked
        commitment = picked.suggested
        // Picking something already added edits it instead of adding a second copy.
        editingGoalID = goals.first { picked.matches(goalTitle: $0.title) }?.id
        if case let .streak(intro) = picked.style {
            // A streak is explained, not configured: Milo says what it is for.
            apply(MiloReaction(line: intro, cue: .encouraging, haptic: .light))
        } else {
            apply(engine.handle(.commitmentSuggested(summary: picked.summary(for: picked.suggested))))
        }
    }

    /// Titles compare without regard to case, spacing or punctuation, so "Read more" and "read  more."
    /// are one commitment.
    static func sameCommitment(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String {
            s.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        return key(a) == key(b) && !key(a).isEmpty
    }

    /// Ideas the person hasn't added yet.
    public var unaddedSuggestions: [GoalSuggestion] {
        suggestions.filter { idea in !goals.contains { Self.sameCommitment($0.title, idea.title) } }
    }

    /// The stable id for a commitment: the first keeps the id older builds used, the rest are derived
    /// from the person and the commitment, so asking for the same one twice finds the same goal.
    private func goalID(for suggestion: GoalSuggestion) -> GoalID {
        if goals.isEmpty {
            return firstGoalID
        }
        let key = suggestion.title.lowercased().filter { $0.isLetter || $0.isNumber }
        return GoalID(StableID.uuid("onboarding.goal|\(dependencies.currentUserID.description)|\(key)"))
    }

    /// Shapes something the person typed. Asks Milo's provider for a proposal (the offline rules by
    /// default, a model when one is configured) and falls back to a small daily commitment.
    public func proposeCustomGoal() async {
        let title = customGoalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            apply(engine.handle(.validationFailed("Type what you'd like to do and I'll help shape it.")))
            return
        }
        // An outcome, not a commitment: offer the habits that work toward it, and let the person pick.
        if let recognized = GoalObjective.recognize(title) {
            objective = recognized
            objectiveTitle = title
            customGoalTitle = ""
            apply(MiloReaction(line: recognized.intro, cue: .encouraging))
            return
        }
        isWorking = true
        defer { isWorking = false }
        animator.react(.thinking)
        let context = MiloContext(displayName: displayName, interests: interests, goals: [], now: dependencies.dateProvider.now())
        let reply = try? await dependencies.miloProvider.reply(to: "I want to \(title)", history: [], context: context)
        // Thinking was for the wait. It is a pose he holds until told otherwise, so tell him:
        // without this he keeps the thinking face through every scene that follows.
        animator.rest(in: .happy)
        var shaped = reply?.proposal.map(GoalSuggestion.init(proposal:)) ?? .custom(title: title, category: interests.first ?? .other)
        // Their words, not ours, unless an amount in them would disagree with the target (see `adopting(words:)`).
        shaped = shaped.adopting(words: title)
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
        editingGoalID = nil
        apply(engine.handle(.goalCleared))
    }

    /// Creates the commitment for real. Confirming one that is already added edits it, so changing
    /// your mind never leaves a stray goal, and resuming never makes a second one.
    public func confirmGoal() async {
        guard let suggestion, !isWorking else { return }
        let id = editingGoalID ?? goals.first { suggestion.matches(goalTitle: $0.title) }?.id ?? goalID(for: suggestion)
        let isNew = !goals.contains { $0.id == id }
        if isNew {
            // The same commitment under another name: say so once; confirming again keeps both (never merged).
            let candidate = Goal(
                id: id, ownerID: dependencies.currentUserID, title: suggestion.goalTitle(for: commitment),
                category: suggestion.category, target: suggestion.target(for: commitment)
            )
            if let similar = GoalSimilarity.similar(to: candidate, among: goals).first, similar.id != acknowledgedSimilarID {
                acknowledgedSimilarID = similar.id
                errorMessage = "That looks a lot like \u{201C}\(similar.title)\u{201D}, which you've already planted. Add it again to keep both."
                apply(MiloReaction(cue: .curious))
                return
            }
        }
        if isNew, goals.count >= Self.maximumCommitments {
            errorMessage = "That's plenty to start with. Remove one to add another."
            apply(MiloReaction(cue: .curious, haptic: .warning))
            return
        }
        isWorking = true
        defer { isWorking = false }
        let owner = dependencies.currentUserID
        let existing = try? await dependencies.goals.goal(id: id)
        let candidate = Goal(
            id: id,
            ownerID: owner,
            title: suggestion.goalTitle(for: commitment).trimmingCharacters(in: .whitespacesAndNewlines),
            category: suggestion.category,
            target: suggestion.target(for: commitment),
            createdAt: existing?.createdAt ?? dependencies.dateProvider.now(),
            schedule: rhythmSchedule
        )
        do {
            try await dependencies.goals.save(candidate)
            switch suggestion.style {
            case .streak: commitmentNotes[candidate.id] = "Every day · a streak"
            case .limit: commitmentNotes[candidate.id] = "Checked in each day"
            case .standard: commitmentNotes[candidate.id] = nil
            }
            upsert(candidate)
            self.suggestion = nil
            editingGoalID = nil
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

    private func upsert(_ goal: Goal) {
        if let index = goals.firstIndex(where: { $0.id == goal.id }) {
            goals[index] = goal
        } else {
            goals.append(goal)
        }
    }

    /// A goal made in the full editor counts just the same.
    public func adopt(_ saved: Goal) {
        upsert(saved)
        suggestion = nil
        editingGoalID = nil
        isChangingGoal = false
        apply(engine.handle(.goalSaved(title: saved.title)))
        Task { await saveDraft() }
    }

    /// Opens the picker to add another commitment. Everything already added stays.
    public func changeGoal() {
        suggestion = nil
        editingGoalID = nil
        isChangingGoal = true
        apply(engine.handle(.goalCleared))
    }

    /// Done adding: what is saved stands as it is.
    public func keepGoal() {
        guard let goal = goals.last else { return }
        suggestion = nil
        editingGoalID = nil
        isChangingGoal = false
        apply(engine.handle(.goalSaved(title: goal.title)))
    }

    /// Opens an added commitment in the stepper to change its amount or days.
    public func editCommitment(_ id: GoalID) {
        guard let goal = goals.first(where: { $0.id == id }) else { return }
        let amount = goal.target.metric == .duration ? goal.target.value / 60 : goal.target.value
        let known = GoalSuggestionCatalog.all.first { Self.sameCommitment($0.title, goal.title) }
        suggestion = known ?? GoalSuggestion(
            id: "edit-\(goal.id)",
            title: goal.title,
            category: goal.category,
            metric: goal.target.metric,
            cadence: goal.target.cadence,
            options: GoalSuggestion.options(for: goal.target.metric, around: amount),
            suggested: amount
        )
        commitment = amount
        editingGoalID = id
        isChangingGoal = false
    }

    /// Takes a commitment back. It was made during onboarding, so it is archived, not erased: a
    /// goal is never deleted behind the person's back, and adding it again brings the same one back.
    public func removeCommitment(_ id: GoalID) async {
        guard var goal = goals.first(where: { $0.id == id }), !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        goal.isArchived = true
        do {
            try await dependencies.goals.save(goal)
            goals.removeAll { $0.id == id }
            if goals.isEmpty {
                isChangingGoal = false
            }
            errorMessage = nil
            apply(engine.handle(.goalCleared))
            await saveDraft()
        } catch {
            errorMessage = "Couldn't remove that goal. Check your connection and try again."
        }
    }

    // MARK: Participation

    public func choose(_ preference: ParticipationPreference) {
        guard participation != preference else { return }
        participation = preference
        updateMiloResting()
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
        // The default look, unless an earlier build's draft carried one. The catalog keeps only free
        // pieces that fit together.
        profile.miloAppearance = dependencies.cosmetics.sanitized(
            appearance,
            owned: [],
            earned: [],
            now: dependencies.dateProvider.now(),
            calendar: dependencies.engine.calendar
        )
        do {
            // The First Leaf is earned by finishing: recorded before the profile is saved, so a
            // person is never left without it, and skipping the tour doesn't lose it.
            // (UI tests that aren't about the tour launch with `--ui-test-no-tour` and skip both.)
            if !Self.skipsTour {
                await dependencies.achievements.record(
                    [EarnedAchievement(achievementID: .firstLeaf, earnedAt: dependencies.dateProvider.now())],
                    for: dependencies.currentUserID
                )
                TutorialProgressStore().markDue(for: dependencies.currentUserID)
            }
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
