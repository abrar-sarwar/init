import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Group commitments on Supabase (migration 0016). Every write goes through a server function that acts as
/// the signed-in person and checks circle membership and roles itself; the app never says who is an admin.
/// What it reads is already filtered for the viewer: blocked people left out, amounts withheld, names removed.
public struct SupabaseGroupCommitmentRepository: GroupCommitmentRepository {
    struct CommitmentRow: Decodable {
        let id: UUID
        let creatorID: UUID
        let circleID: UUID?
        let title: String
        let mode: String
        let metricSource: String?
        let sensitiveTags: [String]
        let categories: [String]
        let sharedTarget: Double
        let targetPeriod: String
        let dailyTarget: Double
        let restDaysPerWeek: Int
        let startDay: LocalDay
        let endDay: LocalDay
        let completedAt: Date?
        let endedAt: Date?
        let createdAt: Date
        let myState: String?
    }

    struct ParticipantRow: Decodable {
        let userID: UUID
        let displayName: String?
        let state: String
        let timeZone: String
        let sharing: String
        let competitiveConsent: Bool
        let individualTarget: Double?
        let joinedAt: Date
        let restDays: [LocalDay]
        let pauses: [DaySpan]
        let exitDay: LocalDay?
        let hidesName: Bool
    }

    struct ContributionRow: Decodable {
        let userID: UUID
        let day: LocalDay
        let value: Double
        let completed: Bool
        let recordedAt: Date
    }

    struct InvitationRow: Decodable {
        let id: UUID
        let invitedByID: UUID?
        let invitedByName: String?
    }

    private struct RoleRow: Decodable {
        let role: String
    }

