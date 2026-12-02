import Foundation
import InItCore

/// What a store of group commitments holds. Codable so the on-device store can keep it between launches.
public struct GroupCommitmentBook: Codable, Sendable, Hashable {
    public var commitments: [GroupCommitment] = []
    public var participations: [CommitmentParticipation] = []
    /// Keyed by `CommitmentContribution.idempotencyKey`.
    public var contributions: [String: CommitmentContribution] = [:]

    public init(
        commitments: [GroupCommitment] = [],
        participations: [CommitmentParticipation] = [],
        contributions: [String: CommitmentContribution] = [:]
    ) {
        self.commitments = commitments
        self.participations = participations
        self.contributions = contributions
    }
}

/// What the store needs to know about the world around it. With a backend the server answers all of
/// these itself; on a device they come from the circle and block stores.
public struct CommitmentEnvironment: Sendable {
    public var role: @Sendable (UserID, CircleID) async -> CircleMembershipRole?
    public var hidden: @Sendable (UserID) async -> Set<UserID>
    public var name: @Sendable (UserID) async -> String?
    public var areFriends: @Sendable (UserID, UserID) async -> Bool
    public var now: @Sendable () -> Date
    /// Everyone in a circle, so creating a commitment can invite them. The server reads its own table.
    public var circleMembers: @Sendable (CircleID) async -> [UserID]

    public init(
        role: @escaping @Sendable (UserID, CircleID) async -> CircleMembershipRole? = { _, _ in nil },
        hidden: @escaping @Sendable (UserID) async -> Set<UserID> = { _ in [] },
        name: @escaping @Sendable (UserID) async -> String? = { _ in nil },
        areFriends: @escaping @Sendable (UserID, UserID) async -> Bool = { _, _ in false },
        now: @escaping @Sendable () -> Date = { Date() },
        circleMembers: @escaping @Sendable (CircleID) async -> [UserID] = { _ in [] }
    ) {
        self.role = role
        self.hidden = hidden
        self.name = name
        self.areFriends = areFriends
        self.now = now
        self.circleMembers = circleMembers
    }
}

