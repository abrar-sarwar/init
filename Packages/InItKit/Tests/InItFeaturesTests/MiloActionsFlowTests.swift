import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// Milo's conversational actions end to end on the device, with the deterministic mock gateway.
@Suite("Milo conversational actions")
@MainActor
struct MiloActionsFlowTests {
    private func setup(
        reminders: (any ReminderScheduling)? = nil,
        consent: AISettings = AISettings(externalProcessing: true, memoryEnabled: false)
    ) async -> (AppDependencies, MockAIGateway, Goal) {
        var deps = AppDependencies.preview
        let gateway = MockAIGateway()
        deps.ai = AIServices(
            gateway: gateway,
            settings: InMemoryAISettingsStore([deps.currentUserID: consent]),
            memories: InMemoryMiloMemoryRepository(),
            label: "Development mock (no AI model)",
            isMock: true,
            preferences: InMemoryMiloPreferenceStore(),
            now: { DevelopmentFixtures.referenceDate }
        )
        deps.reminders = reminders
        let gym = Goal(
            ownerID: deps.currentUserID, title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "workouts"), value: 5, cadence: .weekly),
            createdAt: DevelopmentFixtures.referenceDate.addingTimeInterval(-30 * 86_400)
        )
        try? await deps.goals.save(gym)
        return (deps, gateway, gym)
    }

    private func target(of id: GoalID, in deps: AppDependencies) async -> Double? {
        await (try? deps.goals.goals(ownedBy: deps.currentUserID))?.first { $0.id == id }?.target.value
    }

    @Test("'Gym is too much' offers InIt's 5 → 3, changes nothing until confirmed, then saves 3")
    func adjustNeedsConfirmation() async throws {
        let (deps, _, gym) = await setup()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("Five days at the gym is too much")
        let message = try #require(viewModel.messages.last)
        guard case let .adjustGoal(id, _, from, to, _) = try #require(message.action) else { Issue.record("no adjust card")
            return
        }
        #expect(id == gym.id && from.value == 5 && to.value == 3)
        #expect(message.actionState == .offered)
        #expect(await target(of: gym.id, in: deps) == 5, "nothing changes before the person confirms")
        await viewModel.confirm(message)
        #expect(await target(of: gym.id, in: deps) == 3)
        #expect(viewModel.messages.first { $0.id == message.id }?.actionState == .done("Target is now 3 workouts a week"))
    }

    @Test("Confirming twice applies once")
    func noDoubleApply() async throws {
        let (deps, _, gym) = await setup()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("the gym goal is too much")
        let message = try #require(viewModel.messages.last)
        async let first: Void = viewModel.confirm(message)
        async let second: Void = viewModel.confirm(message)
        _ = await (first, second)
        #expect(await target(of: gym.id, in: deps) == 3)
    }

    @Test("A stale card never overwrites a newer target")
    func staleCardRefused() async throws {
        let (deps, _, gym) = await setup()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("gym is too much")
        let message = try #require(viewModel.messages.last)
        var changed = gym
        changed.target = GoalTarget(metric: .count(unitLabel: "workouts"), value: 4, cadence: .weekly)
        try await deps.goals.save(changed)
        await viewModel.confirm(message)
        #expect(await target(of: gym.id, in: deps) == 4)
        guard case .failed = viewModel.messages.first(where: { $0.id == message.id })?.actionState else {
            Issue.record("expected a refusal")
            return
        }
    }

    @Test("'Not now' leaves everything as it is")
    func dismissed() async throws {
        let (deps, _, gym) = await setup()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("gym is too much")
        let message = try #require(viewModel.messages.last)
        viewModel.dismissAction(message)
        await viewModel.confirm(message)
        #expect(await target(of: gym.id, in: deps) == 5)
        #expect(viewModel.messages.first { $0.id == message.id }?.actionState == .dismissed)
    }

    @Test("A weekly summary is answered on the device: no AI request, figures from InIt")
    func weeklySummaryIsLocal() async throws {
        let (deps, gateway, _) = await setup()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("What did I accomplish this week?")
        #expect(await gateway.requests.isEmpty)
        guard case .weeklySummary = try #require(viewModel.messages.last?.action) else { Issue.record("no summary card")
            return
        }
    }

    @Test("'What can you help with?' is answered from the registry, without a model")
    func capabilitiesAreLocal() async throws {
        let (deps, gateway, _) = await setup(reminders: nil)
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("What can you help with?")
        #expect(await gateway.requests.isEmpty)
        let text = try #require(viewModel.messages.last?.text)
        #expect(!text.contains("remind"), "reminders aren't available in this build, so Milo doesn't offer them")
    }

    @Test("The gateway is told which actions and features this person has")
    func capabilitiesSent() async throws {
        let (deps, gateway, _) = await setup(reminders: InMemoryReminderScheduler())
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("how's it going with my goals?")
        let request = try #require(await gateway.requests.last)
        #expect(request.context.can?.contains("add_reminder") == true)
        #expect(request.context.features?.contains("reminders") == true)
        #expect(request.context.goals?.contains { $0.title == "Gym" } == true)
    }

    @Test("'I keep forgetting' sets a reminder only after confirmation and permission")
    func reminderFlow() async throws {
        let scheduler = InMemoryReminderScheduler(authorization: .notDetermined)
        let (deps, _, gym) = await setup(reminders: scheduler)
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("I keep forgetting the gym, remind me in the evening")
        let message = try #require(viewModel.messages.last)
        #expect(message.action == .addReminder(goalID: gym.id, title: "Gym", time: ReminderTime(hour: 19, minute: 0)))
        let before = await (try? deps.goals.goals(ownedBy: deps.currentUserID))?.first { $0.id == gym.id }
        #expect(before?.schedule?.reminders.isEmpty ?? true)
        await viewModel.confirm(message)
        let after = await (try? deps.goals.goals(ownedBy: deps.currentUserID))?.first { $0.id == gym.id }
        #expect(after?.schedule?.reminders == [ReminderTime(hour: 19, minute: 0)])
    }

    @Test("Without reminders on this device, no reminder card is offered")
    func noReminderWithoutScheduler() async {
        let (deps, _, _) = await setup(reminders: nil)
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("I keep forgetting the gym")
        #expect(viewModel.messages.last?.action == nil)
    }

    @Test("Built-in Milo (AI off) still offers the same verified actions")
    func actionsWithoutAI() async throws {
        let (deps, gateway, gym) = await setup(consent: .off)
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("gym is too much for me")
        #expect(await gateway.requests.isEmpty)
        guard case let .adjustGoal(id, _, _, to, _) = try #require(viewModel.messages.last?.action) else { Issue.record("no card")
            return
        }
        #expect(id == gym.id && to.value == 3)
    }

    @Test("Preferences are the person's to set, confirm and remove")
    func preferences() async {
        let (deps, _, _) = await setup()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.setPreferences(MiloPreferences(reminderTime: .morning))
        #expect(await deps.ai?.preferences?.preferences(for: deps.currentUserID).reminderTime == .morning)
        await viewModel.dismiss(MiloPattern(kind: .eveningPerson, evidence: ""))
        #expect(viewModel.preferences.dismissedPatterns.contains(.eveningPerson))
        await viewModel.resetPreferences()
        #expect(await deps.ai?.preferences?.preferences(for: deps.currentUserID) == MiloPreferences.none)
    }

    @Test("Development sample history lets InIt suggest a lighter target and notice evening check-ins")
    func sampleHistory() async throws {
        var deps = AppDependencies.preview
        deps.goals = InMemoryGoalRepository() // a new test account: no other check-ins
        deps.miloDeveloperTools = true // the owner's AI test build only
        deps.ai = AIServices(
            gateway: MockAIGateway(),
            settings: InMemoryAISettingsStore([deps.currentUserID: AISettings(externalProcessing: true, memoryEnabled: false)]),
            memories: InMemoryMiloMemoryRepository(),
            label: "Development mock (no AI model)",
            isMock: true,
            preferences: InMemoryMiloPreferenceStore()
        )
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        #expect(await viewModel.addSampleHistory())
        #expect(viewModel.patterns.contains { $0.kind == .eveningPerson })
        await viewModel.send("The sample gym goal is too much")
        guard case let .adjustGoal(_, title, from, to, _) = try #require(viewModel.messages.last?.action) else {
            Issue.record("no adjust card")
            return
        }
        #expect(title == "Gym (sample)" && from.value == 5 && to.value < 5)
    }

    @Test("A Milo adjustment changes only the number: the counting rule stays, and earlier periods keep their target")
    func adjustmentKeepsHowTheGoalCounts() async throws {
        let (deps, _, gym) = await setup()
        var everyCheckIn = gym
        everyCheckIn.target = GoalTarget(metric: .count(unitLabel: "workouts"), value: 5, cadence: .weekly, countsOncePerDay: false)
        try await deps.goals.save(everyCheckIn)
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("the gym is too much")
        let message = try #require(viewModel.messages.last)
        guard case let .adjustGoal(_, _, from, to, _) = try #require(message.action) else {
            Issue.record("no adjust card")
            return
        }
        #expect(from.countsOncePerDay == false && to.countsOncePerDay == false, "the card shows the same kind of commitment")
        await viewModel.confirm(message)
        let saved = try #require(await (try? deps.goals.goals(ownedBy: deps.currentUserID))?.first { $0.id == gym.id })
        #expect(saved.target.value == 3)
        #expect(saved.target.countsOncePerDay == false)
        #expect(saved.target.cadence == .weekly && saved.target.bound == .atLeast && saved.target.metric == everyCheckIn.target.metric)
        #expect(saved.targetSince == deps.dateProvider.now(), "set like the goal editor does")
    }

    @Test("A card whose target differs in more than its number is refused")
    func adjustmentCannotChangeTracking() {
        let from = GoalTarget(metric: .count(unitLabel: "workouts"), value: 5, cadence: .weekly, countsOncePerDay: false)
        #expect(from.changingValue(to: 3).differsOnlyInValue(from: from))
        #expect(!GoalTarget(metric: .count(unitLabel: "workouts"), value: 3, cadence: .weekly, countsOncePerDay: true)
            .differsOnlyInValue(from: from))
        #expect(!GoalTarget(metric: .count(unitLabel: "workouts"), value: 3, cadence: .daily).differsOnlyInValue(from: from))
    }

    @Test("Sample history never works in a build without Milo's development tools (friends' builds)")
    func noSampleHistoryForFriends() async {
        var deps = AppDependencies.preview
        deps.goals = InMemoryGoalRepository()
        #expect(deps.miloDeveloperTools == false)
        let viewModel = MiloViewModel(dependencies: deps)
        #expect(await viewModel.addSampleHistory() == false)
        #expect(await (try? deps.goals.goals(ownedBy: deps.currentUserID))?.isEmpty == true)
    }
}
