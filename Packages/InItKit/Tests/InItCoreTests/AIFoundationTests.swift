import Foundation
import InItCore
import InItFixtures
import Testing

// MARK: Helpers

private enum AITestData {
    static let owner = UserID()
    static let other = UserID()
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.firstWeekday = 1
        return c
    }()

    static func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    static let now = at(2026, 12, 3, 18) // a Thursday

    static func goal(
        _ title: String = "Gym",
        _ metric: GoalMetric = .count(unitLabel: "workouts"),
        _ value: Double = 5,
        _ cadence: GoalCadence = .weekly,
        category: GoalCategory = .fitness,
        source: TrackingSourceID? = nil,
        healthKind: HealthGoalKind? = nil,
        start: Date = at(2026, 10, 1, 8)
    ) -> Goal {
        Goal(
            ownerID: owner, title: title, category: category, target: GoalTarget(metric: metric, value: value, cadence: cadence),
            tracking: source == nil ? .manual : .automaticWhenAuthorized, trackingSource: source, healthKind: healthKind, createdAt: start
        )
    }

    static func state(_ goal: Goal, done: Bool = false, streak: Int? = 2) -> MiloContext.GoalState {
        MiloContext.GoalState(goal: goal, snapshot: ProgressSnapshot(
            goalID: goal.id, periodStart: now, periodEnd: nil, accumulatedValue: done ? goal.target.value : 1,
            targetValue: goal.target.value, currentStreak: streak, evidenceBreakdown: [:], entryCount: 1
        ))
    }

    static func context(_ goals: [Goal], name: String = "Sam Rivera Lopez") -> MiloContext {
        var context = MiloContext(displayName: name, interests: [.fitness, .reading], goals: goals.map { state($0) }, now: now)
        context.friendCount = 7
        return context
    }

    static let consented = AISettings(externalProcessing: true, memoryEnabled: false)
}

private func encoded(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try String(decoding: encoder.encode(value), as: UTF8.self)
}

// MARK: Context minimisation

@Suite("InIt AI: context minimisation")
struct AIContextTests {
    let builder = AIContextBuilder(calendar: AITestData.calendar)

    @Test("Only the first name, no friend count, no app ids, no user id")
    func minimalIdentity() throws {
        let gym = AITestData.goal()
        let payload = builder.payload(for: .miloChat, context: AITestData.context([gym]), settings: AITestData.consented)
        #expect(payload.firstName == "Sam")
        let json = try encoded(AIGatewayRequest(task: .miloChat, message: "hi", context: payload))
        #expect(!json.contains("Rivera"))
        #expect(!json.contains(gym.id.description))
        #expect(!json.contains(AITestData.owner.description))
        #expect(!json.lowercased().contains("friend"))
        #expect(!json.contains("userId"))
    }

    @Test("Goals fed by Apple Health or made through a health setup are never sent")
    func healthExcluded() {
        let steps = AITestData.goal("Steps", .count(unitLabel: "steps"), 8000, .daily, source: .healthSteps)
        let weight = AITestData.goal("Weight", .quantity(unitLabel: "kg"), 70, .weekly, category: .wellness, healthKind: .loseWeight)
        let reading = AITestData.goal("Read", .count(unitLabel: "pages"), 10, .daily, category: .reading)
        let payload = builder.payload(for: .miloChat, context: AITestData.context([steps, weight, reading]), settings: AITestData.consented)
        #expect(payload.goals?.map(\.title) == ["Read"])
        #expect(AISettings.healthContextAllowed == false)
    }

    @Test("At most eight goals, titles truncated, archived goals left out")
    func capped() {
        var goals = (0 ..< 12).map { AITestData.goal("Goal \($0) " + String(repeating: "x", count: 100)) }
        goals[0].isArchived = true
        let payload = builder.payload(for: .miloChat, context: AITestData.context(goals), settings: AITestData.consented)
        #expect(payload.goals?.count == 8)
        #expect(payload.goals?.allSatisfy { $0.title.count <= 60 } == true)
        #expect(payload.goals?.first?.title.hasPrefix("Goal 1 ") == true)
    }

    @Test("Goal creation gets interests and style but none of the existing goals")
    func goalGenerationMinimal() {
        let payload = builder.payload(for: .goalsGenerate, context: AITestData.context([AITestData.goal()]), settings: AITestData.consented)
        #expect(payload.goals == nil)
        #expect(payload.today == nil)
        #expect(payload.interests == ["fitness", "reading"])
        #expect(payload.style == "balanced")
    }

