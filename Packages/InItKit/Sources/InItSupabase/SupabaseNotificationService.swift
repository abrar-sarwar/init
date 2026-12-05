import Foundation
import InItConfiguration
import InItCore
import Supabase

/// The notifications backend of migration 0032: history written by server triggers, preferences the server applies
/// before a push, and this device's push token. Every call is made as the signed-in person and checked against
/// `viewer`, so an account switch mid-call can't read or write the next person's data.
public struct SupabaseNotificationService: NotificationRemoteServicing {
    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    struct Row: Decodable {
        let id: UUID
        let kind: String
        let category: String
        let title: String
        let body: String
        let link: String?
        let actor_id: UUID?
        let circle_id: UUID?
        let dedupe_key: String
        let created_at: Date
        let read_at: Date?

        /// `nil` for a kind this build doesn't know (written by a newer server).
        var notification: InItNotification? {
            guard let kind = NotificationKind(rawValue: kind), kind != .confirmation else { return nil }
            return InItNotification(
                id: id.uuidString.lowercased(),
                kind: kind,
                title: title,
                body: body,
                artwork: PushPayload.defaultArtwork(for: kind),
                destination: link.flatMap(NotificationDestination.init(link:)),
                createdAt: created_at,
                dedupeKey: dedupe_key,
                actorID: actor_id.map(UserID.init),
                circleID: circle_id.map(CircleID.init),
                readAt: read_at,
                actions: PushPayload.defaultActions(for: kind)
            )
        }
    }

    public func recent(viewer: UserID) async throws -> [InItNotification] {
        let api = try await database(viewer)
        let rows: [Row] = try await api.from("notifications")
            .select("id, kind, category, title, body, link, actor_id, circle_id, dedupe_key, created_at, read_at")
            .order("created_at", ascending: false)
            .limit(100)
            .execute().value
        try verify(viewer)
        return rows.compactMap(\.notification)
    }

    public func markRead(_ ids: [String], viewer: UserID) async throws {
        let uuids = ids.compactMap(UUID.init(uuidString:)).map(\.uuidString)
        guard !uuids.isEmpty else { return }
        let api = try await database(viewer)
        _ = try await api.rpc("mark_notifications_read", params: ["p_ids": uuids]).execute()
        try verify(viewer)
    }

    public func markAllRead(viewer: UserID) async throws {
        let api = try await database(viewer)
        _ = try await api.rpc("mark_all_notifications_read").execute()
        try verify(viewer)
    }

    struct PreferencesRow: Encodable {
        let user_id: UUID
        let social, circles, goal_reminders, milo, achievements, recommendations: Bool
        let daily_summary, weekly_summary, sensitive_previews, competitive: Bool
        let quiet_start_minute, quiet_end_minute: Int
        let time_zone: String
        let reminder_frequency: String

        init(_ prefs: NotificationPreferences, timeZone: TimeZone, viewer: UserID) {
            user_id = viewer.rawValue
            social = prefs.social
            circles = prefs.circles
            goal_reminders = prefs.goalReminders
            milo = prefs.milo
            achievements = prefs.achievements
            recommendations = prefs.recommendations
            daily_summary = prefs.dailySummary
            weekly_summary = prefs.weeklySummary
            sensitive_previews = prefs.sensitivePreviews
            competitive = prefs.competitive
            // Equal start and end is how "no quiet hours" is stored.
            quiet_start_minute = prefs.quietHours.startMinute
            quiet_end_minute = prefs.quietHours.endMinute
            time_zone = timeZone.identifier
            reminder_frequency = prefs.reminderFrequency.rawValue
        }
    }

    public func savePreferences(_ preferences: NotificationPreferences, timeZone: TimeZone, viewer: UserID) async throws {
        let api = try await database(viewer)
        _ = try await api.from("notification_preferences")
            .upsert(PreferencesRow(preferences, timeZone: timeZone, viewer: viewer), onConflict: "user_id")
            .execute()
        try verify(viewer)
    }

    public func registerDevice(token: String, environment: PushEnvironment, appVersion: String, viewer: UserID) async throws {
        let api = try await database(viewer)
        let accepted: Bool = try await api.rpc("register_push_device", params: [
            "p_token": token, "p_environment": environment.rawValue, "p_app_version": appVersion,
        ]).execute().value
        try verify(viewer)
        guard accepted else { throw RepositoryError.unauthorized }
    }

    public func unregisterDevice(token: String, viewer: UserID) async throws {
        let api = try await database(viewer)
        _ = try await api.rpc("unregister_push_device", params: ["p_token": token]).execute()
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
