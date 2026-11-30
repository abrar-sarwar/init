import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Local message repository")
struct LocalMessageRepositoryTests {
    @Test("Members post, react, reply and delete; non-members and non-admins are refused")
    func rules() async throws {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("msgs-\(UUID().uuidString)"))
        let circles = LocalCircleRepository(store: store)
        let owner = UserID(), member = UserID(), outsider = UserID()
        let circle = InItCore.Circle(name: "Chat", visibility: .public, ownerID: owner)
        try await circles.create(circle, ownerID: owner)
        try await circles.join(circleID: circle.id, userID: member)
        let repo = LocalMessageRepository(store: store, membership: circles)

        var stream = repo.updates(in: circle.id).makeAsyncIterator()
        #expect(await stream.next() == [])

        let first = CircleMessage(circleID: circle.id, authorID: member, text: "  hello  ")
        try await repo.send(first)
        #expect(await stream.next()?.map(\.text) == ["hello"], "live update delivered, text trimmed")
        await #expect(throws: MessageError.notMember) { try await repo.send(CircleMessage(
            circleID: circle.id,
            authorID: outsider,
            text: "hi"
        )) }
        await #expect(throws: MessageError.empty) { try await repo.send(CircleMessage(circleID: circle.id, authorID: member, text: "   ")) }
        await #expect(throws: MessageError.notMember) { try await repo.send(CircleMessage(
            circleID: circle.id,
            authorID: member,
            text: "x",
            kind: .announcement
        )) }
        try await repo.send(CircleMessage(circleID: circle.id, authorID: owner, text: "Welcome", kind: .announcement, replyTo: first.id))

        try await repo.toggleReaction(messageID: first.id, emoji: "🔥", by: owner)
        try await repo.toggleReaction(messageID: first.id, emoji: "🔥", by: member)
        try await repo.toggleReaction(messageID: first.id, emoji: "🔥", by: owner)
        var all = try await repo.messages(in: circle.id, before: nil, limit: 50)
        #expect(all.first?.reactions["🔥"] == [member])
        await #expect(throws: MessageError.notMember) { try await repo.toggleReaction(messageID: first.id, emoji: "🔥", by: outsider) }

        await #expect(throws: MessageError.notAuthor) { try await repo.delete(messageID: all[1].id, by: member) }
        try await repo.delete(messageID: first.id, by: owner)
        all = try await repo.messages(in: circle.id, before: nil, limit: 50)
        #expect(all.first?.isDeleted == true)
        #expect(all.first?.text == "")
        #expect(try await repo.messages(in: circle.id, before: nil, limit: 1).count == 1)
    }
}