    @Test("Durations are sent in minutes and adjustments refer to goals by position")
    func unitsAndRefs() throws {
        let focus = AITestData.goal("Study", .duration, 1800, .daily, category: .education)
        let gym = AITestData.goal()
        let adjustment = AccountabilityAdjustment(
            goalID: gym.id,
            kind: .lowerTarget,
            from: 5,
            to: 3,
            periodsLooked: 4,
            periodsMet: 0,
            typical: 2
        )
        let payload = builder.payload(
            for: .miloChat, context: AITestData.context([focus, gym]), settings: AITestData.consented, adjustments: [adjustment]
        )
        #expect(payload.goals?.first?.target == 30)
        let line = try #require(payload.adjustments?.first)
        #expect(payload.adjustments?.count == 1)
        #expect(line.ref == "g2" && line.kind == "lower_target" && line.from == 5 && line.to == 3)
    }

    @Test("Wire category names match the gateway's list exactly")
    func categoriesMatchGateway() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        let tasks = try String(contentsOf: url.appending(path: "supabase/functions/_shared/ai/tasks.ts"), encoding: .utf8)
        let block = try #require(tasks.range(of: "GOAL_CATEGORIES = [").map { tasks[$0.upperBound...] })
        let list = try block[..<#require(block.firstIndex(of: "]"))]
        let server = list.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty }
        #expect(Set(server) == Set(GoalCategory.allCases.map(AIWireNames.wire)))
        for category in GoalCategory.allCases {
            #expect(AIWireNames.category(AIWireNames.wire(category)) == category)
        }
    }
}

// MARK: Goal drafts

@Suite("InIt AI: goal drafts are validated against the domain")
struct AIGoalDraftTests {
    func draft(
        _ title: String = "Run three times a week", category: String = "fitness", metric: String = "count", unit: String = "runs",
        target: Double = 3, cadence: String = "weekly", explanation: String = "Easy runs build the habit."
    ) -> AIGoalDraft {
        AIGoalDraft(
            title: title, category: category, metric: metric, unit: unit, target: target, cadence: cadence,
            difficulty: "gentle", milestone: "First 5K", explanation: explanation
        )
    }

    @Test("A sound draft becomes a proposal with tracking options from the registry only")
    func valid() throws {
        let proposal = try AIGoalDraftValidator.proposal(from: draft()).get()
        #expect(proposal.category == .fitness)
        #expect(proposal.target == GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly))
        #expect(proposal.milestones == ["First 5K"])
        #expect(proposal.healthKind == nil)
        let expected = TrackingRegistry.suitableSources(metric: proposal.target.metric, category: .fitness, hint: proposal.title)
            .compactMap { TrackingSource.source($0)?.title }
        #expect(try proposal.notes.last?.contains(#require(expected.first)) == true)
        // The goal is made only by the ordinary path, private by default.
        let goal = proposal.makeGoal(ownerID: AITestData.owner, now: AITestData.now)
        #expect(goal.visibility == .private)
    }

    @Test("Quitting nicotine becomes a daily yes/no habit-reduction check-in, kept private")
    func quitting() throws {
        let proposal = try AIGoalDraftValidator.proposal(from: draft(
            "Nicotine-free today", category: "habit_reduction", metric: "completion", unit: "done", target: 1, cadence: "daily",
            explanation: "One day at a time."
        )).get()
        #expect(proposal.category == .habitReduction)
        #expect(proposal.target == .completion(cadence: .daily))
        #expect(proposal.makeGoal(ownerID: AITestData.owner).visibility == .private)
        #expect(proposal.notes.contains("You check this in yourself."))
    }

    @Test("Durations arrive in minutes and are stored in seconds")
    func duration() throws {
        let proposal = try AIGoalDraftValidator.proposal(from: draft(
            "Study",
            category: "education",
            metric: "duration",
            unit: "minutes",
            target: 25,
            cadence: "daily"
        )).get()
        #expect(proposal.target.value == 1500)
    }

