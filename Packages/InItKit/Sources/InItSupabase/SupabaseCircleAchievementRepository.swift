import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Circle achievements on Supabase (migration 0023). The server decides everything: it evaluates a circle's own
/// commitments (`evaluate_circle_achievements`, rate limited, members only) and the app only reads the result. There is no
/// call that writes an unlock. Decorations are applied through `apply_circle_decoration`, which checks the circle owns it.
public struct SupabaseCircleAchievementRepository: CircleAchievementRepository {
    struct Overview: Decodable, Equatable {
        struct Unlock: Decodable, Equatable {
            let achievementID: String
            let unlockedAt: Date
            let version: Int
            let evidence: Evidence
            let commitmentID: UUID?

            private enum CodingKeys: String, CodingKey {
                case achievementID = "achievement_id"
                case unlockedAt = "unlocked_at"
                case version
                case evidence
                case commitmentID = "commitment_id"
            }
        }

        struct Evidence: Decodable, Equatable {
            let members: Int
            let days: Int
            let version: Int
        }

        struct Progress: Decodable, Equatable {
            let achievementID: String
            let progress: Int

            private enum CodingKeys: String, CodingKey {
                case achievementID = "achievement_id"
                case progress
            }
        }

        let circleID: UUID
        let unlocks: [Unlock]
        let progress: [Progress]
        let rewards: [String]

        private enum CodingKeys: String, CodingKey {
            case circleID = "circle_id"
            case unlocks
            case progress
            case rewards
        }
    }

    private let rpc: SupabaseRPC

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        rpc = SupabaseRPC(client: client, configuration: configuration)
    }

    // MARK: Mapping (pure, tested)

    /// The server stores `{"members": n, "days": n, "version": n}`.
    static func evidence(_ raw: Overview.Evidence) -> CircleAchievementEvidence {
        CircleAchievementEvidence(memberCount: raw.members, daySpan: raw.days, version: raw.version)
    }

    static func state(from overview: Overview, fetchedAt: Date) -> CircleAchievementState {
        let circleID = CircleID(overview.circleID)
        let unlocks: [CircleAchievementUnlock] = overview.unlocks.compactMap { row in
            guard CircleAchievementCatalog.definition(AchievementID(row.achievementID)) != nil else { return nil }
            return CircleAchievementUnlock(
                circleID: circleID, achievementID: AchievementID(row.achievementID), unlockedAt: row.unlockedAt, version: row.version,
                evidence: Self.evidence(row.evidence), commitmentID: row.commitmentID.map { GroupCommitmentID($0) }
            )
        }
        let reported = Dictionary(overview.progress.map { ($0.achievementID, $0.progress) }, uniquingKeysWith: max)
        let progress = CircleAchievementCatalog.definitions.map { definition in
            CircleAchievementProgress(
                achievementID: definition.id,
                progress: min(reported[definition.id.rawValue] ?? 0, definition.target),
                target: definition.target
            )
        }
        return CircleAchievementState(
            circleID: circleID, unlocks: unlocks, progress: progress, ownedRewardIDs: Set(overview.rewards), fetchedAt: fetchedAt
        )
    }

    static func overviewParameters(circleID: CircleID?) -> [String: RPCValue] {
        ["for_circle": .uuid(circleID?.rawValue)]
    }

    static func evaluateParameters(circleID: CircleID) -> [String: RPCValue] {
        ["circle": .string(circleID.rawValue.uuidString)]
    }

    static func decorationParameters(_ rewardID: String?, circleID: CircleID) -> [String: RPCValue] {
        ["circle": .string(circleID.rawValue.uuidString), "reward": .text(rewardID)]
    }

    // MARK: CircleAchievementRepository

    public func states(viewer: UserID, circleID: CircleID?) async throws -> [CircleAchievementState] {
        let overviews: [Overview] = try await overview(circleID: circleID, viewer: viewer)
        let now = Date()
        return overviews.map { Self.state(from: $0, fetchedAt: now) }
    }

    public func evaluate(circleID: CircleID, viewer: UserID) async throws -> CircleAchievementState {
        let api = try await rpc.database(viewer)
        let outcome: Int? = try await api.rpc("evaluate_circle_achievements", params: Self.evaluateParameters(circleID: circleID))
            .execute().value
        try rpc.verify(viewer)
        guard let outcome else { throw CircleAchievementError.notAMember }
        if outcome < 0 {
            throw CircleAchievementError.rateLimited
        }
        guard let state = try await states(viewer: viewer, circleID: circleID).first else { throw CircleAchievementError.notAMember }
        return state
    }

    public func applyDecoration(_ rewardID: String?, to circleID: CircleID, viewer: UserID) async throws {
        let accepted = try await rpc.flag(
            "apply_circle_decoration",
            Self.decorationParameters(rewardID, circleID: circleID),
            viewer: viewer
        )
        if !accepted {
            throw CircleAchievementError.rewardNotOwned
        }
    }

    private func overview(circleID: CircleID?, viewer: UserID) async throws -> [Overview] {
        let api = try await rpc.database(viewer)
        let data = try await api.rpc("circle_achievement_overview", params: Self.overviewParameters(circleID: circleID)).execute().data
        try rpc.verify(viewer)
        return try SupabaseRPC.decoder().decode([Overview].self, from: data)
    }
}
