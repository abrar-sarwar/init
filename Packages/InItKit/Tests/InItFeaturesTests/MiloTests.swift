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

    @Test("A proposal only becomes a goal when the user approves it, exactly once")
    func approval() async throws {
        let deps = AppDependencies.preview
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        let before = try await deps.goals.goals(ownedBy: deps.currentUserID).count
        await viewModel.send("I want to read more books")
        let message = try #require(viewModel.messages.last { $0.proposal != nil })
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).count == before, "nothing created before approval")
        #expect(await viewModel.approve(message) != nil)
        let accepted = try #require(viewModel.messages.first { $0.id == message.id })
        #expect(await viewModel.approve(accepted) == nil, "second approval is a no-op")
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).count == before + 1)
    }
}