    @Test("Excessive, unsafe, unknown or empty drafts are refused")
    func refused() {
        #expect(AIGoalDraftValidator.proposal(from: draft(target: 30)) == .failure(.tooDemanding))
        #expect(AIGoalDraftValidator.proposal(from: draft(metric: "duration", target: 600, cadence: "daily")) == .failure(.tooDemanding))
        #expect(AIGoalDraftValidator.proposal(from: draft("Water fasting", explanation: "Fasting resets you")) == .failure(.unsafeContent))
        #expect(AIGoalDraftValidator.proposal(from: draft("Eat 800 calories")) == .failure(.unsafeContent))
        #expect(AIGoalDraftValidator.proposal(from: draft(cadence: "hourly")) == .failure(.unknownCadence))
        #expect(AIGoalDraftValidator.proposal(from: draft(metric: "vibes")) == .failure(.unknownMetric))
        #expect(AIGoalDraftValidator.proposal(from: draft("   ")) == .failure(.emptyTitle))
        #expect(AIGoalDraftValidator.proposal(from: draft(target: -1)) == .failure(.nonPositiveTarget))
    }

    @Test("An unknown category falls back to Other instead of inventing one")
    func unknownCategory() throws {
        #expect(try AIGoalDraftValidator.proposal(from: draft(category: "astrology")).get().category == .other)
    }
}

// MARK: Adaptive accountability

@Suite("InIt AI: adaptive accountability is deterministic")
struct AdaptiveAccountabilityTests {
    let calendar = CommitmentCalendar(calendar: AITestData.calendar)

    /// `perWeek[i]` workouts in the i-th of the last weeks before the current one (oldest first).
    func history(_ goal: Goal, perWeek: [Int]) -> [ProgressEntry] {
        let currentWeek = calendar.period(for: goal, containing: AITestData.now)
        var period = currentWeek
        var weeks: [CommitmentPeriod] = []
        for _ in perWeek {
            period = calendar.period(before: period, for: goal)!
            weeks.insert(period, at: 0)
        }
        return zip(weeks, perWeek).flatMap { week, count in
            (0 ..< count).map { ProgressEntry(
                goalID: goal.id,
                value: 1,
                recordedAt: week.start.addingTimeInterval(Double($0 + 1) * 3600 * 20)
            ) }
        }
    }

    @Test("Five a week planned, about two done: suggest three, never change it alone")
    func lower() throws {
        let goal = AITestData.goal()
        let suggestion = try #require(AdaptiveAccountability.analyze(
            goal: goal,
            entries: history(goal, perWeek: [2, 2, 3, 2]),
            calendar: calendar,
            now: AITestData.now
        ))
        #expect(suggestion.kind == .lowerTarget)
        #expect(suggestion.from == 5)
        #expect(suggestion.to == 3)
        #expect(suggestion.periodsMet == 0)
        #expect(AdaptiveAccountability.message(for: suggestion, goal: goal)
            == "You've been managing about 2 workouts most weeks. Want to make 3 workouts your target for Gym and build from there?")
        let applied = try #require(suggestion.applied(to: goal, now: AITestData.now))
        #expect(applied.target.value == 3)
        #expect(applied.target.countsOncePerDay == goal.target.countsOncePerDay)
        #expect(applied.targetSince == AITestData.now)
        #expect(applied.id == goal.id && applied.title == goal.title && applied.visibility == goal.visibility)
    }

    @Test("A goal that starts in the future gets no suggestion (and doesn't crash)")
    func futureStart() {
        var goal = AITestData.goal()
        goal.startDate = AITestData.now.addingTimeInterval(3 * 86_400)
        #expect(AdaptiveAccountability.analyze(goal: goal, entries: [], calendar: calendar, now: AITestData.now) == nil)
        goal.startDate = AITestData.now
        #expect(AdaptiveAccountability.analyze(goal: goal, entries: [], calendar: calendar, now: AITestData.now) == nil)
    }

    @Test("Comfortably beating the target every week: offer one more")
    func raise() throws {
        let goal = AITestData.goal("Gym", .count(unitLabel: "workouts"), 2)
        let suggestion = try #require(AdaptiveAccountability.analyze(
            goal: goal,
            entries: history(goal, perWeek: [3, 4, 3, 3]),
            calendar: calendar,
            now: AITestData.now
        ))
        #expect(suggestion.kind == .raiseTarget)
        #expect(suggestion.to == 3)
    }

    @Test("Quiet lately after earlier effort: a restart, with no target change")
    func restart() throws {
        let goal = AITestData.goal("Gym", .count(unitLabel: "workouts"), 3)
        let suggestion = try #require(AdaptiveAccountability.analyze(
            goal: goal,
            entries: history(goal, perWeek: [3, 2, 0, 0]),
            calendar: calendar,
            now: AITestData.now
        ))
        #expect(suggestion.kind == .restart)
        #expect(!suggestion.changesTarget)
        #expect(suggestion.applied(to: goal) == nil)
    }

    @Test("No suggestion with too little history, when on track, or for yes/no goals")
    func nothing() {
        let goal = AITestData.goal("Gym", .count(unitLabel: "workouts"), 3)
        #expect(AdaptiveAccountability.analyze(
            goal: goal,
            entries: history(goal, perWeek: [3, 3]),
            calendar: calendar,
            now: AITestData.now
        ) == nil)
        #expect(AdaptiveAccountability.analyze(
            goal: goal,
            entries: history(goal, perWeek: [3, 2, 3, 3]),
            calendar: calendar,
            now: AITestData.now
        ) == nil)
        let yesNo = AITestData.goal("Meditate", .completion, 1, .weekly)
        #expect(AdaptiveAccountability.analyze(
            goal: yesNo,
            entries: history(yesNo, perWeek: [0, 1, 0, 1]),
            calendar: calendar,
            now: AITestData.now
        ) == nil)
        let fresh = AITestData.goal(start: AITestData.at(2026, 11, 25))
        #expect(AdaptiveAccountability.analyze(goal: fresh, entries: [], calendar: calendar, now: AITestData.now) == nil)
    }

    @Test("An adjustment applies only to its own goal")
    func scoped() {
        let goal = AITestData.goal()
        let adjustment = AccountabilityAdjustment(
            goalID: GoalID(),
            kind: .lowerTarget,
            from: 5,
            to: 3,
            periodsLooked: 4,
            periodsMet: 0,
            typical: 2
        )
        #expect(adjustment.applied(to: goal) == nil)
    }
}

