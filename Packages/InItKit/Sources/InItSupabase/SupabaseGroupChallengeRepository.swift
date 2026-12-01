import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Group challenges on Supabase (migration 0012). Every write goes through a server function that
/// acts as the signed-in person: they can only invite friends, only answer their own invitations
/// and only contribute their own entries.
public struct SupabaseGroupChallengeRepository: GroupChallengeRepository {
    private struct Row: Decodable {
        let id: UUID
        let creatorID: UUID
        let circleID: UUID?
        let title: String
        let detail: String
        let kind: String
        let measure: ChallengeMeasure
        let target: Double
        let categories: [String]
        let startsAt: Date
        let endsAt: Date
        let createdAt: Date
        let myStatus: String?
    }

    private struct StandingRow: Decodable {
        let userID: UUID
        let displayName: String
        let total: Double
        let joinedAt: Date
    }

    private struct InvitationRow: Decodable {
        let inviteeID: UUID
        let status: String
    }

    struct CreateParameters: Encodable {
        let challenge_id: UUID
        let challenge_title: String
        let challenge_detail: String
        let challenge_kind: String
        let challenge_measure: ChallengeMeasure
        let challenge_target: Double
        let challenge_categories: [String]
        let challenge_circle: UUID?
        let starts: Date
        let ends: Date

        /// PostgREST picks a function by the keys sent, and synthesized Encodable leaves nil out:
        /// write every key, nil as null, or the call matches no function.
        private enum CodingKeys: String,
            CodingKey { case challenge_id, challenge_title, challenge_detail, challenge_kind, challenge_measure, challenge_target,
                         challenge_categories, challenge_circle, starts, ends
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(challenge_id, forKey: .challenge_id)
            try container.encode(challenge_title, forKey: .challenge_title)
            try container.encode(challenge_detail, forKey: .challenge_detail)
            try container.encode(challenge_kind, forKey: .challenge_kind)
            try container.encode(challenge_measure, forKey: .challenge_measure)
            try container.encode(challenge_target, forKey: .challenge_target)
            try container.encode(challenge_categories, forKey: .challenge_categories)
            try container.encode(challenge_circle, forKey: .challenge_circle)
            try container.encode(starts, forKey: .starts)
            try container.encode(ends, forKey: .ends)
        }
    }

    private struct InviteParameters: Encodable {
        let challenge_ref: UUID
        let invitees: [UUID]
    }

    private struct RespondParameters: Encodable {
        let challenge_ref: UUID
        let accept: Bool
    }

    private struct WithdrawParameters: Encodable {
        let challenge_ref: UUID
        let invitee: UUID
    }

    private struct ContributionParameters: Encodable {
        let challenge_ref: UUID
        let entry: UUID
        let entry_amount: Double
        let entry_recorded_at: Date
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    /// Category names as the server stores them (snake case of the Swift raw values).
    static func sqlName(_ category: GoalCategory) -> String {
        category.rawValue.reduce(into: "") { result, character in
            if character.isUppercase {
                result += "_" + character.lowercased()
            } else {
                result.append(character)
            }
        }
    }

    static func category(_ name: String) -> GoalCategory? {
        GoalCategory.allCases.first { sqlName($0) == name }
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let full = ISO8601DateFormatter()
            full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = full.date(from: text) ?? ISO8601DateFormatter().date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unreadable date \(text)"))
        }
        return decoder
    }

    public func challenges(viewer: UserID) async throws -> [GroupChallenge] {
        let api = try await database(viewer)
        let data = try await api.rpc("list_group_challenges").execute().data
        let rows = try decoder().decode([Row].self, from: data)
        try verify(viewer)
        return rows.compactMap { row in
            guard let kind = ChallengeKind(rawValue: row.kind) else { return nil }
            let challenge = Challenge(
                id: ChallengeID(row.id), circleID: row.circleID.map(CircleID.init), creatorID: UserID(row.creatorID), title: row.title,
                detail: row.detail, startDate: row.startsAt, endDate: row.endsAt, kind: kind, measure: row.measure, target: row.target,
                categories: row.categories.compactMap(Self.category), createdAt: row.createdAt
            )
            return GroupChallenge(challenge: challenge, status: row.myStatus.flatMap(GroupChallengeStatus.init(rawValue:)) ?? .pending)
        }
    }

