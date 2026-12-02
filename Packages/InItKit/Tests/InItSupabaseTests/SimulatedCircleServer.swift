import Foundation
import InItCore
@testable import InItSupabase

/// A SIMULATION of the circle rules in `supabase/migrations/0029_shared_circles.sql`, for testing the repository's request
/// and response mapping without a network. It is not the server: the real rules are proven by `supabase/tests/shared_circles.sql`
/// and `scripts/circles-api-check.py` on a real stack. The simulation mirrors them closely enough that the same behaviour
/// suite can run against it and against `LocalCircleRepository`.
actor SimulatedCircleServer: CircleServing {
    struct Stored {
        var write: CircleWrite
        var code: String
        var createdAt: Date
        var official = false
    }

    struct Seat: Equatable {
        let circle: UUID
        let user: UUID
        var role: String
        let joinedAt: Date
    }

    private(set) var circles: [UUID: Stored] = [:]
    private(set) var seats: [Seat] = []
    private var requests: [(circle: UUID, user: UUID, at: Date)] = []
    private var blocks: Set<[UUID]> = []
    private var failures: [UUID: Int] = [:]
    /// Set to simulate no connection.
    private(set) var offline = false
    private(set) var calls: [String] = []
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    func setOffline(_ value: Bool) {
        offline = value
    }

    func block(_ a: UUID, _ b: UUID) {
        blocks.insert([a, b])
        blocks.insert([b, a])
    }

    func code(of circle: UUID) -> String? {
        circles[circle]?.code
    }

    func adoptedIDs() -> [UUID] {
        calls.compactMap { $0.hasPrefix("adopt:") ? UUID(uuidString: String($0.dropFirst(6))) : nil }
    }

    private func now() -> Date {
        clock = clock.addingTimeInterval(1)
        return clock
    }

    private func enter(_ name: String) throws {
        calls.append(name)
        if offline {
            throw URLError(.notConnectedToInternet)
        }
    }

    private func fail(_ message: String, _ code: String = "P0001") -> CircleServerError {
        CircleServerError(message: message, code: code)
    }

    private func role(_ user: UUID, _ circle: UUID) -> String? {
        seats.first { $0.circle == circle && $0.user == user }?.role
    }

    private func count(_ circle: UUID) -> Int {
        seats.filter { $0.circle == circle }.count
    }

    private func owner(_ circle: UUID) -> UUID? {
        seats.first { $0.circle == circle && $0.role == "owner" }?.user
    }

    private func blockedWithStaff(_ circle: UUID, _ who: UUID) -> Bool {
        seats.contains { $0.circle == circle && ["owner", "admin"].contains($0.role) && $0.user != who && blocks.contains([$0.user, who]) }
    }

    private func newCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0 ..< 10).map { _ in alphabet.randomElement()! })
    }

    private func card(_ id: UUID, viewer: UserID) -> CircleCardRow {
        let s = circles[id]!
        let w = s.write
        return CircleCardRow(
            id: id, ownerId: owner(id) ?? w.ownerId!, name: w.name, tagline: w.tagline, about: w.about, rules: w.rules,
            visibility: w.visibility ?? "private", memberCount: count(id), memberLimit: w.memberLimit,
            focusCategories: w.focusCategories ?? [], messageOfTheDay: w.messageOfTheDay, themeId: w.themeId, podStyleId: w.podStyleId,
            podDecorationId: nil, identityKind: w.identityKind, avatarPath: w.avatarPath, emblemId: w.emblemId,
            backgroundColorId: w.backgroundColorId, foregroundColorId: w.foregroundColorId, patternId: w.patternId, initials: w.initials,
            isOfficial: s.official, leaderboardEnabled: w.leaderboardEnabled, createdAt: s.createdAt,
            myRole: role(viewer.rawValue, id),
            myRequestPending: requests.contains { $0.circle == id && $0.user == viewer.rawValue }
        )
    }

    private func discoverableTo(_ id: UUID, _ viewer: UUID) -> Bool {
        guard let c = circles[id], ["public", "request_only"].contains(c.write.visibility ?? "private") else { return false }
        return !blocks.contains([viewer, owner(id) ?? viewer])
    }

    // MARK: CircleServing

    func myCircles(viewer: UserID) async throws -> [CircleCardRow] {
        try enter("my")
        return circles.keys.filter { role(viewer.rawValue, $0) != nil }.map { card($0, viewer: viewer) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    func discoverable(viewer: UserID) async throws -> [CircleCardRow] {
        try enter("discover")
        return circles.keys.filter { discoverableTo($0, viewer.rawValue) }.map { card($0, viewer: viewer) }
            .sorted { $0.memberCount > $1.memberCount }
    }

    func detail(_ id: UUID, viewer: UserID) async throws -> CircleCardRow? {
        try enter("detail")
        guard circles[id] != nil, role(viewer.rawValue, id) != nil || discoverableTo(id, viewer.rawValue) else { return nil }
        return card(id, viewer: viewer)
    }

    func inviteCode(_ id: UUID, viewer: UserID) async throws -> String? {
        try enter("code")
        guard let c = circles[id], role(viewer.rawValue, id) != nil,
              ["public", "invite_only"].contains(c.write.visibility ?? "private") else { return nil }
        return c.code
    }

    func create(_ circle: CircleWrite, viewer: UserID) async throws {
        try enter("create")
        guard let id = circle.id,
              circle.ownerId == viewer.rawValue else { throw fail("new row violates row-level security policy", "42501") }
        guard circles[id] == nil else { throw fail("duplicate key value", "23505") }
        guard circles.values.filter({ $0.write.ownerId == viewer.rawValue }).count < 50 else { throw fail("too_many_circles") }
        circles[id] = Stored(write: circle, code: newCode(), createdAt: now())
        seats.append(Seat(circle: id, user: viewer.rawValue, role: "owner", joinedAt: now()))
    }

    func update(_ id: UUID, _ circle: CircleWrite, viewer: UserID) async throws -> Bool {
        try enter("update")
        guard var stored = circles[id], let mine = role(viewer.rawValue, id), mine != "member" else { return false }
        if mine == "owner" {
            if let limit = circle.memberLimit, limit < count(id) {
                throw fail("limit_below_members")
            }
            var next = circle
            next.id = stored.write.id
            next.ownerId = stored.write.ownerId
            stored.write = next
        } else {
            stored.write.name = circle.name
            stored.write.tagline = circle.tagline
            stored.write.identityKind = circle.identityKind
            stored.write.emblemId = circle.emblemId
        }
        circles[id] = stored
        return true
    }

    func members(_ id: UUID, viewer: UserID) async throws -> [CircleMemberRow] {
        try enter("members")
        guard role(viewer.rawValue, id) != nil else { return [] }
        let order = ["owner": 0, "admin": 1, "member": 2]
        return seats.filter { $0.circle == id && ($0.user == viewer.rawValue || !blocks.contains([viewer.rawValue, $0.user])) }
            .sorted { (order[$0.role] ?? 3, $0.joinedAt) < (order[$1.role] ?? 3, $1.joinedAt) }
            .map { CircleMemberRow(
                userId: $0.user,
                memberRole: $0.role,
                joinedAt: $0.joinedAt,
                handle: "h",
                displayName: "n",
                avatarUrl: nil
            ) }
    }

    func redeem(code: String, viewer: UserID) async throws -> UUID? {
        try enter("redeem")
        if failures[viewer.rawValue, default: 0] >= 8 {
            throw fail("rate_limited")
        }
        let normalized = code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let match = circles
            .first { $0.value.code == normalized && ["public", "invite_only"].contains($0.value.write.visibility ?? "private") }?.key
        if let match, role(viewer.rawValue, match) != nil {
            return match
        }
        if let match, !blockedWithStaff(match, viewer.rawValue),
           circles[match]!.write.memberLimit.map({ count(match) < $0 }) ?? true {
            seats.append(Seat(circle: match, user: viewer.rawValue, role: "member", joinedAt: now()))
            return match
        }
        failures[viewer.rawValue, default: 0] += 1
        return nil
    }

    func join(_ id: UUID, viewer: UserID) async throws {
        try enter("join")
        guard let c = circles[id] else { throw fail("no_such_circle", "P0002") }
        if role(viewer.rawValue, id) != nil {
            return
        }
        guard c.write.visibility == "public", !blockedWithStaff(id, viewer.rawValue) else { throw fail("not_allowed", "42501") }
        if let limit = c.write.memberLimit, count(id) >= limit {
            throw fail("circle_full")
        }
        seats.append(Seat(circle: id, user: viewer.rawValue, role: "member", joinedAt: now()))
    }

    func requestToJoin(_ id: UUID, viewer: UserID) async throws {
        try enter("request")
        guard let c = circles[id] else { throw fail("no_such_circle", "P0002") }
        if role(viewer.rawValue, id) != nil {
            return
        }
        guard c.write.visibility == "request_only", !blockedWithStaff(id, viewer.rawValue) else { throw fail("not_allowed", "42501") }
        if let limit = c.write.memberLimit, count(id) >= limit {
            throw fail("circle_full")
        }
        if !requests.contains(where: { $0.circle == id && $0.user == viewer.rawValue }) {
            requests.append((id, viewer.rawValue, now()))
        }
    }

    func pendingRequests(_ id: UUID, viewer: UserID) async throws -> [CircleRequestRow] {
        try enter("pending")
        guard let mine = role(viewer.rawValue, id), mine != "member" else { return [] }
        return requests.filter { $0.circle == id }
            .map { CircleRequestRow(userId: $0.user, handle: "h", displayName: "n", requestedAt: $0.at) }
    }

    func resolve(_ id: UUID, applicant: UUID, approve: Bool, viewer: UserID) async throws {
        try enter("resolve")
        guard let mine = role(viewer.rawValue, id), mine != "member" else { throw fail("not_allowed", "42501") }
        guard requests.contains(where: { $0.circle == id && $0.user == applicant }) else { throw fail("no_such_request") }
        if approve {
            if let limit = circles[id]?.write.memberLimit, count(id) >= limit {
                throw fail("circle_full")
            }
            if blockedWithStaff(id, applicant) {
                throw fail("not_allowed", "42501")
            }
            seats.append(Seat(circle: id, user: applicant, role: "member", joinedAt: now()))
        }
        requests.removeAll { $0.circle == id && $0.user == applicant }
    }

    func leave(_ id: UUID, viewer: UserID) async throws {
        try enter("leave")
        if role(viewer.rawValue, id) == "owner" {
            throw fail("owner_cannot_leave")
        }
        seats.removeAll { $0.circle == id && $0.user == viewer.rawValue }
    }

    func remove(_ id: UUID, member: UUID, viewer: UserID) async throws {
        try enter("remove")
        guard let mine = role(viewer.rawValue, id), mine != "member", member != viewer.rawValue else { throw fail("not_allowed", "42501") }
        guard let theirs = role(member, id) else { return }
        if theirs == "owner" || (mine == "admin" && theirs != "member") {
            throw fail("not_allowed", "42501")
        }
        seats.removeAll { $0.circle == id && $0.user == member }
    }

    func transfer(_ id: UUID, to newOwner: UUID, viewer: UserID) async throws {
        try enter("transfer")
        guard role(viewer.rawValue, id) == "owner", newOwner != viewer.rawValue, role(newOwner, id) != nil else { throw fail(
            "not_allowed",
            "42501"
        ) }
        for index in seats.indices where seats[index].circle == id {
            if seats[index].user == newOwner {
                seats[index].role = "owner"
            }
            if seats[index].user == viewer.rawValue {
                seats[index].role = "admin"
            }
        }
        circles[id]?.write.ownerId = newOwner
    }

    func regenerateInvite(_ id: UUID, viewer: UserID) async throws -> String {
        try enter("regenerate")
        guard let mine = role(viewer.rawValue, id), mine != "member" else { throw fail("not_allowed", "42501") }
        let fresh = newCode()
        circles[id]?.code = fresh
        return fresh
    }

    func adopt(_ circle: CircleWrite, createdAt: Date, viewer: UserID) async throws -> String {
        try enter("adopt:\(circle.id?.uuidString ?? "")")
        guard let id = circle.id else { throw fail("not_allowed", "42501") }
        if let existing = circles[id] {
            if existing.write.ownerId == viewer.rawValue {
                return "exists"
            }
            throw fail("not_allowed", "42501")
        }
        var write = circle
        write.ownerId = viewer.rawValue
        circles[id] = Stored(write: write, code: newCode(), createdAt: min(createdAt, now()))
        seats.append(Seat(circle: id, user: viewer.rawValue, role: "owner", joinedAt: now()))
        return "created"
    }
}