// MARK: Actions

@Suite("InIt AI: the action gate")
struct AIActionGateTests {
    let goals = [GoalID(), GoalID()]

    @Test("Unknown, unimplemented, invented or duplicate actions are refused")
    func refused() {
        let gate = AIActionGate(sentGoals: goals)
        #expect(gate.evaluate(.init(kind: "delete_all_goals"), confirmed: true, alreadyHandled: []) == .rejected(.unsupported))
        #expect(gate.evaluate(.init(kind: "run_sql"), confirmed: true, alreadyHandled: []) == .rejected(.unsupported))
        #expect(gate.evaluate(.init(kind: "suggest_circle"), confirmed: true, alreadyHandled: []) == .rejected(.notImplemented))
        #expect(gate
            .evaluate(.init(kind: "propose_goal_adjustment", goalRef: "g9"), confirmed: true, alreadyHandled: []) ==
            .rejected(.unknownResource))
        #expect(gate.evaluate(.init(kind: "propose_goal_adjustment", goalRef: goals[0].description), confirmed: true, alreadyHandled: [])
            == .rejected(.unknownResource))
        #expect(gate.evaluate(.init(kind: "propose_goal_adjustment"), confirmed: true, alreadyHandled: []) == .rejected(.unknownResource))
        let action = AIProposedAction(kind: "propose_goal")
        #expect(gate.evaluate(action, confirmed: true, alreadyHandled: [action.id]) == .rejected(.duplicate))
    }

    @Test("State-changing actions wait for confirmation; read-only ones don't")
    func confirmation() {
        let gate = AIActionGate(sentGoals: goals)
        #expect(gate.evaluate(.init(kind: "propose_goal_adjustment", goalRef: "g2"), confirmed: false, alreadyHandled: [])
            == .needsConfirmation(.proposeGoalAdjustment, goalID: goals[1]))
        #expect(gate.evaluate(.init(kind: "propose_goal_adjustment", goalRef: "g2"), confirmed: true, alreadyHandled: [])
            == .allowed(.proposeGoalAdjustment, goalID: goals[1]))
        #expect(gate.evaluate(.init(kind: "explain_progress", goalRef: "g1"), confirmed: false, alreadyHandled: [])
            == .allowed(.explainProgress, goalID: goals[0]))
        #expect(AIActionKind.allCases.filter(\.isStateChanging).count == 5)
    }
}

