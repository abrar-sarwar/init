import Foundation
import InItFixtures
import Testing
@testable import InItCore
@testable import InItSupabase

@Suite("SupabaseCircleRepository: mapping, errors, offline copy, adoption, observation")
struct SupabaseCircleRepositoryTests {
    private let owner = UserID(), alice = UserID(), bob = UserID()

    private func make(
        local: (@Sendable (UserID) async -> [Circle])? = nil,
        snapshots: InMemoryCircleSnapshotStore = InMemoryCircleSnapshotStore(),
        poll: Duration = .milliseconds(10)
    ) -> (repo: SupabaseCircleRepository, server: SimulatedCircleServer, viewer: ViewerBox, snapshots: InMemoryCircleSnapshotStore) {
        let server = SimulatedCircleServer()
        let viewer = ViewerBox()
        let repo = SupabaseCircleRepository(
            server: server, snapshots: snapshots, currentViewer: { viewer.current }, localCircles: local, pollInterval: poll
        )
        return (repo, server, viewer, snapshots)
    }

    // MARK: Request and response mapping

    @Test("A circle card from the server decodes (snake_case, fractional dates) and becomes a Circle with no invite code")
    func decodesCard() throws {
        let json = """
        [{"id":"20000000-0000-4000-8000-0000000000c1","owner_id":"20000000-0000-4000-8000-0000000000a1","name":"Crew","tagline":"t",
          "about":null,"rules":null,"visibility":"request_only","member_count":3,"member_limit":10,
          "focus_categories":["personal_projects","fitness","from_the_future"],"message_of_the_day":null,"theme_id":"forest",
          "pod_style_id":null,"pod_decoration_id":"fireflies","identity_kind":"emblem","avatar_path":null,"emblem_id":"leaf",
          "background_color_id":"forest","foreground_color_id":"cream","pattern_id":"dots","initials":null,"is_official":false,
          "leaderboard_enabled":true,"created_at":"2026-12-02T10:00:00.25+00:00","my_role":"admin","my_request_pending":false}]
        """
        let rows = try PostgrestCircleServer.decoder().decode([CircleCardRow].self, from: Data(json.utf8))
        let circle = try SupabaseCircleRepository.circle(from: #require(rows.first))
        #expect(circle.visibility == .requestOnly && circle.memberCount == 3 && circle.memberLimit == 10)
        #expect(circle.focusCategories == [.personalProjects, .fitness], "unknown categories are skipped")
        #expect(circle.inviteCode.isEmpty)
        #expect(circle.podDecorationID == "fireflies" && circle.themeID == "forest")
        #expect(circle.resolvedIdentity.kind == .emblem && circle.resolvedIdentity.emblemID == "leaf")
        #expect(rows.first?.myRole == "admin")
    }

    @Test("Writes send null to clear, leave owner-only fields out for admins, and never send what the server owns")
    func encodesWrites() throws {
        var circle = Circle(name: "Crew", visibility: .inviteOnly, ownerID: owner, memberLimit: 5, focusCategories: [.habitReduction])
        circle.tagline = nil
        circle.themeID = "Not Valid!"
        circle.podDecorationID = "fireflies"
        circle.isOfficial = true
        circle.identity = try CircleIdentity.image(url: #require(URL(string: "file:///tmp/x.jpg")))
        let ownerWrite = SupabaseCircleRepository.write(circle, ownerFields: true, forCreation: true)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(ownerWrite)) as? [String: Any])
        #expect(object["tagline"] is NSNull, "nil clears the field")
        #expect(object["visibility"] as? String == "invite_only")
        #expect(object["focus_categories"] as? [String] == ["habit_reduction"])
        #expect(object["theme_id"] is NSNull, "an id the database would refuse is not sent")
        #expect(object["identity_kind"] as? String == "default", "a photo that exists only on this device is sent as the default emblem")
        #expect(object["avatar_path"] is NSNull)
        #expect(object["id"] as? String == circle.id.description && object["owner_id"] as? String == owner.description)
        #expect(object["is_official"] == nil && object["pod_decoration_id"] == nil && object["invite_code"] == nil)

        let adminWrite = SupabaseCircleRepository.write(circle, ownerFields: false, forCreation: false)
        let admin = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(adminWrite)) as? [String: Any])
        #expect(Set(admin.keys) == [
            "name",
            "tagline",
            "identity_kind",
            "avatar_path",
            "emblem_id",
            "background_color_id",
            "foreground_color_id",
            "pattern_id",
            "initials"
        ])
    }

    @Test("Adoption sends every parameter of adopt_local_circle, null when empty")
    func adoptParameters() {
        let write = SupabaseCircleRepository.write(Circle(name: "Mine", ownerID: owner), ownerFields: true, forCreation: true)
        let parameters = PostgrestCircleServer.adoptParameters(write, createdAt: Date(timeIntervalSince1970: 0))
        #expect(Set(parameters.keys) == [
            "circle_id", "circle_name", "circle_visibility", "circle_tagline", "circle_about", "circle_rules", "circle_member_limit",
            "circle_categories", "circle_theme_id", "circle_leaderboard", "circle_created_at",
        ])
        #expect(parameters["circle_visibility"] == RPCValue.string("private"), "private by default")
        #expect(parameters["circle_member_limit"] == RPCValue.null && parameters["circle_about"] == RPCValue.null)
    }

    // MARK: Errors

    @Test("What the server raises becomes the error the screens already show")
    func errorMapping() {
        func map(_ message: String, _ code: String? = "P0001") -> String {
            String(describing: SupabaseCircleRepository.mapped(CircleServerError(message: message, code: code)))
        }
        #expect(map("circle_full") == String(describing: CircleError.full))
        #expect(map("owner_cannot_leave") == String(describing: CircleError.ownerCannotLeave))
        #expect(map("limit_below_members") == String(describing: CircleError.limitBelowMembers))
        #expect(map("no_such_request") == String(describing: CircleError.noSuchRequest))
        #expect(map("rate_limited") == String(describing: CircleError.tooManyAttempts))
        #expect(map("not_allowed", "42501") == String(describing: CircleError.notAllowed))
        #expect(map("too_many_circles") == String(describing: CircleError.notAllowed))
        #expect(map("new row violates row-level security policy", "42501") == String(describing: CircleError.notAllowed))
        #expect(map("duplicate key value violates unique constraint", "23505") == String(describing: CircleError.notAllowed))
        #expect(map("no_such_circle", "P0002") == String(describing: RepositoryError.notFound))
        #expect(map("not authenticated", "28000") == String(describing: RepositoryError.unauthorized))
        if case .unavailable = SupabaseCircleRepository.mapped(URLError(.notConnectedToInternet)) as? RepositoryError {} else {
            Issue.record("a connection failure is reported as unavailable")
        }
        #expect(SupabaseCircleRepository.mapped(CircleServerError(message: "boom", code: "XX000")) is RepositoryError)
    }

    @Test("Too many wrong codes surface as tooManyAttempts, and a wrong code never says why")
    func rateLimit() async throws {
        let (repo, _, viewer, _) = make()
        viewer.set(bob)
        for _ in 0 ..< 8 {
            await #expect(throws: CircleError.invalidCode) { _ = try await repo.redeemInvite(code: "AAAAAAAAAA", userID: bob) }
        }
        await #expect(throws: CircleError.tooManyAttempts) { _ = try await repo.redeemInvite(code: "AAAAAAAAAA", userID: bob) }
    }

    @Test("Signed out: reads that need a viewer refuse; a viewer other than the signed-in one is the server's to reject")
    func signedOut() async {
        let (repo, _, viewer, _) = make()
        viewer.set(nil)
        await #expect(throws: RepositoryError.unauthorized) { _ = try await repo.discoverableCircles() }
        await #expect(throws: RepositoryError.unauthorized) { _ = try await repo.circle(id: CircleID()) }
        #expect(await repo.members(of: CircleID()).isEmpty)
    }

    // MARK: Offline copy

    @Test("Offline, lists, details, members, codes and my own membership come from the last answer; writes refuse")
    func offlineCopy() async throws {
        let (repo, server, viewer, _) = make()
        let circle = Circle(name: "Cached", visibility: .public, ownerID: owner)
        viewer.set(owner)
        try await repo.create(circle, ownerID: owner)
        viewer.set(alice)
        try await repo.join(circleID: circle.id, userID: alice)
        viewer.set(owner)
        // Warm every read.
        _ = try await repo.circles(containing: owner)
        _ = try await repo.discoverableCircles()
        _ = try await repo.circle(id: circle.id)
        let members = await repo.members(of: circle.id)
        let code = await repo.inviteCode(for: circle.id, requestedBy: owner)
        #expect(members.count == 2 && code != nil)

        await server.setOffline(true)
        #expect(try await repo.circles(containing: owner).map(\.id) == [circle.id])
        #expect(try await repo.discoverableCircles().map(\.id) == [circle.id])
        #expect(try await repo.circle(id: circle.id).name == "Cached")
        #expect(await repo.members(of: circle.id) == members)
        #expect(await repo.inviteCode(for: circle.id, requestedBy: owner) == code)
        #expect(await repo.membership(of: owner, in: circle.id) == .member(.owner))
        #expect(await repo.membership(of: alice, in: circle.id) == .member(.member))
        await #expect(throws: RepositoryError.self) { try await repo.leave(circleID: circle.id, userID: owner) }
        await #expect(throws: RepositoryError.self) { try await repo.join(circleID: circle.id, userID: owner) }
        await #expect(throws: RepositoryError.self) { _ = try await repo.redeemInvite(code: "AAAAAAAAAA", userID: owner) }

        await server.setOffline(false)
        #expect(try await repo.circle(id: circle.id).memberCount == 2, "online again, the server answers")
    }

    @Test("The offline copy survives a relaunch and is kept per account")
    func offlineCopyPersists() async throws {
        let snapshots = InMemoryCircleSnapshotStore()
        let first = make(snapshots: snapshots)
        let circle = Circle(name: "Kept", visibility: .public, ownerID: owner)
        first.viewer.set(owner)
        try await first.repo.create(circle, ownerID: owner)
        _ = try await first.repo.circles(containing: owner)
        // A new repository over the same store and a server that cannot be reached.
        let offline = SimulatedCircleServer()
        await offline.setOffline(true)
        let relaunched = SupabaseCircleRepository(server: offline, snapshots: snapshots, currentViewer: { owner })
        #expect(try await relaunched.circles(containing: owner).map(\.id) == [circle.id])
        #expect(try await relaunched.circles(containing: alice).isEmpty, "another account sees none of it")
    }

    @Test("After a member is removed, the server's answer replaces the copy")
    func serverWinsOverCopy() async throws {
        let (repo, _, viewer, _) = make()
        let circle = Circle(name: "Fresh", visibility: .public, ownerID: owner)
        viewer.set(owner)
        try await repo.create(circle, ownerID: owner)
        viewer.set(alice)
        try await repo.join(circleID: circle.id, userID: alice)
        #expect(try await repo.circles(containing: alice).count == 1)
        viewer.set(owner)
        try await repo.removeMember(circleID: circle.id, userID: alice, by: owner)
        viewer.set(alice)
        #expect(try await repo.circles(containing: alice).isEmpty)
    }

    // MARK: Device-local circles

    @Test("Circles made on this device are uploaded once under their own ids; others' and already-uploaded ones are not")
    func adoption() async throws {
        let mine = Circle(name: "Made on the phone", visibility: .inviteOnly, ownerID: owner, memberLimit: 4, focusCategories: [.reading])
        let joined = Circle(name: "Someone else's", visibility: .public, ownerID: alice)
        let (repo, server, viewer, snapshots) = make(local: { _ in [mine, joined] })
        viewer.set(owner)
        let listed = try await repo.circles(containing: owner)
        #expect(listed.map(\.id) == [mine.id], "the circle appears on the server list under the same id")
        #expect(listed.first?.memberLimit == 4 && listed.first?.focusCategories == [.reading])
        #expect(await server.adoptedIDs() == [mine.id.rawValue], "only the owned circle is uploaded")
        #expect(await snapshots.load(viewer: owner).adopted == [mine.id.description])
        let code = await repo.inviteCode(for: mine.id, requestedBy: owner)
        #expect(code != nil, "it has a server-issued code")

        // The next launch (same store) does not send it again, and a duplicate would be refused anyway.
        let again = SupabaseCircleRepository(server: server, snapshots: snapshots, currentViewer: { owner }, localCircles: { _ in [mine] })
        _ = try await again.circles(containing: owner)
        #expect(await server.adoptedIDs().count == 1)
        #expect(try await again.circles(containing: owner).count == 1, "no duplicate")
    }

    @Test("An id someone else already owns is not adopted and is not retried; offline defers to the next read")
    func adoptionEdges() async throws {
        let clash = Circle(name: "Clash", visibility: .private, ownerID: owner)
        let (repo, server, viewer, snapshots) = make(local: { _ in [clash] })
        // Alice holds the id first.
        viewer.set(alice)
        try await repo.create(Circle(id: clash.id, name: "Alice's", visibility: .private, ownerID: alice), ownerID: alice)
        viewer.set(owner)
        #expect(try await repo.circles(containing: owner).isEmpty)
        #expect(await snapshots.load(viewer: owner).adopted == [clash.id.description], "refused for good: not tried again")

        let late = Circle(name: "Late", visibility: .private, ownerID: bob)
        let second = make(local: { _ in [late] })
        second.viewer.set(bob)
        await second.server.setOffline(true)
        #expect(try await second.repo.circles(containing: bob).isEmpty)
        #expect(await second.snapshots.load(viewer: bob).adopted.isEmpty)
        await second.server.setOffline(false)
        #expect(try await second.repo.circles(containing: bob).map(\.id) == [late.id], "uploaded when the connection is back")
        _ = server
    }

    // MARK: Observation

    @Test("The membership poll backs off after failures, recovers, reports only changes, and stops with the stream")
    func observationLifecycle() async throws {
        let (repo, server, viewer, _) = make(poll: .milliseconds(5))
        let circle = Circle(name: "Poll", visibility: .public, ownerID: owner)
        viewer.set(owner)
        try await repo.create(circle, ownerID: owner)
        viewer.set(alice)
        await server.setOffline(true)
        var task: Task<[CircleMembershipStatus], Never>?
        do {
            let stream = await repo.membershipChanges(of: alice, in: circle.id)
            task = Task {
                var seen: [CircleMembershipStatus] = []
                for await status in stream {
                    seen.append(status)
                    if seen.count == 2 {
                        break
                    }
                }
                return seen
            }
            try await Task.sleep(for: .milliseconds(60))
            let attemptsWhileOffline = await server.calls.filter { $0 == "detail" }.count
            #expect(
                attemptsWhileOffline >= 1 && attemptsWhileOffline < 12,
                "failures slow the poll down (\(attemptsWhileOffline) tries in 60 ms)"
            )
            await server.setOffline(false)
            try await Task.sleep(for: .milliseconds(150))
            try await repo.join(circleID: circle.id, userID: alice)
        }
        let seen = await task?.value
        #expect(seen == [.notMember, .member(.member)], "one report per change, in order")
        try await Task.sleep(for: .milliseconds(150))
        let afterStop = await server.calls.count
        try await Task.sleep(for: .milliseconds(120))
        #expect(await server.calls.count == afterStop, "no more requests once the stream has ended")
    }
}