    private let rpc: SupabaseRPC

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        rpc = SupabaseRPC(client: client, configuration: configuration)
    }

    // MARK: Mapping (internal so the encoding and decoding are testable without a network)

    static func sharingName(_ sharing: SharingDetail) -> String {
        sharing == .amount ? "amount" : "completion_only"
    }

    static func sharing(_ name: String) -> SharingDetail {
        name == "amount" ? .amount : .completionOnly
    }

    static func commitment(from row: CommitmentRow) -> GroupCommitment? {
        guard let mode = CommitmentMode(rawValue: row.mode), let period = TargetPeriod(rawValue: row.targetPeriod) else { return nil }
        let category = row.categories.compactMap(SupabaseGroupChallengeRepository.category).first ?? .other
        let tags = Set(row.sensitiveTags.compactMap { SensitiveMetricTag(rawValue: SupabaseRPC.camel($0)) })
        let metric = CommitmentMetric(source: row.metricSource.map { TrackingSourceID($0) }, category: category, tags: tags)
        // Decoding re-runs every rule, so a row the server should never have stored is dropped here too.
        return try? GroupCommitment(
            id: GroupCommitmentID(row.id), circleID: row.circleID.map(CircleID.init), creatorID: UserID(row.creatorID), title: row.title,
            mode: mode, metric: metric, sharedTarget: row.sharedTarget, targetPeriod: period, dailyTarget: row.dailyTarget,
            restDaysPerWeek: row.restDaysPerWeek, startDay: row.startDay, endDay: row.endDay, completedAt: row.completedAt,
            endedAt: row.endedAt, createdAt: row.createdAt
        )
    }

    static func participation(from row: ParticipantRow, commitmentID: GroupCommitmentID) -> CommitmentParticipation? {
        guard let state = ParticipationState(rawValue: row.state) else { return nil }
        return CommitmentParticipation(
            commitmentID: commitmentID, userID: UserID(row.userID), state: state,
            settings: ParticipationSettings(
                timeZoneID: row.timeZone, sharing: sharing(row.sharing), competitiveConsent: row.competitiveConsent,
                individualDailyTarget: row.individualTarget
            ),
            joinedAt: row.joinedAt, restDays: Set(row.restDays), pauses: row.pauses, exitDay: row.exitDay, hidesName: row.hidesName
        )
    }

    static func createParameters(_ commitment: GroupCommitment, settings: ParticipationSettings) -> [String: RPCValue] {
        [
            "commitment_id": .string(commitment.id.rawValue.uuidString),
            "commitment_title": .string(commitment.title),
            "commitment_detail": .string(""),
            "commitment_mode": .string(commitment.mode.rawValue),
            "metric_source": .text(commitment.metric.source?.rawValue),
            "metric_tags": .strings(commitment.metric.tags.map { SupabaseRPC.snake($0.rawValue) }.sorted()),
            "metric_categories": .strings([SupabaseGroupChallengeRepository.sqlName(commitment.metric.category)]),
            "commitment_circle": .uuid(commitment.circleID?.rawValue),
            "shared_target": .number(commitment.sharedTarget),
            "period": .string(commitment.targetPeriod.rawValue),
            "daily": .number(commitment.dailyTarget),
            "rest_days": .integer(commitment.restDaysPerWeek),
            "first_day": .day(commitment.startDay),
            "last_day": .day(commitment.endDay),
            "member_zone": .string(settings.timeZoneID),
            "member_sharing": .string(sharingName(settings.sharing)),
            "member_consent": .bool(settings.competitiveConsent),
            "member_target": .number(settings.individualDailyTarget),
        ]
    }

    static func settingsParameters(_ id: GroupCommitmentID, _ settings: ParticipationSettings, hideName: Bool?) -> [String: RPCValue] {
        [
            "challenge_ref": .string(id.rawValue.uuidString),
            "member_zone": .string(settings.timeZoneID),
            "member_sharing": .string(sharingName(settings.sharing)),
            "member_consent": .bool(settings.competitiveConsent),
            "member_target": .number(settings.individualDailyTarget),
            "hide_name": hideName.map(RPCValue.bool) ?? .null,
        ]
    }

    // MARK: Reading

    public func commitments(viewer: UserID, circleID: CircleID?) async throws -> [GroupCommitment] {
        let rows: [CommitmentRow] = try await rpc.rows(
            "list_group_commitments", ["for_circle": .uuid(circleID?.rawValue)], viewer: viewer
        )
        return rows.compactMap(Self.commitment(from:))
    }

    public func overviews(viewer: UserID, circleID: CircleID?) async throws -> [CommitmentOverview] {
        let rows: [CommitmentRow] = try await rpc.rows(
            "list_group_commitments", ["for_circle": .uuid(circleID?.rawValue)], viewer: viewer
        )
        // Who asked comes from a second read; without it the card still shows, just without a name.
        let invitations: [InvitationRow] = await (try? rpc.rows("list_my_commitment_invitations", [:], viewer: viewer)) ?? []
        let askers = Dictionary(invitations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.compactMap { row in
            guard let commitment = Self.commitment(from: row) else { return nil }
            let state = row.myState.flatMap(ParticipationState.init(rawValue:))
            let asker = askers[row.id]
            return CommitmentOverview(
                commitment: commitment, viewerState: state,
                invitedBy: asker?.invitedByID.map(UserID.init), invitedByName: asker?.invitedByName
            )
        }
    }

    public func decline(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await require(rpc.flag("respond_to_challenge", [
            "challenge_ref": .string(id.rawValue.uuidString), "accept": .bool(false),
        ], viewer: viewer), .invalidTransition)
    }

    public func snapshot(_ id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentSnapshot {
        let all: [CommitmentRow] = try await rpc.rows("list_group_commitments", ["for_circle": .null], viewer: viewer)
        guard let row = all.first(where: { $0.id == id.rawValue }), let commitment = Self.commitment(from: row) else {
            throw GroupCommitmentError.notFound
        }
        let ref: [String: RPCValue] = ["challenge_ref": .string(id.rawValue.uuidString)]
        let participants: [ParticipantRow] = try await rpc.rows("list_commitment_participants", ref, viewer: viewer)
        let days: [ContributionRow] = try await rpc.rows("list_commitment_contributions", ref, viewer: viewer)
        var total: Double?
        if commitment.mode == .together {
            let api = try await rpc.database(viewer)
            let value: Double? = try await api.rpc("commitment_total", params: ["challenge_ref": id.rawValue]).execute().value
            total = value
        }
        var role: CircleMembershipRole?
        if let circleID = commitment.circleID {
            let api = try await rpc.database(viewer)
            let roles: [RoleRow] = try await api.from("circle_members").select("role")
                .eq("circle_id", value: circleID.rawValue.uuidString).eq("user_id", value: viewer.rawValue.uuidString)
                .execute().value
            role = roles.first.flatMap { CircleMembershipRole(rawValue: $0.role) }
        }
        try rpc.verify(viewer)
        var names: [UserID: String] = [:]
        for participant in participants {
            if let name = participant.displayName {
                names[UserID(participant.userID)] = name
            }
        }
        return CommitmentSnapshot(
            commitment: commitment,
            participations: participants.compactMap { Self.participation(from: $0, commitmentID: id) },
            contributions: days.map {
                CommitmentContribution(
                    commitmentID: id, userID: UserID($0.userID), day: $0.day, value: $0.value, completed: $0.completed,
                    recordedAt: $0.recordedAt
                )
            },
            names: names, viewerRole: role, hidden: [], aggregateTotal: total
        )
    }

    public func participation(in id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentParticipation? {
        let ref: [String: RPCValue] = ["challenge_ref": .string(id.rawValue.uuidString)]
        let participants: [ParticipantRow] = try await rpc.rows("list_commitment_participants", ref, viewer: viewer)
        return participants.first { $0.userID == viewer.rawValue }.flatMap { Self.participation(from: $0, commitmentID: id) }
    }

    // MARK: Changing

    private func require(_ done: Bool, _ error: GroupCommitmentError = .notAllowed) throws {
        guard done else { throw error }
    }

    public func create(_ commitment: GroupCommitment, settings: ParticipationSettings, viewer: UserID) async throws {
        guard commitment.creatorID == viewer else { throw GroupCommitmentError.notAllowed }
        // The same refusal the server makes, so nothing sensitive is even sent.
        if commitment.mode == .competitive {
            _ = try CompetitiveMetric(commitment.metric)
        }
        try await require(rpc.flag("create_group_commitment", Self.createParameters(commitment, settings: settings), viewer: viewer))
    }

    public func invite(_ people: [UserID], to id: GroupCommitmentID, viewer: UserID) async throws -> Int {
        let api = try await rpc.database(viewer)
        let added: Int = try await api.rpc("invite_to_commitment", params: [
            "challenge_ref": RPCValue.string(id.rawValue.uuidString),
            "invitees": RPCValue.strings(people.map(\.rawValue.uuidString)),
        ]).execute().value
        try rpc.verify(viewer)
        return added
    }

    public func join(_ id: GroupCommitmentID, settings: ParticipationSettings, viewer: UserID) async throws {
        try await require(rpc.flag("join_group_commitment", [
            "challenge_ref": .string(id.rawValue.uuidString),
            "member_zone": .string(settings.timeZoneID),
            "member_sharing": .string(Self.sharingName(settings.sharing)),
            "member_consent": .bool(settings.competitiveConsent),
            "member_target": .number(settings.individualDailyTarget),
        ], viewer: viewer))
    }

    public func updateSettings(_ settings: ParticipationSettings, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await require(
            rpc.flag("update_commitment_settings", Self.settingsParameters(id, settings, hideName: nil), viewer: viewer),
            .notParticipant
        )
    }

    public func setHidesName(_ hides: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        let ref: [String: RPCValue] = ["challenge_ref": .string(id.rawValue.uuidString)]
        let rows: [ParticipantRow] = try await rpc.rows("list_commitment_participants", ref, viewer: viewer)
        guard let mine = rows.first(where: { $0.userID == viewer.rawValue }),
              let current = Self.participation(from: mine, commitmentID: id) else { throw GroupCommitmentError.notParticipant }
        try await require(
            rpc.flag("update_commitment_settings", Self.settingsParameters(id, current.settings, hideName: hides), viewer: viewer),
            .notParticipant
        )
    }

    public func setPaused(_ paused: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await require(rpc.flag("set_commitment_paused", [
            "challenge_ref": .string(id.rawValue.uuidString), "paused": .bool(paused),
        ], viewer: viewer), .invalidTransition)
    }

    public func leave(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await require(
            rpc.flag("leave_group_challenge", ["challenge_ref": .string(id.rawValue.uuidString)], viewer: viewer),
            .invalidTransition
        )
    }

    public func remove(_ member: UserID, from id: GroupCommitmentID, viewer: UserID) async throws {
        try await require(rpc.flag("remove_commitment_member", [
            "challenge_ref": .string(id.rawValue.uuidString), "member": .string(member.rawValue.uuidString),
        ], viewer: viewer))
    }

    public func end(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await require(rpc.flag("end_group_commitment", ["challenge_ref": .string(id.rawValue.uuidString)], viewer: viewer))
    }

    public func setRestDay(_ day: LocalDay, isRest: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await require(rpc.flag("set_commitment_rest_day", [
            "challenge_ref": .string(id.rawValue.uuidString), "rest_day": .day(day), "is_rest": .bool(isRest),
        ], viewer: viewer), .restDayLimit)
    }

    public func contribute(_ contribution: CommitmentContribution, viewer: UserID) async throws {
        guard contribution.userID == viewer else { throw GroupCommitmentError.notAllowed }
        try await require(rpc.flag("record_commitment_contribution", [
            "challenge_ref": .string(contribution.commitmentID.rawValue.uuidString),
            "for_day": .day(contribution.day),
            "day_value": .number(contribution.value),
            "day_completed": .bool(contribution.completed),
        ], viewer: viewer), .invalidValue)
    }
}

// `record_commitment_contribution` answers only true or false: it gives no reason, and `false` also covers moments that
// pass (a day the server does not count yet near midnight, the per-day cap). So `false` stays `.invalidValue`, which
// the automatic feed treats as "skip this day and retry later"; standing problems (left, removed, ended) are found
// from the participation read, never guessed from this answer.