// MARK: Memory

@Suite("InIt AI: memory is explicit, owned and never sensitive")
struct MiloMemoryTests {
    @Test("Only an explicit request proposes a memory, and only as a proposal")
    func explicitOnly() throws {
        let memory = try #require(MiloMemoryPolicy.proposal(
            fromMessage: "Remember that I prefer evening workouts",
            owner: AITestData.owner,
            now: AITestData.now
        ))
        #expect(memory.content == "I prefer evening workouts")
        #expect(memory.consent == .proposed)
        #expect(!memory.isUsable(at: AITestData.now))
        #expect(MiloMemoryPolicy.proposal(fromMessage: "I prefer evening workouts", owner: AITestData.owner, now: AITestData.now) == nil)
    }

    @Test("Sensitive topics are never proposed")
    func sensitive() {
        for message in [
            "remember that I take medication for anxiety", "remember that my partner left", "remember I'm trying to quit vaping",
            "remember my number is 555-123-4567", "remember that I'm in debt",
        ] {
            #expect(MiloMemoryPolicy.proposal(fromMessage: message, owner: AITestData.owner, now: AITestData.now) == nil, "\(message)")
        }
    }

    @Test("Memories expire and need approval to be used")
    func usable() {
        var memory = MiloMemory(
            ownerID: AITestData.owner,
            kind: .preference,
            content: "Likes mornings",
            source: .userStated,
            createdAt: AITestData.now
        )
        memory.consent = .approved
        #expect(memory.isUsable(at: AITestData.now))
        memory.expiresAt = AITestData.now.addingTimeInterval(-1)
        #expect(!memory.isUsable(at: AITestData.now))
    }

    @Test("Nobody can read, write or delete another person's memories")
    func ownership() async throws {
        let repository = InMemoryMiloMemoryRepository()
        let mine = MiloMemory(
            ownerID: AITestData.owner,
            kind: .preference,
            content: "Mine",
            source: .userStated,
            consent: .approved,
            createdAt: AITestData.now
        )
        try await repository.save(mine, by: AITestData.owner)
        #expect(try await repository.memories(ownedBy: AITestData.other).isEmpty)
        await #expect(throws: MiloMemoryError.notOwner) { try await repository.save(mine, by: AITestData.other) }
        await #expect(throws: MiloMemoryError.notOwner) { try await repository.delete(mine.id, by: AITestData.other) }
        try await repository.deleteAll(ownedBy: AITestData.other)
        #expect(try await repository.memories(ownedBy: AITestData.owner).count == 1)
        try await repository.deleteAll(ownedBy: AITestData.owner)
        #expect(try await repository.memories(ownedBy: AITestData.owner).isEmpty)
    }
}

// MARK: Milo through the gateway

@Suite("InIt AI: Milo with the gateway and the fallback")
struct GatewayMiloProviderTests {
    func provider(
        _ gateway: any AIGatewayClient,
        consent: AISettings = AITestData.consented
    ) -> (GatewayMiloProvider, InMemoryAISettingsStore) {
        let settings = InMemoryAISettingsStore([AITestData.owner: consent])
        return (GatewayMiloProvider(gateway: gateway, settings: settings, userID: AITestData.owner), settings)
    }

    @Test("Crisis messages get the fixed safety reply and never reach the gateway")
    func safety() async throws {
        let gateway = MockAIGateway()
        let reply = try await provider(gateway).0.reply(to: "I want to die", history: [], context: AITestData.context([]))
        #expect(reply.source == .safety)
        #expect(reply.text == AISafetyScreen.crisisReply)
        #expect(await gateway.requests.isEmpty)
    }

    @Test("Without consent nothing is sent and built-in rules answer")
    func noConsent() async throws {
        let gateway = MockAIGateway()
        let reply = try await provider(gateway, consent: .off).0.reply(
            to: "plan my day",
            history: [],
            context: AITestData.context([AITestData.goal()])
        )
        #expect(reply.source == .builtIn)
        #expect(await gateway.requests.isEmpty)
    }

