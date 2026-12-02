import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Circle picture across accounts")
struct CircleCrossAccountTests {
    @Test("a member sees the new picture on the next load, with no recreation, and a relaunch keeps it")
    func memberSeesUpdate() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("xacct-\(UUID().uuidString)")
        let circles = LocalCircleRepository(store: LocalStore(directory: dir))
        let alice = UserID(), bob = UserID()
        var circle = InItCore.Circle(name: "Crew", visibility: .public, ownerID: alice)
        try await circles.create(circle, ownerID: alice)
        try await circles.join(circleID: circle.id, userID: bob)
        #expect(try await circles.circles(containing: bob).first?.resolvedIdentity.kind == .default)

        circle = try await circles.circle(id: circle.id)
        circle.identity = CircleIdentity(kind: .emblem, emblemID: "star", backgroundColorID: "butter", foregroundColorID: "ink")
        try await circles.update(circle, by: alice)

        let seen = try #require(try await circles.circles(containing: bob).first)
        #expect(seen.id == circle.id, "same circle, not a new one")
        #expect(seen.resolvedIdentity.emblemID == "star")

        let relaunched = LocalCircleRepository(store: LocalStore(directory: dir))
        #expect(try await relaunched.circles(containing: bob).first?.resolvedIdentity.emblemID == "star")
        await #expect(throws: CircleError.notAllowed) { try await relaunched.update(seen, by: bob) }
    }

    @Test("an uploaded photo gets a new URL each time, so caches never serve the old picture")
    func newURLPerUpload() throws {
        let a = try CircleIdentity.image(url: #require(URL(string: "https://x/c/1.jpg")))
        let b = try CircleIdentity.image(url: #require(URL(string: "https://x/c/2.jpg")))
        #expect(a != b)
        #expect(a.imageURL != b.imageURL)
    }
}