    public func create(_ challenge: Challenge, inviting invitees: [UserID], viewer: UserID) async throws -> Int {
        guard challenge.creatorID == viewer else { throw ChallengeError.notAllowed }
        try ChallengePolicy.validate(challenge, circle: nil)
        let api = try await database(viewer)
        let created: Bool = try await api.rpc("create_group_challenge", params: CreateParameters(
            challenge_id: challenge.id.rawValue, challenge_title: challenge.title, challenge_detail: challenge.detail,
            challenge_kind: challenge.kind.rawValue, challenge_measure: challenge.measure, challenge_target: challenge.target,
            challenge_categories: challenge.categories.map(Self.sqlName), challenge_circle: challenge.circleID?.rawValue,
            starts: challenge.startDate, ends: challenge.endDate
        )).execute().value
        try verify(viewer)
        guard created else { throw ChallengeError.notAllowed }
        return invitees.isEmpty ? 0 : try await invite(invitees, to: challenge.id, viewer: viewer)
    }

    public func invite(_ invitees: [UserID], to id: ChallengeID, viewer: UserID) async throws -> Int {
        let api = try await database(viewer)
        let added: Int = try await api.rpc("invite_to_challenge", params: InviteParameters(
            challenge_ref: id.rawValue, invitees: invitees.map(\.rawValue)
        )).execute().value
        try verify(viewer)
        return added
    }

    public func respond(to id: ChallengeID, accept: Bool, viewer: UserID) async throws {
        let api = try await database(viewer)
        let done: Bool = try await api.rpc("respond_to_challenge", params: RespondParameters(challenge_ref: id.rawValue, accept: accept))
            .execute().value
        try verify(viewer)
        guard done else { throw ChallengeError.notAllowed }
    }

    public func withdraw(invitation invitee: UserID, from id: ChallengeID, viewer: UserID) async throws {
        let api = try await database(viewer)
        let done: Bool = try await api.rpc("withdraw_challenge_invitation", params: WithdrawParameters(
            challenge_ref: id.rawValue, invitee: invitee.rawValue
        )).execute().value
        try verify(viewer)
        guard done else { throw ChallengeError.notAllowed }
    }

    public func leave(_ id: ChallengeID, viewer: UserID) async throws {
        let api = try await database(viewer)
        _ = try await api.rpc("leave_group_challenge", params: ["challenge_ref": id.rawValue]).execute()
        try verify(viewer)
    }

    public func invitations(for id: ChallengeID, viewer: UserID) async throws -> [GroupChallengeInvitation] {
        let api = try await database(viewer)
        let rows: [InvitationRow] = try await api.rpc("list_challenge_invitations", params: ["challenge_ref": id.rawValue]).execute().value
        try verify(viewer)
        return rows.compactMap { row in
            GroupChallengeStatus(rawValue: row.status).map { GroupChallengeInvitation(inviteeID: UserID(row.inviteeID), status: $0) }
        }
    }

    public func standings(for id: ChallengeID, viewer: UserID) async throws -> [GroupChallengeStanding] {
        let api = try await database(viewer)
        let data = try await api.rpc("group_challenge_standings", params: ["challenge_ref": id.rawValue]).execute().data
        let rows = try decoder().decode([StandingRow].self, from: data)
        try verify(viewer)
        return rows.map { GroupChallengeStanding(
            userID: UserID($0.userID),
            displayName: $0.displayName,
            total: $0.total,
            joinedAt: $0.joinedAt
        ) }
    }

    public func contribute(_ contributions: [GroupChallengeContribution], to id: ChallengeID, viewer: UserID) async throws {
        let api = try await database(viewer)
        for contribution in contributions {
            _ = try await api.rpc("record_challenge_contribution", params: ContributionParameters(
                challenge_ref: id.rawValue, entry: contribution.entryID.rawValue, entry_amount: contribution.amount,
                entry_recorded_at: contribution.recordedAt
            )).execute()
        }
        try verify(viewer)
    }

    private func verify(_ viewer: UserID) throws {
        guard client.auth.currentUser?.id == viewer.rawValue else { throw RepositoryError.unauthorized }
    }

    private func database(_ viewer: UserID) async throws -> PostgrestClient {
        let session = try await client.auth.session
        guard session.user.id == viewer.rawValue else { throw RepositoryError.unauthorized }
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}
