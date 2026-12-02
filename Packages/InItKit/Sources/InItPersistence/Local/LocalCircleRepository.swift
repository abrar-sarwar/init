import Foundation
import InItCore

/// Development circle repository with memberships, requests and invite codes.
public actor LocalCircleRepository: CircleManaging, CircleMembershipObserving {
    struct Membership: Codable, Sendable, Hashable {
        let circleID: CircleID
        let userID: UserID
        var role: CircleMembershipRole
    }

    struct Persisted: Codable, Sendable {
        var circles: [Circle] = []
        var memberships: [Membership] = []
        var requests: [Membership] = []
    }

    private struct MembershipObservation {
        let circleID: CircleID
        let userID: UserID
        let continuation: AsyncStream<CircleMembershipStatus>.Continuation
    }

    private var membershipObservations: [UUID: MembershipObservation] = [:]
    private let store: LocalStore
    private var data: Persisted?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        data = nil
    }

    private let seed: (circles: [Circle], memberships: [(CircleID, UserID, CircleMembershipRole)])?

    /// - Parameter seed: applied once, synchronously with the first load, when the store is empty.
    public init(store: LocalStore, seed: (circles: [Circle], memberships: [(CircleID, UserID, CircleMembershipRole)])? = nil) {
        self.store = store
        self.seed = seed
    }

    private func loaded() async -> Persisted {
        if let data {
            return data
        }
        var value = await store.load(Persisted.self, key: "circles") ?? Persisted()
        if let data {
            return data
        } // another caller finished loading while we awaited
        if value.circles.isEmpty, let seed {
            value.circles = seed.circles
            value.memberships = Self.normalized(seed.memberships, circles: seed.circles)
            await store.save(value, key: "circles")
        }
        data = value
        return value
    }

    /// Every circle gets exactly one owner membership matching `Circle.ownerID`.
    private static func normalized(_ raw: [(CircleID, UserID, CircleMembershipRole)], circles: [Circle]) -> [Membership] {
        var result: [Membership] = []
        for circle in circles {
            result.append(Membership(circleID: circle.id, userID: circle.ownerID, role: .owner))
            for (cid, uid, role) in raw where cid == circle.id && uid != circle.ownerID {
                result.append(Membership(circleID: cid, userID: uid, role: role == .owner ? .admin : role))
            }
        }
        return result
    }

    private static func role(_ value: Persisted, _ userID: UserID, _ circleID: CircleID) -> CircleMembershipRole? {
        value.memberships.first { $0.circleID == circleID && $0.userID == userID }?.role
    }

    private static func isAdmin(_ value: Persisted, _ userID: UserID, _ circleID: CircleID) -> Bool {
        guard let role = role(value, userID, circleID) else { return false }
        return role != .member
    }

    /// Invite codes never leave the repository except through `inviteCode(for:requestedBy:)`.
    private static func redacted(_ circle: Circle) -> Circle {
        var copy = circle
        copy.inviteCode = ""
        return copy
    }

    private func persist(_ value: Persisted) async {
        let previous = data
        data = value
        for observation in membershipObservations.values {
            let before = previous.flatMap { Self.role($0, observation.userID, observation.circleID) }
            let after = Self.role(value, observation.userID, observation.circleID)
            if before != after {
                observation.continuation.yield(after.map { .member($0) } ?? .notMember)
            }
        }
        await store.save(value, key: "circles")
    }

    public func membershipChanges(of userID: UserID, in circleID: CircleID) async -> AsyncStream<CircleMembershipStatus> {
        let value = await loaded()
        let id = UUID()
        let (stream, continuation) = AsyncStream<CircleMembershipStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        membershipObservations[id] = MembershipObservation(circleID: circleID, userID: userID, continuation: continuation)
        continuation.yield(Self.role(value, userID, circleID).map { .member($0) } ?? .notMember)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeMembershipObservation(id) }
        }
        return stream
    }

    private func removeMembershipObservation(_ id: UUID) {
        membershipObservations.removeValue(forKey: id)
    }

    // MARK: CircleRepository

    public func circles(containing userID: UserID) async throws -> [Circle] {
        let value = await loaded()
        let ids = Set(value.memberships.filter { $0.userID == userID }.map(\.circleID))
        return value.circles.filter { ids.contains($0.id) }.sorted { $0.createdAt < $1.createdAt }.map(Self.redacted)
    }

    public func discoverableCircles() async throws -> [Circle] {
        await loaded().circles.filter(\.visibility.isDiscoverable).sorted { $0.memberCount > $1.memberCount }.map(Self.redacted)
    }

    // MARK: CircleManaging

    public func circle(id: CircleID) async throws -> Circle {
        guard let circle = await loaded().circles.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        return Self.redacted(circle)
    }

    public func inviteCode(for circleID: CircleID, requestedBy userID: UserID) async -> String? {
        let value = await loaded()
        guard let circle = value.circles.first(where: { $0.id == circleID }), circle.visibility.acceptsInviteCodes,
              Self.role(value, userID, circleID) != nil else { return nil }
        return circle.inviteCode
    }

    public func create(_ circle: Circle, ownerID: UserID) async throws {
        var value = await loaded()
        guard circle.ownerID == ownerID, !value.circles.contains(where: { $0.id == circle.id }) else { throw CircleError.notAllowed }
        var created = circle
        while created.inviteCode.isEmpty || value.circles.contains(where: { $0.inviteCode == created.inviteCode }) {
            created.inviteCode = Circle.makeInviteCode()
        }
        created.isOfficial = false
        created.memberCount = 1
        value.circles.append(created)
        value.memberships.append(Membership(circleID: circle.id, userID: ownerID, role: .owner))
        await persist(value)
    }

    public func update(_ circle: Circle, by actor: UserID) async throws {
        var value = await loaded()
        guard let index = value.circles.firstIndex(where: { $0.id == circle.id }) else { throw RepositoryError.notFound }
        guard Self.isAdmin(value, actor, circle.id) else { throw CircleError.notAllowed }
        let real = value.memberships.filter { $0.circleID == circle.id }.count
        if let limit = circle.memberLimit, limit < real {
            throw CircleError.limitBelowMembers
        }
        let existing = value.circles[index]
        var updated = circle
        // Fields the editor may not change.
        updated.inviteCode = existing.inviteCode
        updated.isOfficial = existing.isOfficial
        updated.memberCount = existing.memberCount
        value.circles[index] = updated
        Self.recount(&value, circleID: circle.id)
        await persist(value)
    }

    public func membership(of userID: UserID, in circleID: CircleID) async -> CircleMembershipStatus {
        let value = await loaded()
        if let m = value.memberships.first(where: { $0.circleID == circleID && $0.userID == userID }) {
            return .member(m.role)
        }
        if value.requests.contains(where: { $0.circleID == circleID && $0.userID == userID }) {
            return .requested
        }
        return .notMember
    }

    public func members(of circleID: CircleID) async -> [UserID] {
        await loaded().memberships.filter { $0.circleID == circleID }.sorted { $0.role.rawValue < $1.role.rawValue }.map(\.userID)
    }

    public func join(circleID: CircleID, userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.circles.firstIndex(where: { $0.id == circleID }) else { throw RepositoryError.notFound }
        let circle = value.circles[index]
        guard circle.visibility == .public else { throw CircleError.notAllowed }
        try Self.add(&value, circleID: circleID, userID: userID)
        await persist(value)
    }

    public func requestToJoin(circleID: CircleID, userID: UserID) async throws {
        var value = await loaded()
        guard let circle = value.circles.first(where: { $0.id == circleID }) else { throw RepositoryError.notFound }
        guard circle.visibility == .requestOnly else { throw CircleError.notAllowed }
        guard !circle.isFull else { throw CircleError.full }
        if !value.requests.contains(where: { $0.circleID == circleID && $0.userID == userID }) {
            value.requests.append(Membership(circleID: circleID, userID: userID, role: .member))
        }
        await persist(value)
    }

    public func pendingRequests(for circleID: CircleID, requestedBy actor: UserID) async -> [UserID] {
        let value = await loaded()
        guard Self.isAdmin(value, actor, circleID) else { return [] }
        return value.requests.filter { $0.circleID == circleID }.map(\.userID)
    }

    public func resolveRequest(circleID: CircleID, userID: UserID, approve: Bool, by actor: UserID) async throws {
        var value = await loaded()
        guard Self.isAdmin(value, actor, circleID) else { throw CircleError.notAllowed }
        guard value.requests.contains(where: { $0.circleID == circleID && $0.userID == userID }) else { throw CircleError.noSuchRequest }
        value.requests.removeAll { $0.circleID == circleID && $0.userID == userID }
        if approve {
            try Self.add(&value, circleID: circleID, userID: userID)
        }
        await persist(value)
    }

    public func redeemInvite(code: String, userID: UserID) async throws -> Circle {
        var value = await loaded()
        let normalized = code.uppercased().trimmingCharacters(in: .whitespaces)
        // Codes only work for circles that accept them; request-only and private circles answer as if the code were wrong.
        guard !normalized.isEmpty,
              let circle = value.circles.first(where: { $0.inviteCode == normalized && $0.visibility.acceptsInviteCodes })
        else { throw CircleError.invalidCode }
        try Self.add(&value, circleID: circle.id, userID: userID)
        await persist(value)
        return try await self.circle(id: circle.id)
    }

    public func leave(circleID: CircleID, userID: UserID) async throws {
        var value = await loaded()
        if value.memberships.contains(where: { $0.circleID == circleID && $0.userID == userID && $0.role == .owner }) {
            throw CircleError.ownerCannotLeave
        }
        value.memberships.removeAll { $0.circleID == circleID && $0.userID == userID }
        Self.recount(&value, circleID: circleID)
        await persist(value)
    }

    public func removeMember(circleID: CircleID, userID: UserID, by actor: UserID) async throws {
        var value = await loaded()
        guard Self.isAdmin(value, actor, circleID) else { throw CircleError.notAllowed }
        value.memberships.removeAll { $0.circleID == circleID && $0.userID == userID && $0.role != .owner }
        Self.recount(&value, circleID: circleID)
        await persist(value)
    }

    public func transferOwnership(circleID: CircleID, to newOwner: UserID, by actor: UserID) async throws {
        var value = await loaded()
        guard let index = value.circles.firstIndex(where: { $0.id == circleID }) else { throw RepositoryError.notFound }
        guard Self.role(value, actor, circleID) == .owner, newOwner != actor, Self.role(value, newOwner, circleID) != nil else {
            throw CircleError.notAllowed
        }
        value.circles[index].ownerID = newOwner
        for i in value.memberships.indices where value.memberships[i].circleID == circleID {
            if value.memberships[i].userID == newOwner {
                value.memberships[i].role = .owner
            }
            if value.memberships[i].userID == actor {
                value.memberships[i].role = .admin
            }
        }
        await persist(value)
    }

    private static func add(_ value: inout Persisted, circleID: CircleID, userID: UserID) throws {
        guard let index = value.circles.firstIndex(where: { $0.id == circleID }) else { throw RepositoryError.notFound }
        guard !value.memberships.contains(where: { $0.circleID == circleID && $0.userID == userID }) else { return }
        let real = value.memberships.filter { $0.circleID == circleID }.count
        if let limit = value.circles[index].memberLimit, real >= limit {
            throw CircleError.full
        }
        value.memberships.append(Membership(circleID: circleID, userID: userID, role: .member))
        recount(&value, circleID: circleID)
    }

    private static func recount(_ value: inout Persisted, circleID: CircleID) {
        guard let index = value.circles.firstIndex(where: { $0.id == circleID }) else { return }
        let real = value.memberships.filter { $0.circleID == circleID }.count
        // Seeded communities carry a display count larger than their sample membership; never shrink below real members.
        value.circles[index].memberCount = max(real, value.circles[index].isOfficial ? value.circles[index].memberCount : real)
    }
}