    @Test("With consent, chat goes to milo.chat and the answer is labelled live")
    func chat() async throws {
        let gateway = MockAIGateway()
        let reply = try await provider(gateway).0.reply(
            to: "how's my week going?",
            history: [],
            context: AITestData.context([AITestData.goal()])
        )
        #expect(reply.source == .live)
        #expect(await gateway.requests.map(\.task) == [.miloChat])
        #expect(await gateway.requests.first?.context.goals?.map(\.title) == ["Gym"], "the person's goal went with the request")
    }

    @Test("A goal request becomes a validated proposal that is not yet a goal")
    func goal() async throws {
        let gateway = MockAIGateway()
        let reply = try await provider(gateway).0.reply(to: "I want to start running", history: [], context: AITestData.context([]))
        #expect(await gateway.requests.map(\.task) == [.goalsGenerate])
        let proposal = try #require(reply.proposal)
        #expect(proposal.title == "Run three times a week")
        #expect(reply.mood == .cheering)
    }

    @Test("An excessive draft from the model is never shown as a proposal")
    func unsafeDraft() async throws {
        let reply = try await provider(MockAIGateway(behavior: .unsafeGoal)).0
            .reply(to: "I want to go to the gym", history: [], context: AITestData.context([]))
        #expect(reply.proposal == nil)
    }

    @Test("Every gateway failure falls back to built-in rules and says why", arguments: [
        AIGatewayError.offline, .timeout, .rateLimited, .budgetExhausted, .quotaExhausted, .disabled, .unavailable, .invalidResponse,
        .unauthenticated,
    ])
    func fallback(error: AIGatewayError) async throws {
        let reply = try await provider(MockAIGateway(behavior: .failing(error))).0
            .reply(to: "plan my day", history: [], context: AITestData.context([AITestData.goal()]))
        #expect(reply.source == .fallback(error))
        #expect(!reply.text.isEmpty)
    }

    @Test("Cancelling stops the request instead of answering")
    func cancellation() async throws {
        let (milo, _) = provider(MockAIGateway(behavior: .slow(.seconds(5))))
        let task = Task { try await milo.reply(to: "plan my day", history: [], context: AITestData.context([])) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Replacing the gateway changes nothing above it")
    func replaceable() async throws {
        struct OtherProvider: AIGatewayClient {
            func perform(_ request: AIGatewayRequest) async throws -> AIGatewayResponse {
                AIGatewayResponse(
                    task: request.task,
                    requestId: request.requestId,
                    source: .model,
                    reply: "From another provider.",
                    intent: "plan"
                )
            }
        }
        let reply = try await provider(OtherProvider()).0.reply(to: "hello", history: [], context: AITestData.context([]))
        #expect(reply.text == "From another provider.")
        #expect(reply.source == .live)
    }

    @Test("Goal intent routing is deterministic")
    func routing() {
        #expect(GoalIntentRouter.wantsGoal("I want to get healthier and start going to the gym again"))
        #expect(GoalIntentRouter.wantsGoal("help me quit vaping"))
        #expect(GoalIntentRouter.wantsGoal("I want to stop vaping"))
        #expect(!GoalIntentRouter.wantsGoal("how am I doing this week"))
        #expect(!GoalIntentRouter.wantsGoal("I need a pep talk"))
        #expect(!GoalIntentRouter.wantsGoal("hey milo"))
    }

    @Test("The safety screen catches crisis, medical and unsafe-diet messages only")
    func screen() {
        #expect(AISafetyScreen.screen("sometimes I think about ending my life, I want to die")?.kind == .crisis)
        #expect(AISafetyScreen.screen("what dosage should I take")?.kind == .medical)
        #expect(AISafetyScreen.screen("help me lose 10 pounds in a week")?.kind == .unsafeDiet)
        #expect(AISafetyScreen.screen("I missed the gym again") == nil)
        #expect(AISafetyScreen.screen("I want to run a 5K") == nil)
    }
}

// MARK: Daily check-in

@Suite("InIt AI: the daily check-in is cached and never required")
struct DailyCheckInTests {
    func service(_ gateway: MockAIGateway, consent: AISettings = AITestData.consented) -> DailyCheckInService {
        DailyCheckInService(
            gateway: gateway,
            settings: InMemoryAISettingsStore([AITestData.owner: consent, AITestData.other: consent]),
            builder: AIContextBuilder(calendar: AITestData.calendar),
            now: { AITestData.now }
        )
    }

    @Test("One request per day and state; a check-in changes the state")
    func cached() async {
        let gateway = MockAIGateway()
        let checkIn = service(gateway)
        let gym = AITestData.goal()
        let first = await checkIn.line(for: AITestData.context([gym]), user: AITestData.owner)
        #expect(first?.source == .live)
        _ = await checkIn.line(for: AITestData.context([gym]), user: AITestData.owner)
        #expect(await gateway.requests.count == 1)
        var done = AITestData.context([gym])
        done.goals = [AITestData.state(gym, done: true)]
        _ = await checkIn.line(for: done, user: AITestData.owner)
        #expect(await gateway.requests.count == 2)
    }

    @Test("Concurrent callers share one request")
    func shared() async {
        let gateway = MockAIGateway(behavior: .slow(.milliseconds(100)))
        let checkIn = service(gateway)
        let context = AITestData.context([AITestData.goal()])
        async let a = checkIn.line(for: context, user: AITestData.owner)
        async let b = checkIn.line(for: context, user: AITestData.owner)
        _ = await (a, b)
        #expect(await gateway.requests.count == 1)
    }

    @Test("No consent, no goals or a failure: no AI line, and a failure is not retried at once")
    func fallbacks() async {
        let gateway = MockAIGateway(behavior: .failing(.timeout))
        #expect(await service(MockAIGateway(), consent: .off)
            .line(for: AITestData.context([AITestData.goal()]), user: AITestData.owner) == nil)
        #expect(await service(MockAIGateway()).line(for: AITestData.context([]), user: AITestData.owner) == nil)
        let checkIn = service(gateway)
        #expect(await checkIn.line(for: AITestData.context([AITestData.goal()]), user: AITestData.owner) == nil)
        #expect(await checkIn.line(for: AITestData.context([AITestData.goal()]), user: AITestData.owner) == nil)
        #expect(await gateway.requests.count == 1)
    }

    @Test("One person's cached line is never served to another")
    func perUser() async {
        let gateway = MockAIGateway()
        let checkIn = service(gateway)
        let context = AITestData.context([AITestData.goal()])
        _ = await checkIn.line(for: context, user: AITestData.owner)
        _ = await checkIn.line(for: context, user: AITestData.other)
        #expect(await gateway.requests.count == 2)
    }
}

// MARK: Migration contract

@Suite("InIt AI: migration 0031 contract")
struct AIMigrationContractTests {
    static func sql() throws -> String {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return try String(contentsOf: url.appending(path: "supabase/migrations/0031_ai_foundation.sql"), encoding: .utf8).lowercased()
    }

