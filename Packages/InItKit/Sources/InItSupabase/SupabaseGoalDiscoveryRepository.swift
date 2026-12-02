import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Discoverable goal signals on Supabase (`goal_signals` and `discoverable_goal_signals()`, migration 0030). A person writes only
/// their own rows. What comes back is chosen by the server: friends and circle-mates, never across a block, with how close each is.
/// Rows hold derived meaning (area, generic activity, rough size), never titles or progress.
public actor SupabaseGoalDiscoveryRepository: GoalDiscoveryRepository {
    private struct Row: Codable {
        let id: UUID
        let owner_id: UUID
        let goal_id: UUID
        let domain: String
        let concepts: [String]
        let measure: String
        let weekly_amount: Double?
        let sessions_per_week: Double?
        let is_sensitive: Bool
        let published_at: String
    }

    private struct VisibleRow: Codable {
        let id: UUID
        let owner_id: UUID
        let goal_id: UUID
        let domain: String
        let concepts: [String]
        let measure: String
        let weekly_amount: Double?
        let sessions_per_week: Double?
        let is_sensitive: Bool
        let published_at: String
        let is_friend: Bool
        let shared_circles: [UUID]
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func publish(_ signal: DiscoverableGoalSignal) async throws {
        let api = try await database(signal.ownerID)
        let f = signal.features
        let row = Row(
            id: signal.id.rawValue, owner_id: signal.ownerID.rawValue, goal_id: signal.goalID.rawValue, domain: f.domain.rawValue,
            concepts: Array(f.concepts.prefix(4)), measure: f.measure.rawValue, weekly_amount: f.weeklyAmount,
            sessions_per_week: f.sessionsPerWeek.map { min($0, 14) }, is_sensitive: f.isSensitive,
            published_at: ISO8601DateFormatter().string(from: signal.publishedAt)
        )
        try await api.from("goal_signals").upsert(row, onConflict: "owner_id,goal_id").execute()
    }

    public func withdraw(goalID: GoalID, owner: UserID) async throws {
        let api = try await database(owner)
        try await api.from("goal_signals").delete().eq("owner_id", value: owner.description).eq("goal_id", value: goalID.description)
            .execute()
    }

    public func signals(visibleTo viewer: UserID) async throws -> [DiscoveredSignal] {
        let api = try await database(viewer)
        let rows: [VisibleRow] = try await api.rpc("discoverable_goal_signals").execute().value
        return rows.compactMap { row in
            guard let domain = ActivityDomain(rawValue: row.domain), let measure = MeasureKind(rawValue: row.measure) else { return nil }
            let features = GoalFeatures(
                concepts: row.concepts, domain: domain, measure: measure, weeklyAmount: row.weekly_amount,
                sessionsPerWeek: row.sessions_per_week, isSensitive: row.is_sensitive
            )
            let signal = DiscoverableGoalSignal(
                id: DiscoverableSignalID(row.id), ownerID: UserID(row.owner_id), goalID: GoalID(row.goal_id), features: features,
                publishedAt: Self.date(row.published_at) ?? Date()
            )
            let circles = row.shared_circles.map { CircleID($0) }
            return DiscoveredSignal(
                signal: signal,
                proximity: row.is_friend ? .friend : .circleMate(shared: circles.count),
                sharedCircles: circles
            )
        }
    }

    private static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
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
