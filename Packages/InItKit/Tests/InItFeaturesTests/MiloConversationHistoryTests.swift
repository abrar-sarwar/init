import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing
@testable import InItFeatures

/// Milo's saved conversations: restored after a relaunch, kept apart per account, deletable, can be switched off,
/// and never sent as a whole or turned into memories.
@Suite("Milo conversation history")
@MainActor
struct MiloConversationHistoryTests {
    private func deps(
        user: UserID = DevelopmentFixtures.currentUserID,
        store: any MiloConversationStore,
        gateway: MockAIGateway = MockAIGateway(),
        memories: InMemoryMiloMemoryRepository = InMemoryMiloMemoryRepository(),
        consent: Bool = true
    ) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.currentUserID = user
        deps.miloConversations = store
        deps.ai = AIServices(
            gateway: gateway,
            settings: InMemoryAISettingsStore([user: AISettings(externalProcessing: consent, memoryEnabled: false)]),
            memories: memories,
            label: "Development mock (no AI model)",
            isMock: true,
            preferences: InMemoryMiloPreferenceStore()
        )
        return deps
    }

    private func userTexts(_ viewModel: MiloViewModel) -> [String] {
        viewModel.messages.filter { $0.role == .user }.map(\.text)
    }

    /// Waits for the debounced save to land.
    private func settle(_ viewModel: MiloViewModel) async {
        await viewModel.saveTask?.value
    }

    @Test("A conversation survives a relaunch (a new view model over the same file)")
    func survivesRelaunch() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = MiloViewModel(dependencies: deps(store: LocalMiloConversationStore(store: LocalStore(directory: directory))))
        await first.load()
        await first.send("Help me read more")
        await settle(first)

        // "Relaunch": new store and view model reading the same directory.
        let second = MiloViewModel(dependencies: deps(store: LocalMiloConversationStore(store: LocalStore(directory: directory))))
        await second.load()
        #expect(userTexts(second) == ["Help me read more"])
        #expect(second.messages.count == first.messages.count)
        #expect(second.savedConversations.count == 1)
    }

    @Test("Another account on the same phone never sees the conversation")
    func isolatedPerAccount() async {
        let store = InMemoryMiloConversationStore()
        let alice = MiloViewModel(dependencies: deps(store: store))
        await alice.load()
        await alice.send("My private plan")
        await settle(alice)

        let other = UserID(UUID())
        let bob = MiloViewModel(dependencies: deps(user: other, store: store))
        await bob.load()
        #expect(userTexts(bob).isEmpty)
        #expect(bob.savedConversations.isEmpty)
        #expect(await store.conversations(for: other).isEmpty)
        #expect(await store.conversations(for: DevelopmentFixtures.currentUserID).count == 1)
    }

    @Test("New conversation keeps the old one in history; delete one; delete all")
    func newDeleteAndDeleteAll() async throws {
        let store = InMemoryMiloConversationStore()
        let viewModel = MiloViewModel(dependencies: deps(store: store))
        await viewModel.load()
        await viewModel.send("First chat")
        await settle(viewModel)
        viewModel.startNewConversation()
        await settle(viewModel)
        #expect(viewModel.messages.isEmpty)
        await viewModel.send("Second chat")
        await settle(viewModel)
        #expect(viewModel.savedConversations.count == 2)

        let firstID = try #require(viewModel.savedConversations.first { $0.title == "First chat" }?.id)
        await viewModel.deleteConversation(firstID)
        #expect(viewModel.savedConversations.map(\.title) == ["Second chat"])
        #expect(userTexts(viewModel) == ["Second chat"], "deleting another conversation leaves the open one")

        await viewModel.deleteAllConversations()
        #expect(viewModel.savedConversations.isEmpty)
        #expect(viewModel.messages.isEmpty)
        #expect(await store.conversations(for: DevelopmentFixtures.currentUserID).isEmpty)
    }

    @Test("With saving off nothing new is written, and the choice is remembered")
    func savingOff() async {
        let store = InMemoryMiloConversationStore()
        let viewModel = MiloViewModel(dependencies: deps(store: store))
        await viewModel.load()
        await viewModel.setSavesConversations(false)
        await viewModel.send("Don't keep this")
        await settle(viewModel)
        #expect(await store.conversations(for: DevelopmentFixtures.currentUserID).isEmpty)

        let relaunched = MiloViewModel(dependencies: deps(store: store))
        await relaunched.load()
        #expect(relaunched.savesConversations == false)
        #expect(userTexts(relaunched).isEmpty)
    }

    @Test("Saved conversations never become memories, and only recent turns are sent")
    func noMemoriesAndMinimalContext() async throws {
        let store = InMemoryMiloConversationStore()
        let gateway = MockAIGateway()
        let memories = InMemoryMiloMemoryRepository()
        let user = DevelopmentFixtures.currentUserID
        // An old conversation (two days ago) reopened after a relaunch. Measured from the fixtures' frozen clock that
        // the view model uses, not the wall clock: otherwise the test fails once the real date passes the fixtures'.
        let old = DevelopmentFixtures.referenceDate.addingTimeInterval(-2 * 86_400)
        await store.save(MiloSavedConversation(startedAt: old, updatedAt: old, messages: [
            MiloSavedMessage(role: .user, text: "Something from two days ago", sentAt: old),
            MiloSavedMessage(role: .milo, text: "An old reply", sentAt: old)
        ]), for: user)
        let viewModel = MiloViewModel(dependencies: deps(store: store, gateway: gateway, memories: memories))
        await viewModel.load()
        #expect(userTexts(viewModel) == ["Something from two days ago"])
        await viewModel.send("Help me plan my evening")
        let request = try #require(await gateway.requests.last)
        #expect(!request.history.contains { $0.text.contains("two days ago") }, "old turns aren't sent again")
        #expect(request.history.count <= 6)
        #expect(await (try? memories.memories(ownedBy: user))?.isEmpty ?? true, "history is never promoted to memory")
    }

    @Test("A restored card is a note, never a button that could be confirmed again")
    func restoredCardsAreNotes() async throws {
        let store = InMemoryMiloConversationStore()
        var dependencies = deps(store: store)
        let gym = Goal(
            ownerID: dependencies.currentUserID, title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "workouts"), value: 5, cadence: .weekly),
            createdAt: Date().addingTimeInterval(-30 * 86_400)
        )
        try await dependencies.goals.save(gym)
        dependencies.miloConversations = store
        let viewModel = MiloViewModel(dependencies: dependencies)
        await viewModel.load()
        await viewModel.send("Five days at the gym is too much")
        let card = try #require(viewModel.messages.last)
        #expect(card.action != nil)
        await settle(viewModel)

        let relaunched = MiloViewModel(dependencies: dependencies)
        await relaunched.load()
        let restored = try #require(relaunched.messages.first { $0.id == card.id })
        #expect(restored.action == nil)
        #expect(restored.restoredNote?.contains("Gym") == true)
    }

    @Test("Account deletion removes saved conversations and resets the switch")
    func wipedWithAccount() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalMiloConversationStore(store: LocalStore(directory: directory))
        let user = DevelopmentFixtures.currentUserID
        let other = UserID(UUID())
        let now = Date()
        let chat = MiloSavedConversation(startedAt: now, updatedAt: now, messages: [MiloSavedMessage(role: .user, text: "hi", sentAt: now)])
        await store.save(chat, for: user)
        await store.save(chat, for: other)
        await store.setSaving(false, for: user)
        await store.wipeLocalData(for: user)
        #expect(await store.conversations(for: user).isEmpty)
        #expect(await store.isSaving(for: user))
        #expect(await store.conversations(for: other).count == 1, "only that account's data goes")
    }

    @Test("Quick saves never overwrite each other, and a delete can't be undone by a save in flight (file store)")
    func savesAreSerialized() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalMiloConversationStore(store: LocalStore(directory: directory))
        let viewModel = MiloViewModel(dependencies: deps(store: store))
        await viewModel.load()
        for round in 0 ..< 5 {
            await viewModel.send("Chat \(round)")
            viewModel.startNewConversation() // no waiting in between
        }
        await settle(viewModel)
        #expect(await store.conversations(for: DevelopmentFixtures.currentUserID).count == 5)

        await viewModel.send("One more")
        await viewModel.deleteAllConversations() // while that save may still be running
        await settle(viewModel)
        #expect(await store.conversations(for: DevelopmentFixtures.currentUserID).isEmpty)
    }
}
