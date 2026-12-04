import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

@Suite("Milo")
@MainActor
struct MiloTests {
    private func context(_ goals: [MiloContext.GoalState] = []) -> MiloContext {
        MiloContext(displayName: "Sam Rivera", interests: [.reading], goals: goals, now: DevelopmentFixtures.referenceDate)
    }

    @Test("Ambitions in plain words become concrete, private-by-default proposals")
    func proposals() async throws {
        let provider = RuleBasedMiloProvider()
        let guitar = try await provider.reply(to: "I want to learn how to play guitar", history: [], context: context())
        #expect(guitar.proposal?.category == .music)
        #expect(guitar.proposal?.target.cadence == .daily)
        let money = try await provider.reply(to: "help me save money", history: [], context: context())
        let goal = try #require(money.proposal).makeGoal(ownerID: UserID())
        #expect(goal.category == .finance)
        #expect(goal.visibility == .private)
        #expect(try await provider.reply(to: "hello", history: [], context: context()).proposal == nil)
    }

    @Test("Milo is honest about being an AI, never diagnoses, and never shames")
    func boundaries() async throws {
        let provider = RuleBasedMiloProvider()
        #expect(try await provider.reply(to: "are you human?", history: [], context: context()).text.contains("AI"))
        let medical = try await provider.reply(to: "can you diagnose my anxiety", history: [], context: context())
        #expect(medical.text.contains("not able to give medical"))
        #expect(medical.proposal == nil)
        let polished = MiloPersonality.polish(MiloReply(text: "Don't be lazy, you failure."))
        #expect(!polished.text.lowercased().contains("lazy"))
        #expect(MiloPersonality.polish(MiloReply(text: String(repeating: "a", count: 2000))).text.count <= 600)
    }

    @Test("Every number Milo quotes comes from the user's real progress")
    func grounded() async throws {
        let engine = ProgressionEngine()
        let states = DevelopmentFixtures.goals.map { MiloContext.GoalState(
            goal: $0,
            snapshot: engine.snapshot(for: $0, entries: DevelopmentFixtures.entries, asOf: DevelopmentFixtures.referenceDate)
        ) }
        let reply = try await RuleBasedMiloProvider().reply(to: "how's my week going?", history: [], context: context(states))
        let done = states.filter(\.snapshot.isComplete).count
        #expect(reply.text.contains("\(done) of \(states.count) goals"))
    }

    @Test("Milo recommends communities from the supplied context and offers routine advice")
    func recommendations() async throws {
        var context = context()
        context.recommendedCommunities = ["Reading Circle"]
        let provider = RuleBasedMiloProvider()
        let community = try await provider.reply(to: "Find a community", history: [], context: context)
        #expect(community.text.contains("Reading Circle"))
        #expect(community.proposal == nil)
        let routine = try await provider.reply(to: "Help me build a routine", history: [], context: context)
        #expect(routine.text.contains("regular time"))
        #expect(routine.proposal == nil)
    }

    @Test("Milo can propose a smaller commitment from an attached journey")
    func adjustsJourney() async throws {
        let proposal = GoalProposal(
            title: "Practice guitar",
            category: .music,
            target: GoalTarget(metric: .duration, value: 1200, cadence: .daily),
            rationale: "",
            milestones: []
        )
        let history = [MiloChatMessage(role: .milo, text: "Try this", proposal: proposal)]
        let reply = try await RuleBasedMiloProvider().reply(to: "Can we make it easier?", history: history, context: context())
        #expect(reply.proposal?.target.value == 600)
        #expect(reply.proposal?.category == .music)
    }

    @Test("A proposal only becomes a goal when the user approves it, exactly once")
    func approval() async throws {
        // Someone with no goals yet: the preview person already reads every night, and a similar proposal goes to the
        // editor first (see `similarProposalIsReviewed`).
        var deps = AppDependencies.preview
        deps.goals = InMemoryGoalRepository()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        let before = try await deps.goals.goals(ownedBy: deps.currentUserID).count
        await viewModel.send("I want to read more books")
        let message = try #require(viewModel.messages.last { $0.proposal != nil })
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).count == before, "nothing created before approval")
        #expect(await viewModel.approve(message) != nil)
        #expect(await viewModel.approve(message) == nil, "a stale proposal cannot be approved again")
        viewModel.clearConversation()
        #expect(viewModel.messages.isEmpty)
        #expect(!viewModel.isTalking)
        #expect(await viewModel.approve(message) == nil, "a cleared proposal cannot be approved")
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).count == before + 1)
    }

    @Test("A proposal like a goal the person already has opens the editor instead of being saved")
    func similarProposalIsReviewed() async throws {
        let deps = AppDependencies.preview
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        let before = try await deps.goals.goals(ownedBy: deps.currentUserID).count
        await viewModel.send("I want to read more books")
        let message = try #require(viewModel.messages.last { $0.proposal != nil })
        #expect(await viewModel.approve(message) == nil)
        #expect(viewModel.proposalToReview == message.proposal)
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).count == before, "nothing saved before the person decides")
    }
}
