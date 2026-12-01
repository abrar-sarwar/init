import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("Circle inbox")
@MainActor
struct MessagesTests {
    @Test("The inbox counts visible unread messages, persists pins, and removes revoked conversations")
    func authorizedInbox() async throws {
        var dependencies = AppDependencies.preview
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID())"))
        let manager = LocalCircleRepository(store: store)
        let repo = LocalMessageRepository(store: store, membership: manager)
        let viewer = dependencies.currentUserID
        let owner = UserID()
        let blocked = UserID()
        let circle = Circle(name: "Garden", visibility: .public, ownerID: owner)
        let unrelated = Circle(name: "Unrelated", visibility: .public, ownerID: blocked)
        dependencies.circles = manager
        dependencies.circleManager = manager
        dependencies.messages = repo
        try await manager.create(circle, ownerID: owner)
        try await manager.create(unrelated, ownerID: blocked)
        try await manager.join(circleID: circle.id, userID: viewer)
        try await manager.join(circleID: circle.id, userID: blocked)
        let readAt = DevelopmentFixtures.referenceDate
        await repo.markRead(through: readAt, in: circle.id, viewer: viewer)
        await dependencies.blocks.setBlocked(true, user: blocked, by: viewer)

        let own = CircleMessage(circleID: circle.id, authorID: viewer, text: "My note", sentAt: readAt.addingTimeInterval(1))
        try await repo.send(own)
        try await repo.send(CircleMessage(
            circleID: circle.id,
            authorID: owner,
            text: "Garden update",
            sentAt: readAt.addingTimeInterval(2)
        ))
        try await repo.send(CircleMessage(
            circleID: circle.id,
            authorID: blocked,
            text: "Hidden update",
            sentAt: readAt.addingTimeInterval(3)
        ))
        try await repo.send(CircleMessage(
            circleID: circle.id,
            authorID: owner,
            text: "Hidden cheer",
            sentAt: readAt.addingTimeInterval(4),
            cheerRecipientID: blocked
        ))

        let inbox = MessagesViewModel(dependencies: dependencies)
        await inbox.load()
        let conversation = try #require(inbox.state.value?.first)
        #expect(inbox.state.value?.map(\.id) == [circle.id])
        #expect(conversation.latest?.text == "Garden update")
        #expect(conversation.unread == 1)
        await inbox.setPinned(conversation, to: true)
        #expect(inbox.state.value?.first?.isPinned == true)

        let changes = await manager.membershipChanges(of: viewer, in: circle.id)
        var iterator = changes.makeAsyncIterator()
        #expect(await iterator.next() == .member(.member))
        try await manager.removeMember(circleID: circle.id, userID: viewer, by: owner)
        #expect(await iterator.next() == .notMember)
        await inbox.load()
        #expect(inbox.state.value?.isEmpty == true)
        await #expect(throws: MessageError.notMember) {
            try await repo.messages(in: circle.id, viewer: viewer, before: nil, limit: 10)
        }
        await #expect(throws: MessageError.notMember) {
            try await repo.edit(messageID: own.id, text: "Edited after leaving", by: viewer)
        }
    }
}
