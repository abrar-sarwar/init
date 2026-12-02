import Foundation
import InItFixtures
import InItPersistence
import Testing
@testable import InItCore
@testable import InItSupabase

/// Who is "signed in" for the repositories whose reads have no user argument (`members(of:)`, `circle(id:)`, discovery).
final class ViewerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var user: UserID?
    var current: UserID? {
        lock.withLock { user }
    }

    func set(_ value: UserID?) {
        lock.withLock { user = value }
    }
}

/// One circle repository under test and the way to act as a person.
struct CircleRig: Sendable {
    enum Kind: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case local = "LocalCircleRepository"
        case supabase = "SupabaseCircleRepository (simulated server)"
        var testDescription: String {
            rawValue
        }
    }

    let kind: Kind
    let repository: any CircleManaging & CircleMembershipObserving
    let viewer: ViewerBox
    let server: SimulatedCircleServer?

    static func make(_ kind: Kind, pollInterval: Duration = .milliseconds(10)) -> CircleRig {
        let viewer = ViewerBox()
        switch kind {
        case .local:
            let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("circles-\(UUID().uuidString)"))
            return CircleRig(kind: kind, repository: LocalCircleRepository(store: store), viewer: viewer, server: nil)
        case .supabase:
            let server = SimulatedCircleServer()
            let repository = SupabaseCircleRepository(
                server: server, snapshots: InMemoryCircleSnapshotStore(), currentViewer: { viewer.current }, pollInterval: pollInterval
            )
            return CircleRig(kind: kind, repository: repository, viewer: viewer, server: server)
        }
    }

    /// Acts as `user` and returns the repository.
    func `as`(_ user: UserID) -> any CircleManaging & CircleMembershipObserving {
        viewer.set(user)
        return repository
    }
}

/// The behaviours every circle repository must share, whether circles live on this device or on the server. The same
/// assertions run against `LocalCircleRepository` and against `SupabaseCircleRepository` over a simulation of migration 0029.
/// Where the two honestly differ (a full circle's code, who may remove an admin) the assertion states the shared floor.
@Suite("Circle repositories: shared behaviour")
struct CircleRepositoryConformanceTests {
    private let owner = UserID(), alice = UserID(), bob = UserID(), cam = UserID()

    @Test(
        "Creating makes the creator the owner; the owner reads the code, nobody else does, ordinary reads never carry it",
        arguments: CircleRig.Kind.allCases
    )
    func creation(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let circle = Circle(name: "Crew", visibility: .inviteOnly, ownerID: owner)
        try await rig.as(owner).create(circle, ownerID: owner)
        #expect(await rig.as(owner).membership(of: owner, in: circle.id) == .member(.owner))
        let code = try #require(await rig.as(owner).inviteCode(for: circle.id, requestedBy: owner))
        #expect(code.count >= 6)
        #expect(await rig.as(cam).inviteCode(for: circle.id, requestedBy: cam) == nil)
        #expect(try await rig.as(owner).circle(id: circle.id).inviteCode.isEmpty)
        #expect(try await rig.as(owner).circles(containing: owner).map(\.id) == [circle.id])
        #expect(try await rig.as(owner).circles(containing: owner).allSatisfy { $0.inviteCode.isEmpty })
        await #expect(throws: CircleError.notAllowed) { try await rig.as(cam).create(circle, ownerID: owner) }
    }

    @Test("A private circle has no code and cannot be joined or found by a stranger", arguments: CircleRig.Kind.allCases)
    func privateCircle(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let circle = Circle(name: "Quiet", visibility: .private, ownerID: owner)
        try await rig.as(owner).create(circle, ownerID: owner)
        #expect(await rig.as(owner).inviteCode(for: circle.id, requestedBy: owner) == nil)
        await #expect(throws: CircleError.notAllowed) { try await rig.as(cam).join(circleID: circle.id, userID: cam) }
        #expect(try await rig.as(cam).discoverableCircles().isEmpty)
        #expect(try await rig.as(cam).circles(containing: cam).isEmpty)
    }

