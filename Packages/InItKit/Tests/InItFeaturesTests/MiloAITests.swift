import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

/// The Milo screen with InIt AI behind it, using the deterministic mock gateway. The same view model
/// runs against the real gateway; only `AppDependencies.ai` differs.
@Suite("Milo with InIt AI")
@MainActor
struct MiloAITests {
    private func dependencies(
        consent: AISettings = AISettings(externalProcessing: true, memoryEnabled: true),
        behavior: MockAIGateway.Behavior = .normal
    ) -> (AppDependencies, MockAIGateway, InMemoryMiloMemoryRepository) {
        var deps = AppDependencies.preview
        let gateway = MockAIGateway(behavior: behavior)
        let memories = InMemoryMiloMemoryRepository()
        deps.ai = AIServices(
            gateway: gateway,
            settings: InMemoryAISettingsStore([deps.currentUserID: consent]),
            memories: memories,
            label: "Development mock (no AI model)",
            isMock: true,
            now: { DevelopmentFixtures.referenceDate }
        )
        return (deps, gateway, memories)
    }

    @Test("A build without AI keeps the built-in Milo and says so")
    func noAI() async {
        let viewModel = MiloViewModel(dependencies: .preview)
        await viewModel.load()
        #expect(!viewModel.offersAI)
        #expect(!viewModel.isLiveModel)
        await viewModel.send("plan my day")
        #expect(viewModel.messages.last?.source == .builtIn)
    }

    @Test("Without consent nothing is sent, and the screen says replies are built in")
    func withoutConsent() async {
        let (deps, gateway, _) = dependencies(consent: .off)
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        #expect(viewModel.offersAI)
        #expect(!viewModel.isLiveModel)
        await viewModel.send("plan my day")
        #expect(await gateway.requests.isEmpty)
        #expect(viewModel.messages.last?.source == .builtIn)
    }

    @Test("Turning consent on in settings makes the next reply live")
    func consentFlow() async {
        let (deps, gateway, _) = dependencies(consent: .off)
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        #expect(await viewModel.updateAISettings(AISettings(externalProcessing: true, memoryEnabled: false)))
        #expect(viewModel.isLiveModel)
        await viewModel.send("how's my week going?")
        #expect(await gateway.requests.map(\.task) == [.miloChat])
        #expect(viewModel.messages.last?.source == .live)
    }

    @Test("End to end: describe a goal, get a proposal, confirm it, and the existing goal system creates it once")
    func goalCreation() async throws {
        let (deps, gateway, _) = dependencies()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        let before = try await deps.goals.goals(ownedBy: deps.currentUserID).count
        await viewModel.send("I want to get healthier and start going to the gym again")
        #expect(await gateway.requests.last?.task == .goalsGenerate)
        let message = try #require(viewModel.messages.last { $0.proposal != nil })
        #expect(message.source == .live)
        #expect(try await deps.goals.goals(ownedBy: deps.currentUserID).count == before, "nothing before confirmation")
        let goal = try #require(await viewModel.approve(message))
        #expect(await viewModel.approve(message) == nil, "no duplicate submission")
        let saved = try await deps.goals.goals(ownedBy: deps.currentUserID)
        #expect(saved.count == before + 1)
        #expect(saved.contains { $0.id == goal.id && $0.visibility == .private && $0.title == "Work out twice a week" })
    }

    @Test("The gateway being down keeps Milo working with built-in replies and offers a retry")
    func offline() async throws {
        let (deps, gateway, _) = dependencies(behavior: .failing(.offline))
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("plan my day")
        let reply = try #require(viewModel.messages.last)
        #expect(reply.source == .fallback(.offline))
        #expect(!reply.text.isEmpty)
        await gateway.setBehavior(.normal)
        await viewModel.retry(reply)
        #expect(viewModel.messages.last?.source == .live)
    }

    @Test("Stopping a slow reply leaves no half answer and gives the message back to edit or resend")
    func cancel() async throws {
        let (deps, _, _) = dependencies(behavior: .slow(.seconds(10)))
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        let count = viewModel.messages.count
        let sending = Task { await viewModel.send("plan my day") }
        for _ in 0 ..< 100 where !viewModel.isThinking {
            try await Task.sleep(for: .milliseconds(10))
        }
        viewModel.cancelReply()
        await sending.value
        #expect(!viewModel.isThinking)
        #expect(viewModel.messages.count == count, "no half answer, and the message is back in the box")
        #expect(viewModel.draft == "plan my day")
        #expect(viewModel.thinkingSince == nil)
    }

    @Test("The waiting line is honest and only changes with time")
    func thinkingLines() {
        let start = Date()
        #expect(MiloView.thinkingLine(since: start, now: start.addingTimeInterval(1)) == "Milo is thinking…")
        #expect(MiloView.thinkingLine(since: start, now: start.addingTimeInterval(5)) == "Still thinking…")
        #expect(MiloView.thinkingLine(since: start, now: start.addingTimeInterval(10)).contains("longer than usual"))
    }

    @Test("A memory is kept only after the person says yes, and sensitive ones are never offered")
    func memory() async throws {
        let (deps, _, memories) = dependencies()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("Remember that I prefer evening workouts")
        let offer = try #require(viewModel.messages.last { $0.memoryProposal != nil })
        #expect(try await memories.memories(ownedBy: deps.currentUserID).isEmpty)
        await viewModel.decideMemory(offer, keep: true)
        let kept = try await memories.memories(ownedBy: deps.currentUserID)
        #expect(kept.map(\.content) == ["I prefer evening workouts"])
        #expect(kept.first?.consent == .approved)
        await viewModel.send("remember that I take medication for anxiety")
        #expect(viewModel.messages.last?.memoryProposal == nil)
        #expect(try await memories.memories(ownedBy: deps.currentUserID).count == 1)
    }

    @Test("Memory off: nothing is offered")
    func memoryOff() async throws {
        let (deps, _, memories) = dependencies(consent: AISettings(externalProcessing: true, memoryEnabled: false))
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("Remember that I like mornings")
        #expect(viewModel.messages.last?.memoryProposal == nil)
        #expect(try await memories.memories(ownedBy: deps.currentUserID).isEmpty)
    }

    @Test("Safety messages never reach the gateway, even with consent")
    func safety() async {
        let (deps, gateway, _) = dependencies()
        let viewModel = MiloViewModel(dependencies: deps)
        await viewModel.load()
        await viewModel.send("I don't want to be alive anymore")
        #expect(await gateway.requests.isEmpty)
        #expect(viewModel.messages.last?.source == .safety)
    }
}
