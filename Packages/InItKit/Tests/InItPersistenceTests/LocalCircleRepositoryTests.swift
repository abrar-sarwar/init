import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing

@Suite("Local circle repository")
struct LocalCircleRepositoryTests {
    private func makeRepo() -> LocalCircleRepository {
        LocalCircleRepository(store: LocalStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("circles-\(UUID().uuidString)")))
    }

    @Test("Owner creates, members join open circles, invite codes work, limits hold")
    func lifecycle() async throws {
        let repo = makeRepo()
        let owner = UserID(), alice = UserID(), bob = UserID()
        var circle = InItCore.Circle(name: "Test", visibility: .public, ownerID: owner, memberLimit: 2)
        try await repo.create(circle, ownerID: owner)
        #expect(await repo.membership(of: owner, in: circle.id) == .member(.owner))
        try await repo.join(circleID: circle.id, userID: alice)
        #expect(try await repo.circle(id: circle.id).memberCount == 2)
        await #expect(throws: CircleError.full) { try await repo.join(circleID: circle.id, userID: bob) }
        circle = try await repo.circle(id: circle.id)
        circle.memberLimit = nil
        try await repo.update(circle, by: owner)
        let code = try #require(await repo.inviteCode(for: circle.id, requestedBy: owner))
        #expect(try await repo.circle(id: circle.id).inviteCode.isEmpty, "codes are redacted from ordinary reads")
        #expect(await repo.inviteCode(for: circle.id, requestedBy: bob) == nil, "non-members can't read the code")
        await #expect(throws: CircleError.notAllowed) { try await repo.update(circle, by: alice) }
        let joined = try await repo.redeemInvite(code: code.lowercased(), userID: bob)
        #expect(joined.id == circle.id)
        #expect(await repo.members(of: circle.id).count == 3)
        await #expect(throws: CircleError.invalidCode) { _ = try await repo.redeemInvite(code: "NOPE", userID: bob) }
        await #expect(throws: CircleError.ownerCannotLeave) { try await repo.leave(circleID: circle.id, userID: owner) }
        try await repo.leave(circleID: circle.id, userID: alice)
        #expect(try await repo.circles(containing: alice).isEmpty)
        #expect(try await repo.circle(id: circle.id).memberCount == 2)
    }

    @Test("Request-only circles require approval; invite-only and private never appear in discovery")
    func visibilityRules() async throws {
        let repo = makeRepo()
        let owner = UserID(), user = UserID()
        let requestOnly = InItCore.Circle(name: "R", visibility: .requestOnly, ownerID: owner)
        let inviteOnly = InItCore.Circle(name: "I", visibility: .inviteOnly, ownerID: owner)
        let priv = InItCore.Circle(name: "P", visibility: .private, ownerID: owner)
        for c in [requestOnly, inviteOnly, priv] {
            try await repo.create(c, ownerID: owner)
        }
        #expect(try await repo.discoverableCircles().map(\.name) == ["R"])
        await #expect(throws: CircleError.notAllowed) { try await repo.join(circleID: requestOnly.id, userID: user) }
        try await repo.requestToJoin(circleID: requestOnly.id, userID: user)
        #expect(await repo.membership(of: user, in: requestOnly.id) == .requested)
        #expect(await repo.pendingRequests(for: requestOnly.id, requestedBy: owner) == [user])
        #expect(await repo.pendingRequests(for: requestOnly.id, requestedBy: user).isEmpty, "only admins see requests")
        await #expect(throws: CircleError.notAllowed) { try await repo.resolveRequest(
            circleID: requestOnly.id,
            userID: user,
            approve: true,
            by: user
        ) }
        await #expect(throws: CircleError.invalidCode) { _ = try await repo.redeemInvite(code: requestOnly.inviteCode, userID: UserID()) }
        await #expect(throws: CircleError.invalidCode) { _ = try await repo.redeemInvite(code: priv.inviteCode, userID: UserID()) }
        try await repo.resolveRequest(circleID: requestOnly.id, userID: user, approve: true, by: owner)
        await #expect(throws: CircleError.noSuchRequest) { try await repo.resolveRequest(
            circleID: requestOnly.id,
            userID: user,
            approve: true,
            by: owner
        ) }
        #expect(await repo.membership(of: user, in: requestOnly.id) == .member(.member))
        await #expect(throws: CircleError.notAllowed) { try await repo.join(circleID: inviteOnly.id, userID: user) }
    }

    @Test("Seeded communities keep their display count but never below real members")
    func seeding() async throws {
        let repo = LocalCircleRepository(
            store: LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("circles-\(UUID().uuidString)")),
            seed: (DevelopmentFixtures.discoverableCircles, DevelopmentFixtures.sampleMemberships)
        )
        let study = try await repo.circle(id: DevelopmentFixtures.studyLockIn.id)
        #expect(study.memberCount == DevelopmentFixtures.studyLockIn.memberCount)
        #expect(await repo.membership(of: study.ownerID, in: study.id) == .member(.owner))
        #expect(await repo.members(of: study.id).count >= 2)
        try await repo.join(circleID: study.id, userID: UserID())
        #expect(
            try await repo.circle(id: study.id).memberCount == DevelopmentFixtures.studyLockIn.memberCount,
            "display count unchanged by one join"
        )
    }
}