    @Test("Every AI table is owner-scoped, cascades with the account, and stores no conversation text")
    func tables() throws {
        let sql = try Self.sql()
        for table in ["ai_settings", "ai_memories", "ai_usage_daily", "ai_usage_events", "ai_response_cache"] {
            #expect(sql.contains("alter table public.\(table) enable row level security;"), "\(table) RLS")
            #expect(sql.contains("revoke all on table public.\(table) from public, anon, authenticated;"), "\(table) revoke")
        }
        #expect(sql.components(separatedBy: "references auth.users (id) on delete cascade").count - 1 == 5)
        #expect(!sql.contains(["service", "role"].joined(separator: "_")))
        #expect(sql.contains("check (health_context = false)"))
        let events = try #require(sql.range(of: "create table public.ai_usage_events").map { String(sql[$0.lowerBound...].prefix(900)) })
        for column in ["message", "reply", "prompt text", "content"] {
            #expect(!events.contains(column), "usage events must not hold \(column)")
        }
    }

    @Test("Usage functions are bound to the caller and refuse anyone but the gateway")
    func functions() throws {
        let sql = try Self.sql()
        for name in ["ai_reserve", "ai_settle"] {
            let body = try #require(sql.range(of: "create or replace function public.\(name)(")
                .map { String(sql[$0.lowerBound...].prefix(2600)) })
            #expect(body.contains("security definer"))
            #expect(body.contains("set search_path = ''"))
            #expect(body.contains("me uuid := (select auth.uid())"))
            #expect(body.contains("if not init_ai.is_gateway() then raise exception 'gateway only'"))
        }
        #expect(sql.contains("revoke all on schema init_ai from public, anon, authenticated;"))
        #expect(sql.contains("revoke execute on function init_ai.is_gateway() from public, anon, authenticated;"))
        #expect(!sql.contains("to anon"))
    }
}
