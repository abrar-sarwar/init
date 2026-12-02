import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Achievements on Supabase (migration 0017). The device evaluates its own events; the server
/// receives only the unlock (id, time, visibility) and, for circle and challenge facts, the ids it
/// can check against its own data. It never receives steps, distance, flights, workouts or mindful
/// minutes, or any event that carries them.
public struct SupabaseAchievementRepository: AchievementRemoteSyncing {
    struct SubmitParameters: Encodable {
        let achievement: String
        let key: String
        let unlocked: String
        let unlock_visibility: String
        let version: Int
    }

    struct VisibilityParameters: Encodable, Equatable {
        let achievement_id: String
        let visibility: String
    }

    struct EventsParameters: Encodable {
        let events: [EventRow]
    }

    struct EventRow: Encodable, Equatable {
        let kind: String
        let key: String
        let subject: String
        let occurred_at: String
    }

    private struct UnlockRow: Decodable {
        let achievementID: String
        let unlockedAt: Date
        let definitionVersion: Int
        let visibility: String
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    // MARK: Mapping (pure, tested)

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func parameters(for unlock: AchievementUnlock) -> SubmitParameters {
        SubmitParameters(
            achievement: unlock.achievementID.rawValue, key: unlock.idempotencyKey, unlocked: timestamp(unlock.unlockedAt),
            unlock_visibility: unlock.visibility.rawValue, version: unlock.definitionVersion
        )
    }

    /// The facts the server checks itself. Anything else, health above all, is dropped here, before
    /// it could be encoded.
    static func rows(from events: [AchievementEvent]) -> [EventRow] {
        events.compactMap { event in
            guard event.isServerShareable else { return nil }
            let kind: String
            let subject: String
            switch event.payload {
            case let .circleJoined(circle, _): (kind, subject) = ("circle_joined", circle)
            case let .circleCreated(circle): (kind, subject) = ("circle_created", circle)
            case let .challengeCompleted(challenge, _): (kind, subject) = ("challenge_completed", challenge)
            default: return nil
            }
            return EventRow(kind: kind, key: event.idempotencyKey, subject: subject, occurred_at: timestamp(event.occurredAt))
        }
    }

    // MARK: AchievementRemoteSyncing

    public func submit(_ unlock: AchievementUnlock) async throws {
        let api = try await database()
        if unlock.visibility == .privateOnly {
            // Narrowing a row the server holds works whatever the unlock's window (migration 0020). A server without
            // that function, or without the row, falls through to the ordinary submit.
            let narrowed: Bool? = try? await api.rpc(
                "set_achievement_visibility",
                params: VisibilityParameters(achievement_id: unlock.achievementID.rawValue, visibility: unlock.visibility.rawValue)
            ).execute().value
            if narrowed == true {
                return
            }
        }
        let status: String = try await api.rpc("submit_achievement_unlock", params: Self.parameters(for: unlock)).execute().value
        if status == "rejected" {
            throw AchievementSyncError.rejected
        }
    }

    public func fetchUnlocks() async throws -> [AchievementUnlock] {
        let api = try await database()
        let data = try await api.rpc("list_my_achievements").execute().data
        return try Self.decoder().decode([UnlockRow].self, from: data).map {
            AchievementUnlock(
                achievementID: AchievementID($0.achievementID), unlockedAt: $0.unlockedAt, definitionVersion: $0.definitionVersion,
                visibility: AchievementVisibility(rawValue: $0.visibility) ?? .privateOnly
            )
        }
    }

    public func submitSocialEvents(_ events: [AchievementEvent]) async throws {
        let rows = Self.rows(from: events)
        guard !rows.isEmpty else { return }
        let api = try await database()
        let _: Int = try await api.rpc("record_achievement_events", params: EventsParameters(events: rows)).execute().value
    }

    private static func decoder() -> JSONDecoder {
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

    private func database() async throws -> PostgrestClient {
        let session = try await client.auth.session
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}
