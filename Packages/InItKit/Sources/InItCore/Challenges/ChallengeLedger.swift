import Foundation

/// The one implementation of `ChallengeRepository` for on-device stores. Storage is injected as two
/// closures (memory, JSON file), and every change goes through `ChallengeBook`, so permissions and
/// validation are identical wherever the data lives.
public actor ChallengeLedger: ChallengeRepository {
    /// What the ledger needs to know about a circle to authorise an action.
    public struct CircleAccess: Sendable {
        public let circle: Circle?
        public let role: CircleMembershipRole?
        public init(circle: Circle?, role: CircleMembershipRole?) {
            self.circle = circle
            self.role = role
        }
    }

    public typealias AccessProvider = @Sendable (UserID, CircleID) async -> CircleAccess

    private var book: ChallengeBook?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = nil
    }

    private let seed: ChallengeBook
    private let load: @Sendable () async -> ChallengeBook?
    private let save: @Sendable (ChallengeBook) async -> Void
    /// Saves go to storage one at a time and in order, so an older state can never land last.
    private let saves = SerialGate()
    private let access: AccessProvider

    public init(
        seed: ChallengeBook = ChallengeBook(),
        access: @escaping AccessProvider,
        load: @escaping @Sendable () async -> ChallengeBook? = { nil },
        save: @escaping @Sendable (ChallengeBook) async -> Void = { _ in }
    ) {
        self.seed = seed
        self.access = access
        self.load = load
        self.save = save
    }

    /// Access rules backed by the circle store: the role comes from real membership.
    public static func access(from circles: any CircleManaging) -> AccessProvider {
        { userID, circleID in
            let circle = try? await circles.circle(id: circleID)
            if case let .member(role) = await circles.membership(of: userID, in: circleID) {
                return CircleAccess(circle: circle, role: role)
            }
            return CircleAccess(circle: circle, role: nil)
        }
    }

    private func current() async -> ChallengeBook {
        if let book {
            return book
        }
        let stored = await load()
        if let book {
            return book
        }
        let value = stored ?? seed
        book = value
        if stored == nil, !seed.challenges.isEmpty {
            let save = save
            await saves.run { await save(value) }
        }
        return value
    }

    private func commit(_ value: ChallengeBook) async {
        book = value
        let save = save
        await saves.run { await save(value) }
    }

    private func access(_ userID: UserID, _ circleID: CircleID?) async -> CircleAccess {
        guard let circleID else { return CircleAccess(circle: nil, role: nil) }
        return await access(userID, circleID)
    }

    public func challenges(in circleID: CircleID) async -> [Challenge] {
        await current().challenges.filter { $0.circleID == circleID }.sorted { $0.startDate > $1.startDate }
    }

    public func discoverableChallenges() async -> [Challenge] {
        await current().challenges.filter { $0.circleID == nil || $0.visibility == .public }.sorted { $0.startDate > $1.startDate }
    }

    public func challenges(joinedBy userID: UserID) async -> [Challenge] {
        let value = await current()
        let ids = Set(value.participants.filter { $0.userID == userID && $0.isActive }.map(\.challengeID))
        return value.challenges.filter { ids.contains($0.id) }.sorted { $0.endDate < $1.endDate }
    }

    public func challenge(id: ChallengeID) async throws -> Challenge {
        guard let challenge = await current().challenges.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        return challenge
    }

    public func create(_ challenge: Challenge, by actor: UserID) async throws {
        let access = await access(actor, challenge.circleID)
        var value = await current()
        try value.create(challenge, actor: actor, role: access.role, circle: access.circle)
        await commit(value)
    }

    public func update(_ challenge: Challenge, by actor: UserID, now: Date) async throws {
        let access = await access(actor, challenge.circleID)
        var value = await current()
        try value.update(challenge, actor: actor, role: access.role, circle: access.circle, now: now)
        await commit(value)
    }

    public func delete(_ id: ChallengeID, by actor: UserID) async throws {
        let existing = try await challenge(id: id)
        let access = await access(actor, existing.circleID)
        var value = await current()
        try value.delete(id, actor: actor, role: access.role)
        await commit(value)
    }

    public func participants(of id: ChallengeID) async -> [ChallengeParticipant] {
        await current().participants(of: id)
    }

    public func join(_ id: ChallengeID, userID: UserID, commitments: [ChallengeCommitment], now: Date) async throws {
        let existing = try await challenge(id: id)
        let access = await access(userID, existing.circleID)
        var value = await current()
        let before = value
        try value.join(id, userID: userID, commitments: commitments, isCircleMember: access.role != nil, now: now)
        if value != before {
            await commit(value)
        }
    }

    public func leave(_ id: ChallengeID, userID: UserID, now: Date) async {
        var value = await current()
        let before = value
        value.leave(id, userID: userID, now: now)
        if value != before {
            await commit(value)
        }
    }

    public func snapshots(for scope: LeaderboardScope) async -> [LeaderboardSnapshot] {
        await current().snapshots(for: scope)
    }

    public func save(_ snapshot: LeaderboardSnapshot) async {
        var value = await current()
        let before = value
        value.save(snapshot)
        if value != before {
            await commit(value)
        }
    }
}
