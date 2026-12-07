import Foundation
import InItCore
import InItDesignSystem
import Observation

/// Milo's place: your companion at home, and the conversation you have with him.
///
/// Milo only suggests. A goal he proposes exists only after you approve it, and nothing here can
/// change a goal, record progress or alter who sees what.
@MainActor
@Observable
public final class MiloViewModel {
    public internal(set) var messages: [MiloChatMessage] = []
    public private(set) var expression: MiloExpression = .happy
    public private(set) var isThinking = false
    /// When the current request started, so the screen can say honestly that it's taking a while.
    public private(set) var thinkingSince: Date?
    public var draft = ""
    /// Milo's one piece of advice for today, from the person's own goals and progress.
    public private(set) var advice: MiloSuggestion?
    /// Starter goals for the interests on the person's profile.
    public private(set) var suggestedGoals: [GoalSuggestion] = []
    /// True once the person has a goal of their own.
    public private(set) var hasGoals = false
    /// True once the person has said something: the screen then shows the conversation.
    public private(set) var isTalking = false
    public private(set) var firstName: String?
    /// Milo's growth stage, from what the person has really done. Never goes down.
    public private(set) var growth: MiloGrowth = .seed
    /// Wardrobe items owned and not opened yet.
    public private(set) var newWardrobeItems = 0
    /// A reaction to something that really happened, shown in place of the opener.
    public private(set) var reaction: PostedMiloReaction?
    public let animator: MiloAnimator
    private var profile: UserProfile?
    let dependencies: AppDependencies
    /// Challenge ideas the person kept for later, on this device.
    public private(set) var savedChallengeIdeas: [GroupChallengeProposal] = UserDefaultsSavedIdeas.load()
    private var started = false
    private var pendingApprovals: Set<UUID> = []
    private var activeReplyID: UUID?
    private var replyTask: Task<MiloReply, any Error>?
    /// The person's InIt AI choices. Off until they turn it on (and always off when the build has no AI).
    public private(set) var aiSettings: AISettings = .off
    /// A target change the person's own history suggests, waiting for their yes or no.
    public private(set) var adjustment: (suggestion: AccountabilityAdjustment, goal: Goal, message: String)?
    private var dismissedAdjustments: Set<String> = []
    /// What the person told Milo, and what InIt noticed (labelled as such in Milo's AI settings).
    public internal(set) var preferences: MiloPreferences = .none
    public internal(set) var patterns: [MiloPattern] = []
    /// Friends with a related, discoverable goal, by message, for shared-goal cards. A count only.
    public internal(set) var relatedFriends: [UUID: Int] = [:]
    /// Actions being carried out, so a double tap never runs one twice.
    var runningActions: Set<UUID> = []
    private var handledAdjustments: Set<String> = []
    /// Saved conversations on this device (newest first) and whether new ones are kept. See `MiloViewModel+History`.
    public internal(set) var savedConversations: [MiloSavedConversation] = []
    public internal(set) var savesConversations = true
    var conversationID = UUID()
    var conversationStartedAt: Date?
    @ObservationIgnored var saveTask: Task<Void, Never>?

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        animator = MiloAnimator(resting: .happy)
    }

    public var suggestions: [String] {
        MiloPersonality.starterPrompts
    }

    /// Whether replies come from a live model. When they don't, the screen says so.
    public var isLiveModel: Bool {
        dependencies.ai != nil && aiSettings.externalProcessing
    }

    /// Whether this build offers InIt AI at all (and so the AI settings).
    public var offersAI: Bool {
        dependencies.ai != nil
    }

    /// "InIt AI" or "Development mock (no AI model)".
    public var aiLabel: String? {
        dependencies.ai?.label
    }

    public func loadAISettings() async {
        guard let ai = dependencies.ai else {
            aiSettings = .off
            return
        }
        aiSettings = await (try? ai.settings.settings(for: dependencies.currentUserID)) ?? .off
        aiAccess = await ai.settings.access(for: dependencies.currentUserID)
    }

    /// The alpha allowlist status from the server (display only; the gateway enforces it).
    public private(set) var aiAccess: AIAccess = .unknown

    /// Not on the alpha allowlist: the screen says so instead of inviting the person to turn AI on.
    public var aiClosedForAccount: Bool {
        aiAccess == .notEnrolled
    }

    /// Saves the person's AI choices. Returns false if they could not be saved (nothing changes then).
    @discardableResult
    public func updateAISettings(_ settings: AISettings) async -> Bool {
        guard let ai = dependencies.ai else { return false }
        do {
            try await ai.settings.save(settings, for: dependencies.currentUserID)
            aiSettings = settings
            return true
        } catch {
            return false
        }
    }

    /// The first thing Milo says, shown at home before any conversation.
    public var opener: String {
        reaction?.reaction.line ?? messages.first { $0.role == .milo }?.text ?? "Hi! I'm Milo."
    }

    public func load() async {
        profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID)
        await loadAISettings()
        if started {
            await refreshConversations()
        }
        growth = await MiloGrowthCenter(dependencies: dependencies).refresh()
        newWardrobeItems = await dependencies.rewardGrants.newRewardIDs(for: dependencies.currentUserID).count
        if reaction == nil {
            reaction = await dependencies.miloReactions.take()
        }
        firstName = profile.flatMap { MiloInteractionEngine.firstName(from: $0.displayName) }
        let context = await makeContext()
        let goals = context.goals.map(\.goal)
        let snapshots = context.goals.map(\.snapshot)
        advice = await (try? dependencies.milo.suggestions(for: goals, snapshots: snapshots))?.first
        // A target change the person's own history supports, worked out by fixed rules (never by a model).
        adjustment = context.adjustments
            .first { !dismissedAdjustments.contains($0.id) && !handledAdjustments.contains($0.id) }
            .flatMap { suggestion in
                goals.first { $0.id == suggestion.goalID }.map {
                    (suggestion, $0, AdaptiveAccountability.message(for: suggestion, goal: $0))
                }
            }
        // Ideas come from interests the person chose, minus anything they already have a goal for.
        let existing = Set(goals.map { $0.title.lowercased() })
        hasGoals = !existing.isEmpty
        suggestedGoals = GoalSuggestionCatalog.suggestions(for: profile?.interests ?? [], limit: 6)
            .filter { !existing.contains($0.title.lowercased()) }
        guard !started else { return }
        started = true
        await restoreConversation()
        guard messages.isEmpty else { return } // a restored conversation keeps its own opening
        let name = context.displayName.split(separator: " ").first.map(String.init) ?? "there"
        let open = context.goals.filter { !$0.snapshot.isComplete }.count
        let opener = context.goals.isEmpty
            ? "Hi \(name), I'm Milo! Tell me something you want to get better at and I'll help you turn it into a goal."
            : "Hi \(name)! You've got \(open) \(open == 1 ? "thing" : "things") open right now. Want a plan for today?"
        messages.insert(MiloChatMessage(role: .milo, text: opener), at: 0)
        expression = MiloExpression(rawValue: dependencies.milo.mood(for: snapshots).rawValue) ?? .happy
        animator.rest(in: expression.animationState)
    }

    func makeContext(includeCommunities: Bool = false) async -> MiloContext {
        let now = dependencies.dateProvider.now()
        let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        var states: [MiloContext.GoalState] = []
        var adjustments: [AccountabilityAdjustment] = []
        var dueToday: Set<GoalID> = []
        let commitments = CommitmentCalendar(calendar: dependencies.engine.calendar)
        var allEntries: [GoalID: [ProgressEntry]] = [:]
        for goal in goals {
            let entries = await (try? dependencies.goals.entries(for: goal.id)) ?? []
            allEntries[goal.id] = entries
            states.append(.init(goal: goal, snapshot: dependencies.engine.snapshot(for: goal, entries: entries, asOf: now)))
            if let suggestion = AdaptiveAccountability.analyze(goal: goal, entries: entries, calendar: commitments, now: now) {
                adjustments.append(suggestion)
            }
            if goal.target.cadence != .daily || commitments.isScheduled(goal, on: now) {
                dueToday.insert(goal.id)
            }
        }
        let interests = profile?.interests ?? []
        let communities = includeCommunities ? await communityRecommendations(interests: interests, goals: goals) : []
        var context = MiloContext(
            displayName: profile?.displayName ?? "friend",
            interests: interests,
            goals: states,
            now: now,
            recommendedCommunities: communities
        )
        context.adjustments = adjustments
        context.dueToday = dueToday
        context.entries = allEntries
        // What Milo can help with, from what this build and this person actually have.
        let inCircles = await ((try? dependencies.circles.circles(containing: dependencies.currentUserID)) ?? []).isEmpty == false
        context.registry = MiloCapabilityRegistry(MiloAvailability(
            reminders: dependencies.reminders != nil,
            circles: true,
            sharedGoals: inCircles,
            focusSessions: true,
            achievements: true,
            automaticTracking: true,
            preferences: dependencies.ai?.preferences != nil
        ))
        preferences = await dependencies.ai?.preferences?.preferences(for: dependencies.currentUserID) ?? .none
        context.preferences = preferences
        let focus = await dependencies.focusHistory.records(for: dependencies.currentUserID)
        patterns = MiloPatternDetector.detect(
            goals: goals,
            entries: allEntries,
            adjustments: adjustments,
            sharedGoalIDs: Set(goals.filter { !$0.sharedWith.isEmpty }.map(\.id)),
            focus: focus,
            calendar: dependencies.engine.calendar,
            now: now,
            dismissed: preferences.dismissedPatterns
        )
        context.patterns = patterns
        // Only how many friends there are; nothing about who they are or what they're doing.
        if let friends = dependencies.friends {
            context.friendCount = await ((try? friends.connections(viewer: dependencies.currentUserID)) ?? [])
                .count { $0.status == .friends }
        }
        return context
    }

    private func communityRecommendations(interests: [GoalCategory], goals: [Goal]) async -> [String] {
        let viewer = dependencies.currentUserID
        guard let discoverable = try? await dependencies.circles.discoverableCircles(),
              let memberCircles = try? await dependencies.circles.circles(containing: viewer) else { return [] }
        let joined = Set(memberCircles.map(\.id))
        let hidden = await dependencies.blocks.hidden(from: viewer)
        let topics = Set(interests + goals.map(\.category))
        let eligible = discoverable.filter {
            ($0.visibility == .public || $0.visibility == .requestOnly) && !$0.isFull &&
                !joined.contains($0.id) && !hidden.contains($0.ownerID) && !topics.isDisjoint(with: $0.focusCategories)
        }
        return ExploreViewModel.rank(eligible, interests: topics, goalCategories: Set(goals.map(\.category)))
            .prefix(3).map(\.circle.name)
    }

    /// Milo listens while the person is typing.
    public func composing(_ isComposing: Bool) {
        guard !isThinking else { return }
        if isComposing {
            animator.react(.listening)
        } else {
            animator.rest(in: expression.animationState)
        }
    }

    public func send(_ text: String? = nil) async {
        let content = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, !isThinking else { return }
        draft = ""
        isTalking = true
        let message = MiloChatMessage(role: .user, text: content)
        activeReplyID = message.id
        messages.append(message)
        isThinking = true
        thinkingSince = Date()
        expression = .thinking
        animator.react(.thinking)
        let query = content.lowercased()
        let wantsCommunity = query.contains("community") || query.contains("circle")
        let context = await makeContext(includeCommunities: wantsCommunity)
        guard activeReplyID == message.id else { return }
        let sent = AIContextBuilder().eligibleGoals(context.goals)
        let detected = MiloActionIntent.detect(content, goals: sent.map(\.goal), patterns: context.patterns)
        var reply: MiloReply
        if let memoryReply = await memoryReply(to: content) {
            reply = memoryReply
        } else if let local = localReply(for: detected, context: context) {
            // Answered on the device from InIt's own data: no model call, no neurons.
            reply = local
        } else {
            let provider = dependencies.conversationalMilo
            let history = contextHistory(now: context.now) // recent turns of this conversation only
            let task = Task { try await provider.reply(to: content, history: history, context: context) }
            replyTask = task
            do {
                reply = try await MiloPersonality.polish(task.value)
            } catch is CancellationError {
                return
            } catch {
                // Say plainly that the reply didn't arrive rather than making one up.
                reply = MiloReply(
                    text: "I couldn't answer just now. Your message is still here; try sending it again in a moment.",
                    mood: .thinking
                )
            }
            replyTask = nil
        }
        guard activeReplyID == message.id else { return }
        activeReplyID = nil
        // The model may name an action; the device's own reading of the message stands in when it didn't.
        // Either way InIt builds it from its own numbers and nothing runs until the person confirms.
        var action: MiloAction?
        if reply.source != .safety, reply.proposal == nil {
            let planner = MiloActionPlanner(
                registry: context.registry ?? MiloCapabilityRegistry(MiloAvailability()),
                preferences: context.preferences, sentGoals: sent, context: context
            )
            let summary = { MiloWeekSummarizer.summarize(
                goals: context.goals,
                entries: context.entries,
                calendar: CommitmentCalendar(calendar: self.dependencies.engine.calendar),
                now: context.now
            ) }
            action = reply.wireAction.flatMap { planner.resolve($0, summary: summary) }
            if action == nil, case let .action(wire) = detected {
                action = planner.resolve(wire, summary: summary)
                // Built-in words weren't written about this card; InIt introduces it so text and card agree.
                if let action, reply.source != .live {
                    reply.text = action.introduction
                }
            }
        }
        var milo = MiloChatMessage(
            role: .milo,
            text: reply.text,
            proposal: reply.proposal,
            challengeProposal: reply.challengeProposal,
            memoryProposal: pendingMemory,
            source: reply.source
        )
        milo.action = action
        messages.append(milo)
        if case let .sharedGoal(goalID, _) = action {
            await countRelatedFriends(for: goalID, message: milo.id)
        }
        pendingMemory = nil
        expression = MiloExpression(rawValue: reply.mood.rawValue) ?? .happy
        isThinking = false
        thinkingSince = nil
        conversationChanged()
        animator.rest(in: expression == .cheering ? .happy : expression.animationState)
        if reply.proposal != nil {
            animator.react(.encouraging)
        } else if let action {
            // Milo's own animation for what he's offering.
            switch action.kind {
            case .weeklySummary: animator.react(expression == .cheering ? .excited : .curious)
            case .adjustGoal, .addReminder: animator.react(.encouraging)
            case .startFocus, .createGoal: animator.react(.curious)
            case .sharedGoal, .showAchievements: animator.react(.excited)
            }
        } else if expression == .cheering {
            animator.react(.excited)
        }
    }

    private var pendingMemory: MiloMemory?

    /// "Remember that…" is answered here, on the device. Nothing is saved until the person says yes,
    /// and sensitive topics are never offered as memories.
    private func memoryReply(to content: String) async -> MiloReply? {
        guard dependencies.ai != nil else { return nil }
        let asked = content.range(
            of: #"^\s*(?:please\s+)?(?:remember|note|keep in mind)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
        guard asked else { return nil }
        guard aiSettings.memoryEnabled else {
            return MiloReply(text: "Memory is off, so I won't keep that. You can turn it on in Milo's AI settings.", mood: .thinking)
        }
        guard let proposal = MiloMemoryPolicy.proposal(
            fromMessage: content, owner: dependencies.currentUserID, now: dependencies.dateProvider.now()
        ) else {
            return MiloReply(
                text: "I'd rather not keep that one. Some things, like health or people in your life, are better left out of my memory.",
                mood: .thinking
            )
        }
        pendingMemory = proposal
        return MiloReply(text: "Want me to remember this? You can change or delete it any time.", mood: .happy)
    }

    /// The only way a memory is kept: the person taps "Remember".
    public func decideMemory(_ message: MiloChatMessage, keep: Bool) async {
        guard let ai = dependencies.ai, let index = messages.firstIndex(where: { $0.id == message.id }),
              var memory = messages[index].memoryProposal, !messages[index].memoryDecided else { return }
        messages[index].memoryDecided = true
        conversationChanged()
        guard keep else {
            messages.append(MiloChatMessage(role: .milo, text: "Okay, I won't keep it."))
            return
        }
        memory.consent = .approved
        do {
            try await ai.memories.save(memory, by: dependencies.currentUserID)
            messages.append(MiloChatMessage(role: .milo, text: "Got it. You'll find it under Milo's AI settings."))
        } catch {
            messages[index].memoryDecided = false
            messages.append(MiloChatMessage(role: .milo, text: "I couldn't save that just now. Want to try again?"))
        }
    }

    /// Stops waiting for a reply. The message stays; nothing is half-applied.
    /// "Stop": nothing is waited for any more, and the message goes back into the box to edit or send again. A late
    /// answer to it is dropped (the gateway still counts the request; the same id is never sent twice).
    public func cancelReply() {
        guard isThinking else { return }
        replyTask?.cancel()
        replyTask = nil
        if let id = activeReplyID, let index = messages.lastIndex(where: { $0.id == id }), messages[index].role == .user {
            draft = messages[index].text
            messages.remove(at: index)
        }
        activeReplyID = nil
        isThinking = false
        thinkingSince = nil
        expression = .happy
        animator.rest(in: .happy)
    }

    /// Asks again after a reply fell back to built-in rules.
    public func retry(_ message: MiloChatMessage) async {
        guard let index = messages.firstIndex(where: { $0.id == message.id }), index > 0,
              messages[index - 1].role == .user else { return }
        await send(messages[index - 1].text)
    }

    /// Applies a suggested target after the person confirmed it, through the ordinary goal save.
    @discardableResult
    public func applyAdjustment() async -> Goal? {
        guard let current = adjustment, handledAdjustments.insert(current.suggestion.id).inserted else { return nil }
        let latest = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID))?.first { $0.id == current.goal.id }
        guard let goal = latest, let updated = current.suggestion.applied(to: goal, now: dependencies.dateProvider.now()) else {
            adjustment = nil
            return nil
        }
        do {
            try await dependencies.goals.save(updated)
            adjustment = nil
            animator.react(.celebrating)
            return updated
        } catch {
            handledAdjustments.remove(current.suggestion.id)
            return nil
        }
    }

    public func dismissAdjustment() {
        guard let current = adjustment else { return }
        dismissedAdjustments.insert(current.suggestion.id)
        adjustment = nil
    }

    /// A proposal edited and saved through the goal editor counts as accepted.
    public func markAccepted(_ message: MiloChatMessage, goal: Goal) {
        guard let index = messages.firstIndex(where: { $0.id == message.id }), !messages[index].proposalAccepted else { return }
        messages[index].proposalAccepted = true
        conversationChanged()
        messages.append(MiloChatMessage(
            role: .milo,
            text: "Done! \"\(goal.title)\" is on your Today. It's private until you decide to share it."
        ))
        animator.react(.celebrating)
    }

    /// Opens the conversation with Milo offering a starter goal. Still only a proposal.
    public func propose(_ suggestion: GoalSuggestion) {
        isTalking = true
        let proposal = GoalProposal(
            title: suggestion.title,
            category: suggestion.category,
            target: suggestion.target(for: suggestion.suggested),
            rationale: "Start with \(suggestion.summary(for: suggestion.suggested)). Small on purpose, so it's easy to keep.",
            milestones: []
        )
        messages.append(MiloChatMessage(
            role: .milo,
            text: "Here's one to consider. Change anything you like before you say yes.",
            proposal: proposal
        ))
        animator.react(.encouraging)
    }

    /// Returns to Milo's place. The conversation is kept and can be picked up again.
    public func leaveConversation() {
        isTalking = false
        animator.rest(in: expression == .cheering ? .happy : expression.animationState)
    }

    public func resumeConversation() {
        isTalking = true
    }

    public func discussJourney(_ proposal: GoalProposal) {
        isTalking = true
        messages.append(MiloChatMessage(
            role: .milo,
            text: "Let's make this journey fit your life. Here's the starting commitment. Tell me what feels too big or what you'd like to try first.",
            proposal: proposal
        ))
        animator.react(.curious)
    }

    public func isSaved(_ proposal: GroupChallengeProposal) -> Bool {
        savedChallengeIdeas.contains { $0.id == proposal.id }
    }

    public func save(_ proposal: GroupChallengeProposal) {
        guard !isSaved(proposal) else { return }
        savedChallengeIdeas.insert(proposal, at: 0)
        savedChallengeIdeas = Array(savedChallengeIdeas.prefix(20))
        UserDefaultsSavedIdeas.store(savedChallengeIdeas)
    }

    /// "Clear conversation": removes it from the screen and from the saved history.
    public func clearConversation() {
        let id = conversationID
        resetConversation()
        Task { await deleteConversation(id) }
    }

    /// An empty, new conversation (nothing is deleted).
    func resetConversation() {
        conversationID = UUID()
        conversationStartedAt = nil
        replyTask?.cancel()
        replyTask = nil
        activeReplyID = nil
        isThinking = false
        isTalking = false
        draft = ""
        messages = []
        expression = .happy
        animator.rest(in: .happy)
    }

    /// A proposal that looks like a goal the person already has. It opens in the goal editor, which asks whether to
    /// edit or use the existing goal or create a separate one, instead of being saved straight away.
    public var proposalToReview: GoalProposal?
    private var reviewedMessageID: UUID?

    /// The reviewed proposal was saved from the editor.
    public func reviewedProposalSaved(_ goal: Goal) {
        guard let id = reviewedMessageID, let index = messages.firstIndex(where: { $0.id == id }) else { return }
        reviewedMessageID = nil
        messages[index].proposalAccepted = true
        conversationChanged()
        messages.append(MiloChatMessage(
            role: .milo,
            text: "Done! \"\(goal.title)\" is on your Today. It's private until you decide to share it."
        ))
    }

    /// The only way a proposal becomes a goal: the user taps approve.
    public func approve(_ message: MiloChatMessage) async -> Goal? {
        guard let current = messages.first(where: { $0.id == message.id }),
              let proposal = current.proposal, !current.proposalAccepted,
              pendingApprovals.insert(message.id).inserted else { return nil }
        defer { pendingApprovals.remove(message.id) }
        let goal = proposal.makeGoal(ownerID: dependencies.currentUserID, now: dependencies.dateProvider.now())
        let existing = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        if !GoalSimilarity.similar(to: goal, among: existing).isEmpty {
            reviewedMessageID = message.id
            proposalToReview = proposal
            return nil
        }
        do {
            try await dependencies.goals.save(goal)
            guard let index = messages.firstIndex(where: { $0.id == message.id }) else { return goal }
            messages[index].proposalAccepted = true
            conversationChanged()
            messages.append(MiloChatMessage(
                role: .milo,
                text: "Done! \"\(goal.title)\" is on your Today. It's private until you decide to share it."
            ))
            expression = .cheering
            animator.react(.celebrating)
            return goal
        } catch {
            guard messages.contains(where: { $0.id == message.id }) else { return nil }
            messages.append(MiloChatMessage(role: .milo, text: "I couldn't save that goal. Want to try again?"))
            animator.react(.concerned)
            return nil
        }
    }

    public func dismissProposal(_ message: MiloChatMessage) {
        guard !pendingApprovals.contains(message.id),
              let index = messages.firstIndex(where: { $0.id == message.id }), !messages[index].proposalAccepted else { return }
        messages[index].proposal = nil
        messages.append(MiloChatMessage(role: .milo, text: "No problem. Tell me what you'd change and I'll take another pass."))
        animator.react(.curious)
    }
}

/// Challenge ideas kept for later. Only Milo's own drafts: no one else's data.
public enum UserDefaultsSavedIdeas {
    private static let key = "init.milo.savedChallengeIdeas"

    /// Removes the saved ideas (they are not kept per account, so account deletion clears them on this device).
    public static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func load() -> [GroupChallengeProposal] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([GroupChallengeProposal].self, from: $0) } ?? []
    }

    static func store(_ ideas: [GroupChallengeProposal]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(ideas), forKey: key)
    }
}
