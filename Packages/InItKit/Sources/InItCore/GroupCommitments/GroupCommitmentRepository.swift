import Foundation

/// Everything one commitment screen needs, already filtered for the viewer by whoever served it
/// (the server through row-level security, or the on-device store). The engine filters again, so a
/// careless store can't leak a blocked person into a total.
public struct CommitmentSnapshot: Sendable, Hashable {
    public let commitment: GroupCommitment
    public let participations: [CommitmentParticipation]
    public let contributions: [CommitmentContribution]
    public let names: [UserID: String]
    /// The viewer's role in the commitment's circle, when it has one.
    public let viewerRole: CircleMembershipRole?
    public let hidden: Set<UserID>
    /// The group's total for the current period, worked out by whoever served this (see `CommitmentEngine.Input`).
    public let aggregateTotal: Double?

    public init(
        commitment: GroupCommitment,
        participations: [CommitmentParticipation],
        contributions: [CommitmentContribution],
        names: [UserID: String],
        viewerRole: CircleMembershipRole?,
        hidden: Set<UserID> = [],
        aggregateTotal: Double? = nil
    ) {
        self.commitment = commitment
        self.participations = participations
        self.contributions = contributions
        self.names = names
        self.viewerRole = viewerRole
        self.hidden = hidden
        self.aggregateTotal = aggregateTotal
    }

    public func viewerParticipation(_ viewer: UserID) -> CommitmentParticipation? {
        participations.first { $0.userID == viewer }
    }

    public func progress(viewer: UserID, now: Date) -> CommitmentProgress {
        CommitmentEngine.progress(.init(
            commitment: commitment,
            participations: participations,
            contributions: contributions,
            viewer: viewer,
            hidden: hidden,
            names: names,
            now: now,
            aggregateTotal: aggregateTotal
        ))
    }

    public func canPerform(_ action: CommitmentAction, viewer: UserID) -> Bool {
        CommitmentPolicy.allows(
            action,
            circleRole: viewerRole,
            isCreator: commitment.creatorID == viewer,
            circleBound: commitment.circleID != nil
        )
    }
}

/// Group commitments. The on-device store and the Supabase one obey the same rules (`CommitmentPolicy`);
/// the server also checks membership itself and never trusts what the app claims.
public protocol GroupCommitmentRepository: Sendable {
    /// Commitments the viewer is in or invited to, optionally those of one circle.
    func commitments(viewer: UserID, circleID: CircleID?) async throws -> [GroupCommitment]
    /// The same commitments, each with where the viewer stands in it (invited, in, left) and who asked.
    func overviews(viewer: UserID, circleID: CircleID?) async throws -> [CommitmentOverview]
    func snapshot(_ id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentSnapshot
    /// Only where the viewer stands in one commitment (the automatic feed needs nothing else). Cheaper than a
    /// snapshot, which also reads everyone's days and the total. `nil`: the viewer is not a participant.
    func participation(in id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentParticipation?
    /// Creates it with the viewer as its first member and asks the rest of the circle. Circle members start together and
    /// side by side; a friendly competition needs an owner or admin.
    func create(_ commitment: GroupCommitment, settings: ParticipationSettings, viewer: UserID) async throws
    /// Owner/admin only. Returns how many were invited (people who can't be are skipped).
    func invite(_ people: [UserID], to id: GroupCommitmentID, viewer: UserID) async throws -> Int
    /// Accept an invitation, or come back after leaving.
    func join(_ id: GroupCommitmentID, settings: ParticipationSettings, viewer: UserID) async throws
    /// Say no to an invitation. An admin can ask again later.
    func decline(_ id: GroupCommitmentID, viewer: UserID) async throws
    func updateSettings(_ settings: ParticipationSettings, in id: GroupCommitmentID, viewer: UserID) async throws
    func setPaused(_ paused: Bool, in id: GroupCommitmentID, viewer: UserID) async throws
    func leave(_ id: GroupCommitmentID, viewer: UserID) async throws
    /// Owner/admin only.
    func remove(_ member: UserID, from id: GroupCommitmentID, viewer: UserID) async throws
    /// Owner/admin only.
    func end(_ id: GroupCommitmentID, viewer: UserID) async throws
    func setRestDay(_ day: LocalDay, isRest: Bool, in id: GroupCommitmentID, viewer: UserID) async throws
    /// Idempotent per member, commitment and day.
    func contribute(_ contribution: CommitmentContribution, viewer: UserID) async throws
    /// Ask to be shown without a name from now on.
    func setHidesName(_ hides: Bool, in id: GroupCommitmentID, viewer: UserID) async throws
}

public extension GroupCommitmentRepository {
    /// Correct for any store; the stores that can answer more cheaply override it.
    func participation(in id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentParticipation? {
        try await snapshot(id, viewer: viewer).viewerParticipation(viewer)
    }
}
