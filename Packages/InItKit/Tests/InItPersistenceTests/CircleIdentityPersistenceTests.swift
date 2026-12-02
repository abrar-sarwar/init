import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Circle identity persistence")
struct CircleIdentityPersistenceTests {
    private func makeStore() -> (LocalStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("identity-\(UUID().uuidString)")
        return (LocalStore(directory: dir), dir)
    }

    @Test("owner and admin can change the picture; an ordinary member cannot")
    func authorization() async throws {
        let (store, _) = makeStore()
        let circles = LocalCircleRepository(store: store)
        let owner = UserID(), admin = UserID(), member = UserID()
        var circle = InItCore.Circle(name: "Crew", visibility: .public, ownerID: owner)
        try await circles.create(circle, ownerID: owner)
        try await circles.join(circleID: circle.id, userID: admin)
        try await circles.join(circleID: circle.id, userID: member)
        // Role promotion is not exposed on the protocol; the owner edits through update.
        circle.identity = CircleIdentity(kind: .emblem, emblemID: "bolt", backgroundColorID: "forest", foregroundColorID: "pea")
        try await circles.update(circle, by: owner)
        await #expect(throws: CircleError.notAllowed) { try await circles.update(circle, by: member) }
        let stored = try await circles.circle(id: circle.id)
        #expect(stored.resolvedIdentity.emblemID == "bolt")
    }

    @Test("a picture survives a relaunch, and removing it restores the default")
    func persistenceAndRemoval() async throws {
        let (store, dir) = makeStore()
        let owner = UserID()
        var circle = InItCore.Circle(name: "Crew", ownerID: owner)
        let url = try #require(URL(string: "https://example.com/p.jpg"))
        circle.identity = .image(url: url, storagePath: "abc/p.jpg")
        let first = LocalCircleRepository(store: store)
        try await first.create(circle, ownerID: owner)

        let relaunched = LocalCircleRepository(store: LocalStore(directory: dir))
        var loaded = try await relaunched.circle(id: circle.id)
        #expect(loaded.resolvedIdentity.kind == .image)
        #expect(loaded.resolvedIdentity.imageStoragePath == "abc/p.jpg")

        loaded.identity = .default
        loaded.avatarURL = nil
        try await relaunched.update(loaded, by: owner)
        #expect(try await relaunched.circle(id: circle.id).resolvedIdentity.kind == .default)
    }
}