/// On-device group commitments. Obeys `CommitmentPolicy` exactly like the server, and withholds what
/// the server would: other members' amounts when they share done-or-not only, blocked people, deleted
/// accounts. Storage is injected as two closures (memory, JSON file), as `ChallengeLedger` does.
public actor InMemoryGroupCommitmentRepository: GroupCommitmentRepository {
    private var book: GroupCommitmentBook?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = nil
    }

    private let seed: GroupCommitmentBook
    private let environment: CommitmentEnvironment
    private let load: @Sendable () async -> GroupCommitmentBook?
    private let save: @Sendable (GroupCommitmentBook) async -> Void
    private let saves = SerialGate()

    public init(
        seed: GroupCommitmentBook = GroupCommitmentBook(),
        environment: CommitmentEnvironment = CommitmentEnvironment(),
        load: @escaping @Sendable () async -> GroupCommitmentBook? = { nil },
        save: @escaping @Sendable (GroupCommitmentBook) async -> Void = { _ in }
    ) {
        self.seed = seed
        self.environment = environment
        self.load = load
        self.save = save
    }

    private func current() async -> GroupCommitmentBook {
        if let book {
            return book
        }
        let stored = await load()
        if let book {
            return book
        }
        let value = stored ?? seed
        book = value
        return value
    }

    private func commit(_ value: GroupCommitmentBook) async {
        book = value
        let save = save
        await saves.run { await save(value) }
    }

    private func index(_ id: GroupCommitmentID, in book: GroupCommitmentBook) throws -> (commitment: GroupCommitment, at: Int) {
        guard let at = book.commitments.firstIndex(where: { $0.id == id }) else { throw GroupCommitmentError.notFound }
        return (book.commitments[at], at)
    }

    private func participationIndex(_ id: GroupCommitmentID, _ user: UserID, in book: GroupCommitmentBook) -> Int? {
        book.participations.firstIndex { $0.commitmentID == id && $0.userID == user }
    }

    private func role(of user: UserID, in commitment: GroupCommitment) async -> CircleMembershipRole? {
        guard let circleID = commitment.circleID else { return nil }
        return await environment.role(user, circleID)
    }

    private func requireAdmin(_ action: CommitmentAction, commitment: GroupCommitment, viewer: UserID) async throws {
        let role = await role(of: viewer, in: commitment)
        guard CommitmentPolicy.allows(
            action,
            circleRole: role,
            isCreator: commitment.creatorID == viewer,
            circleBound: commitment.circleID != nil
        )
        else { throw GroupCommitmentError.notAllowed }
    }

    // MARK: Reading

    public func commitments(viewer: UserID, circleID: CircleID?) async throws -> [GroupCommitment] {
        let book = await current()
        let hidden = await environment.hidden(viewer)
        var result: [GroupCommitment] = []
        for commitment in book.commitments where circleID == nil || commitment.circleID == circleID {
            guard !hidden.contains(commitment.creatorID) else { continue }
            let mine = participationIndex(commitment.id, viewer, in: book).map { book.participations[$0] }
            let inCircle = await role(of: viewer, in: commitment) != nil
            if let mine, mine.state != .removed, !mine.accountDeleted {
                result.append(commitment)
            } else if mine == nil, inCircle {
                result.append(commitment)
            }
        }
        return result.sorted { ($0.startDay, $0.id.description) > ($1.startDay, $1.id.description) }
    }

    public func participation(in id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentParticipation? {
        let book = await current()
        _ = try index(id, in: book)
        return participationIndex(id, viewer, in: book).map { book.participations[$0] }
    }

    public func snapshot(_ id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentSnapshot {
        let book = await current()
        let (commitment, _) = try index(id, in: book)
        let mine = participationIndex(id, viewer, in: book).map { book.participations[$0] }
        let viewerRole = await role(of: viewer, in: commitment)
        guard (mine != nil && mine?.state != .removed) || viewerRole != nil else { throw GroupCommitmentError.notFound }
        let hidden = await environment.hidden(viewer)
        guard !hidden.contains(commitment.creatorID) else { throw GroupCommitmentError.notFound }
        let participations = book.participations.filter {
            $0.commitmentID == id && !$0.accountDeleted && !hidden.contains($0.userID)
                && ($0.userID == viewer || $0.state != .invited)
        }
        let byUser = Dictionary(participations.map { ($0.userID, $0) }, uniquingKeysWith: { first, _ in first })
        let now = environment.now()
        let visible = book.contributions.values.filter { $0.commitmentID == id && byUser[$0.userID] != nil }
        var names: [UserID: String] = [:]
        for p in participations {
            if let name = await environment.name(p.userID) {
                names[p.userID] = name
            }
        }
        // The total is worked out with everything the viewer is allowed to be counted with.
        let fullTotal = CommitmentEngine.progress(.init(
            commitment: commitment, participations: participations, contributions: Array(visible), viewer: viewer,
            hidden: hidden, names: [:], now: now
        )).total
        // Others who share done-or-not only: their amounts stay on the server; the tick travels.
        let masked = visible.map { c -> CommitmentContribution in
            guard c.userID != viewer, let p = byUser[c.userID], p.settings.sharing == .completionOnly else { return c }
            let kept = CommitmentEngine.isKept(c, participation: p, commitment: commitment)
            return CommitmentContribution(
                commitmentID: c.commitmentID, userID: c.userID, day: c.day, value: 0, completed: kept, recordedAt: c.recordedAt
            )
        }
        return CommitmentSnapshot(
            commitment: commitment, participations: participations, contributions: masked, names: names,
            viewerRole: viewerRole, hidden: hidden, aggregateTotal: commitment.mode == .together ? fullTotal : nil
        )
    }

    // MARK: Changing

    public func create(_ commitment: GroupCommitment, settings: ParticipationSettings, viewer: UserID) async throws {
        guard commitment.creatorID == viewer else { throw GroupCommitmentError.notAllowed }
        var book = await current()
        guard !book.commitments.contains(where: { $0.id == commitment.id }) else { return }
        var invitees: [UserID] = []
        if let circleID = commitment.circleID {
            // Members start together and side by side; a ranking needs an owner or admin.
            let role = await environment.role(viewer, circleID)
            guard CommitmentCreationPolicy.canCreate(commitment.mode, role: role) else { throw GroupCommitmentError.notAllowed }
            let hidden = await environment.hidden(viewer)
            invitees = await environment.circleMembers(circleID).filter { $0 != viewer && !hidden.contains($0) }
        }
        let now = environment.now()
        let starting = ParticipationSettings(
            timeZoneID: settings.timeZoneID, sharing: settings.sharing, competitiveConsent: settings.competitiveConsent,
            individualDailyTarget: settings.individualDailyTarget
        )
        let invited = CommitmentParticipation(
            commitmentID: commitment.id,
            userID: viewer,
            state: .invited,
            settings: starting,
            joinedAt: now
        )
        let joined = try CommitmentPolicy.join(invited, settings: starting, commitment: commitment, now: now)
        book.commitments.append(commitment)
        book.participations.append(joined)
        // Everyone else in the circle who isn't blocked is asked, as the server does.
        for person in Set(invitees) {
            book.participations.append(CommitmentParticipation(
                commitmentID: commitment.id, userID: person, state: .invited,
                settings: ParticipationSettings(timeZoneID: "UTC"), joinedAt: now
            ))
        }
        await commit(book)
    }

    public func decline(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await mutate(id, viewer: viewer) { p, _, now in
            guard p.state == .invited else { throw GroupCommitmentError.invalidTransition }
            return try CommitmentPolicy.leave(p, now: now)
        }
    }

    public func overviews(viewer: UserID, circleID: CircleID?) async throws -> [CommitmentOverview] {
        let book = await current()
        var result: [CommitmentOverview] = []
        for commitment in try await commitments(viewer: viewer, circleID: circleID) {
            let state = participationIndex(commitment.id, viewer, in: book).map { book.participations[$0].state }
            let name = state == .invited ? await environment.name(commitment.creatorID) : nil
            result.append(CommitmentOverview(
                commitment: commitment, viewerState: state,
                invitedBy: state == .invited ? commitment.creatorID : nil, invitedByName: name
            ))
        }
        return result
    }

    public func invite(_ people: [UserID], to id: GroupCommitmentID, viewer: UserID) async throws -> Int {
        var book = await current()
        let (commitment, _) = try index(id, in: book)
        try await requireAdmin(.invite, commitment: commitment, viewer: viewer)
        let now = environment.now()
        guard commitment.isOpen(now: now) else { throw GroupCommitmentError.ended }
        let hidden = await environment.hidden(viewer)
        var added = 0
        for person in Set(people) where person != viewer && !hidden.contains(person) {
            let eligible: Bool = if let circleID = commitment.circleID {
                await environment.role(person, circleID) != nil
            } else {
                await environment.areFriends(viewer, person)
            }
            guard eligible else { continue }
            if let at = participationIndex(id, person, in: book) {
                // Someone who left may be asked back. Anyone else already has a place, or was removed.
                guard book.participations[at].state == .left else { continue }
                book.participations[at].state = .invited
                added += 1
                continue
            }
            let placeholder = ParticipationSettings(timeZoneID: "UTC")
            book.participations.append(CommitmentParticipation(
                commitmentID: id, userID: person, state: .invited, settings: placeholder, joinedAt: now
            ))
            added += 1
        }
        await commit(book)
        return added
    }

    public func join(_ id: GroupCommitmentID, settings: ParticipationSettings, viewer: UserID) async throws {
        var book = await current()
        let (commitment, _) = try index(id, in: book)
        let now = environment.now()
        if let at = participationIndex(id, viewer, in: book) {
            guard book.participations[at].state != .joined else { return }
            book.participations[at] = try CommitmentPolicy.join(
                book.participations[at],
                settings: settings,
                commitment: commitment,
                now: now
            )
        } else {
            // Members of the circle a commitment belongs to may take part without waiting to be asked.
            guard await role(of: viewer, in: commitment) != nil else { throw GroupCommitmentError.notAllowed }
            let hidden = await environment.hidden(viewer)
            guard !hidden.contains(commitment.creatorID) else { throw GroupCommitmentError.notFound }
            let invited = CommitmentParticipation(commitmentID: id, userID: viewer, state: .invited, settings: settings, joinedAt: now)
            try book.participations.append(CommitmentPolicy.join(invited, settings: settings, commitment: commitment, now: now))
        }
        await commit(book)
    }

    private func mutate(
        _ id: GroupCommitmentID,
        viewer: UserID,
        _ change: (CommitmentParticipation, GroupCommitment, Date) throws -> CommitmentParticipation
    ) async throws {
        var book = await current()
        let (commitment, _) = try index(id, in: book)
        guard let at = participationIndex(id, viewer, in: book) else { throw GroupCommitmentError.notParticipant }
        book.participations[at] = try change(book.participations[at], commitment, environment.now())
        await commit(book)
    }

    public func updateSettings(_ settings: ParticipationSettings, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await mutate(id, viewer: viewer) { p, c, _ in try CommitmentPolicy.updateSettings(p, to: settings, commitment: c) }
    }

    public func setPaused(_ paused: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await mutate(id, viewer: viewer) { p, _, now in try CommitmentPolicy.setPaused(paused, p, now: now) }
    }

    public func leave(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await mutate(id, viewer: viewer) { p, _, now in try CommitmentPolicy.leave(p, now: now) }
    }

    public func setHidesName(_ hides: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await mutate(id, viewer: viewer) { p, _, _ in
            var result = p
            result.hidesName = hides
            return result
        }
    }

    public func setRestDay(_ day: LocalDay, isRest: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await mutate(id, viewer: viewer) { p, c, now in
            try CommitmentPolicy.setRestDay(day, isRest: isRest, p, commitment: c, now: now)
        }
    }

    public func remove(_ member: UserID, from id: GroupCommitmentID, viewer: UserID) async throws {
        var book = await current()
        let (commitment, _) = try index(id, in: book)
        try await requireAdmin(.remove, commitment: commitment, viewer: viewer)
        guard member != commitment.creatorID || member == viewer else { throw GroupCommitmentError.notAllowed }
        guard let at = participationIndex(id, member, in: book) else { throw GroupCommitmentError.notParticipant }
        book.participations[at] = try CommitmentPolicy.remove(book.participations[at], now: environment.now())
        await commit(book)
    }

    public func end(_ id: GroupCommitmentID, viewer: UserID) async throws {
        var book = await current()
        let (commitment, at) = try index(id, in: book)
        try await requireAdmin(.end, commitment: commitment, viewer: viewer)
        guard commitment.endedAt == nil else { return }
        book.commitments[at].endedAt = environment.now()
        await commit(book)
    }

    public func contribute(_ contribution: CommitmentContribution, viewer: UserID) async throws {
        guard contribution.userID == viewer else { throw GroupCommitmentError.notAllowed }
        var book = await current()
        let (commitment, at) = try index(contribution.commitmentID, in: book)
        let now = environment.now()
        let mine = participationIndex(commitment.id, viewer, in: book).map { book.participations[$0] }
        let accepted = try CommitmentPolicy.accepted(contribution, from: mine, commitment: commitment, now: now)
        if let existing = book.contributions[accepted.idempotencyKey], existing.recordedAt > accepted.recordedAt {
            return
        }
        book.contributions[accepted.idempotencyKey] = accepted
        // The moment the shared target is first met is written once and never taken back.
        if commitment.mode == .together, commitment.targetPeriod == .overall, commitment.completedAt == nil {
            let hidden: Set<UserID> = []
            let progress = CommitmentEngine.progress(.init(
                commitment: commitment,
                participations: book.participations.filter { $0.commitmentID == commitment.id },
                contributions: book.contributions.values.filter { $0.commitmentID == commitment.id },
                viewer: viewer, hidden: hidden, now: now
            ))
            if progress.isComplete {
                book.commitments[at].completedAt = accepted.recordedAt
            }
        }
        await commit(book)
    }

    // MARK: Account deletion

    /// What deleting an account does here: the person disappears from every commitment, and what they
    /// contributed goes with them. (The server cascades on `profiles`.)
    public func accountDeleted(_ user: UserID) async {
        var book = await current()
        for index in book.participations.indices where book.participations[index].userID == user {
            book.participations[index].accountDeleted = true
        }
        book.contributions = book.contributions.filter { $0.value.userID != user }
        await commit(book)
    }
}