    @Test(
        "Redeeming a code joins once, is idempotent, and fails the same way for wrong and unusable codes",
        arguments: CircleRig.Kind.allCases
    )
    func redeeming(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let invite = Circle(name: "Invite", visibility: .inviteOnly, ownerID: owner)
        let requestOnly = Circle(name: "Request", visibility: .requestOnly, ownerID: owner)
        let hidden = Circle(name: "Hidden", visibility: .private, ownerID: owner)
        for c in [invite, requestOnly, hidden] {
            try await rig.as(owner).create(c, ownerID: owner)
        }
        let code = try #require(await rig.as(owner).inviteCode(for: invite.id, requestedBy: owner))
        let joined = try await rig.as(alice).redeemInvite(code: " " + code.lowercased() + " ", userID: alice)
        #expect(joined.id == invite.id)
        #expect(await rig.as(alice).membership(of: alice, in: invite.id) == .member(.member))
        _ = try await rig.as(alice).redeemInvite(code: code, userID: alice)
        #expect(await rig.as(owner).members(of: invite.id).count == 2, "redeeming again adds nobody")
        #expect(try await rig.as(alice).circles(containing: alice).map(\.id) == [invite.id])
        await #expect(throws: CircleError.invalidCode) { _ = try await rig.as(bob).redeemInvite(code: "ZZZZZZ", userID: bob) }
        await #expect(throws: CircleError.invalidCode) { _ = try await rig.as(bob).redeemInvite(code: "", userID: bob) }
        // Request-only and private circles never admit by code; the failure is the same as for an unknown code.
        if kind == .local {
            await #expect(throws: CircleError.invalidCode) { _ = try await rig.as(bob).redeemInvite(
                code: requestOnly.inviteCode,
                userID: bob
            ) }
        } else if let server = rig.server {
            for id in [requestOnly.id, hidden.id] {
                let secret = try #require(await server.code(of: id.rawValue))
                await #expect(throws: CircleError.invalidCode) { _ = try await rig.as(bob).redeemInvite(code: secret, userID: bob) }
            }
        }
        #expect(await rig.as(owner).members(of: requestOnly.id) == [owner])
    }

    @Test("Member limits hold for joining and redeeming; a limit below the members is refused", arguments: CircleRig.Kind.allCases)
    func limits(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let open = Circle(name: "Open", visibility: .public, ownerID: owner, memberLimit: 2)
        try await rig.as(owner).create(open, ownerID: owner)
        try await rig.as(alice).join(circleID: open.id, userID: alice)
        await #expect(throws: CircleError.full) { try await rig.as(bob).join(circleID: open.id, userID: bob) }
        #expect(await rig.as(owner).members(of: open.id).count == 2)
        var edited = try await rig.as(owner).circle(id: open.id)
        edited.memberLimit = 1
        await #expect(throws: CircleError.limitBelowMembers) { try await rig.as(owner).update(edited, by: owner) }

        let invite = Circle(name: "Tiny", visibility: .inviteOnly, ownerID: owner, memberLimit: 2)
        try await rig.as(owner).create(invite, ownerID: owner)
        let code = try #require(await rig.as(owner).inviteCode(for: invite.id, requestedBy: owner))
        _ = try await rig.as(alice).redeemInvite(code: code, userID: alice)
        // A full circle's code answers "full" on the device and "invalid" on the server (which never says a code exists).
        await #expect(throws: (any Error).self) { _ = try await rig.as(bob).redeemInvite(code: code, userID: bob) }
        #expect(await rig.as(owner).members(of: invite.id).count == 2)
    }

    @Test("Request-only: request, see it as an admin only, approve or decline, never twice", arguments: CircleRig.Kind.allCases)
    func requests(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let circle = Circle(name: "Ask", visibility: .requestOnly, ownerID: owner)
        try await rig.as(owner).create(circle, ownerID: owner)
        await #expect(throws: CircleError.notAllowed) { try await rig.as(alice).join(circleID: circle.id, userID: alice) }
        try await rig.as(alice).requestToJoin(circleID: circle.id, userID: alice)
        try await rig.as(alice).requestToJoin(circleID: circle.id, userID: alice)
        try await rig.as(bob).requestToJoin(circleID: circle.id, userID: bob)
        #expect(await rig.as(alice).membership(of: alice, in: circle.id) == .requested)
        #expect(await Set(rig.as(owner).pendingRequests(for: circle.id, requestedBy: owner)) == [alice, bob])
        #expect(await rig.as(alice).pendingRequests(for: circle.id, requestedBy: alice).isEmpty)
        await #expect(throws: CircleError.notAllowed) { try await rig.as(alice).resolveRequest(
            circleID: circle.id,
            userID: alice,
            approve: true,
            by: alice
        ) }
        try await rig.as(owner).resolveRequest(circleID: circle.id, userID: alice, approve: true, by: owner)
        try await rig.as(owner).resolveRequest(circleID: circle.id, userID: bob, approve: false, by: owner)
        #expect(await rig.as(alice).membership(of: alice, in: circle.id) == .member(.member))
        #expect(await rig.as(bob).membership(of: bob, in: circle.id) == .notMember)
        await #expect(throws: CircleError.noSuchRequest) { try await rig.as(owner).resolveRequest(
            circleID: circle.id,
            userID: bob,
            approve: true,
            by: owner
        ) }
        #expect(await rig.as(owner).pendingRequests(for: circle.id, requestedBy: owner).isEmpty)
    }

    @Test(
        "Open circles are joined directly (and again is a no-op); discovery lists open and request-only only",
        arguments: CircleRig.Kind.allCases
    )
    func openAndDiscovery(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let open = Circle(name: "Open", visibility: .public, ownerID: owner)
        let ask = Circle(name: "Ask", visibility: .requestOnly, ownerID: owner)
        let invite = Circle(name: "Invite", visibility: .inviteOnly, ownerID: owner)
        let hidden = Circle(name: "Hidden", visibility: .private, ownerID: owner)
        for c in [open, ask, invite, hidden] {
            try await rig.as(owner).create(c, ownerID: owner)
        }
        #expect(try await Set(rig.as(cam).discoverableCircles().map(\.name)) == ["Open", "Ask"])
        #expect(try await rig.as(cam).discoverableCircles().allSatisfy { $0.inviteCode.isEmpty })
        try await rig.as(alice).join(circleID: open.id, userID: alice)
        try await rig.as(alice).join(circleID: open.id, userID: alice)
        #expect(await rig.as(owner).members(of: open.id).count == 2)
        await #expect(throws: CircleError.notAllowed) { try await rig.as(alice).join(circleID: invite.id, userID: alice) }
        #expect(try await rig.as(alice).circle(id: open.id).memberCount == 2)
        await #expect(throws: (any Error).self) { _ = try await rig.as(cam).circle(id: UUID().circleID) }
    }

    @Test(
        "Leaving and removing: owners cannot leave, members can, only owner and admins remove, never an owner",
        arguments: CircleRig.Kind.allCases
    )
    func leavingAndRemoving(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let circle = Circle(name: "Crew", visibility: .public, ownerID: owner)
        try await rig.as(owner).create(circle, ownerID: owner)
        for user in [alice, bob, cam] {
            try await rig.as(user).join(circleID: circle.id, userID: user)
        }
        await #expect(throws: CircleError.ownerCannotLeave) { try await rig.as(owner).leave(circleID: circle.id, userID: owner) }
        try await rig.as(alice).leave(circleID: circle.id, userID: alice)
        #expect(await rig.as(owner).membership(of: alice, in: circle.id) == .notMember)
        #expect(try await rig.as(alice).circles(containing: alice).isEmpty)
        await #expect(throws: CircleError.notAllowed) { try await rig.as(bob).removeMember(circleID: circle.id, userID: cam, by: bob) }
        try await rig.as(owner).removeMember(circleID: circle.id, userID: bob, by: owner)
        #expect(await rig.as(owner).members(of: circle.id).sorted { $0.description < $1.description } == [owner, cam]
            .sorted { $0.description < $1.description })
        // Nobody removes the owner: refused on the server, ignored on the device; either way the owner stays.
        try? await rig.as(owner).removeMember(circleID: circle.id, userID: owner, by: owner)
        try? await rig.as(cam).removeMember(circleID: circle.id, userID: owner, by: cam)
        #expect(await rig.as(owner).membership(of: owner, in: circle.id) == .member(.owner))
    }

    @Test("Ownership moves to a member, the old owner becomes an admin and may then leave", arguments: CircleRig.Kind.allCases)
    func transfer(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let circle = Circle(name: "Handover", visibility: .public, ownerID: owner)
        try await rig.as(owner).create(circle, ownerID: owner)
        try await rig.as(alice).join(circleID: circle.id, userID: alice)
        await #expect(throws: CircleError.notAllowed) {
            try await rig.as(alice).transferOwnership(circleID: circle.id, to: alice, by: alice)
        }
        await #expect(throws: CircleError.notAllowed) { try await rig.as(owner).transferOwnership(circleID: circle.id, to: cam, by: owner) }
        try await rig.as(owner).transferOwnership(circleID: circle.id, to: alice, by: owner)
        #expect(await rig.as(alice).membership(of: alice, in: circle.id) == .member(.owner))
        #expect(await rig.as(owner).membership(of: owner, in: circle.id) == .member(.admin))
        try await rig.as(owner).leave(circleID: circle.id, userID: owner)
        #expect(await rig.as(alice).members(of: circle.id) == [alice])
    }

    @Test("Only owners and admins edit a circle", arguments: CircleRig.Kind.allCases)
    func editing(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let circle = Circle(name: "Old name", visibility: .public, ownerID: owner)
        try await rig.as(owner).create(circle, ownerID: owner)
        try await rig.as(alice).join(circleID: circle.id, userID: alice)
        var edited = try await rig.as(owner).circle(id: circle.id)
        edited.name = "New name"
        edited.tagline = "A tagline"
        await #expect(throws: CircleError.notAllowed) { try await rig.as(alice).update(edited, by: alice) }
        try await rig.as(owner).update(edited, by: owner)
        let read = try await rig.as(alice).circle(id: circle.id)
        #expect(read.name == "New name" && read.tagline == "A tagline" && read.visibility == .public)
        edited.tagline = nil
        try await rig.as(owner).update(edited, by: owner)
        #expect(try await rig.as(alice).circle(id: circle.id).tagline == nil, "clearing a field clears it")
    }

    @Test(
        "Membership changes are observed: not a member, then a member after redeeming, then not after leaving",
        arguments: CircleRig.Kind.allCases
    )
    func observation(_ kind: CircleRig.Kind) async throws {
        let rig = CircleRig.make(kind)
        let circle = Circle(name: "Watched", visibility: .inviteOnly, ownerID: owner)
        try await rig.as(owner).create(circle, ownerID: owner)
        let code = try #require(await rig.as(owner).inviteCode(for: circle.id, requestedBy: owner))
        let stream = await rig.as(alice).membershipChanges(of: alice, in: circle.id)
        var iterator = stream.makeAsyncIterator()
        #expect(await iterator.next() == .notMember)
        _ = try await rig.as(alice).redeemInvite(code: code, userID: alice)
        #expect(await iterator.next() == .member(.member))
        try await rig.as(alice).leave(circleID: circle.id, userID: alice)
        #expect(await iterator.next() == .notMember)
    }
}

private extension UUID {
    var circleID: CircleID {
        CircleID(self)
    }
}
