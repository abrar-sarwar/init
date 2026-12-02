import Foundation
import InItCore
import Testing

/// The catalog lives twice: in `AchievementCatalog.definitions` (what the app evaluates) and in
/// `supabase/migrations/0017_achievements.sql` (what the server validates against and what friends'
/// clients read). This pins them together, and checks the migration's privacy rules in text.
@Suite("Achievement catalog and migration 0017")
struct AchievementSeedTests {
    static func literal(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    static func timestamp(_ date: Date?) -> String {
        guard let date else { return "null" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return "timestamptz '\(formatter.string(from: date))'"
    }

    static func row(_ definition: AchievementDefinition) -> String {
        let fields = [
            literal(definition.id.rawValue), String(definition.version), literal(definition.title), literal(definition.detail),
            literal(definition.artworkID), literal(definition.category.rawValue), literal(definition.rarity.rawValue),
            String(definition.target), literal(definition.defaultVisibility.rawValue),
            definition.rewardID.map(literal) ?? "null",
            timestamp(definition.window?.start), timestamp(definition.window?.end),
            definition.serverEligible ? "true" : "false", definition.healthDerived ? "true" : "false",
        ]
        return "  (" + fields.joined(separator: ", ") + ")"
    }

    static var seed: String {
        seed(for: AchievementCatalog.baseDefinitions)
    }

    static func seed(for definitions: [AchievementDefinition]) -> String {
        let header = "insert into public.achievement_definitions\n  (id, version, title, detail, artwork_id, category, rarity, target, default_sharing, reward_id, window_start, window_end, server_eligible, health_derived)\nvalues\n"
        let rows = definitions.map(row).joined(separator: ",\n")
        let update = "\non conflict (id) do update set version = excluded.version, title = excluded.title, detail = excluded.detail,\n  artwork_id = excluded.artwork_id, category = excluded.category, rarity = excluded.rarity, target = excluded.target,\n  default_sharing = excluded.default_sharing, reward_id = excluded.reward_id, window_start = excluded.window_start,\n  window_end = excluded.window_end, server_eligible = excluded.server_eligible, health_derived = excluded.health_derived\n  where public.achievement_definitions.version <= excluded.version;\n"
        return header + rows + update
    }

    static var migration: String {
        get throws {
            var url = URL(fileURLWithPath: #filePath)
            for _ in 0 ..< 5 {
                url.deleteLastPathComponent()
            }
            return try String(contentsOf: url.appending(path: "supabase/migrations/0017_achievements.sql"), encoding: .utf8)
        }
    }

    /// The catalog is re-seeded (same upsert) by 0018, which added rewards to achievements and moved
    /// "Milo's Best Friend" to growth (version 2). 0017 keeps the original seed; the final values live here.
    static var finalSeedMigration: String {
        get throws {
            var url = URL(fileURLWithPath: #filePath)
            for _ in 0 ..< 5 {
                url.deleteLastPathComponent()
            }
            return try String(contentsOf: url.appending(path: "supabase/migrations/0018_rewards.sql"), encoding: .utf8)
        }
    }

    @Test(
        "Writes the seed when asked (INIT_WRITE_ACHIEVEMENT_SEED=/path)",
        .enabled(if: ProcessInfo.processInfo.environment["INIT_WRITE_ACHIEVEMENT_SEED"] != nil)
    )
    func writeSeed() throws {
        let path = try #require(ProcessInfo.processInfo.environment["INIT_WRITE_ACHIEVEMENT_SEED"])
        try Self.seed(for: AchievementCatalog.definitions).write(toFile: path, atomically: true, encoding: .utf8)
    }

    @Test("Migration 0018 seeds exactly the base catalog, row for row")
    func seedMatchesCatalog() throws {
        let sql = try Self.finalSeedMigration
        #expect(sql.contains(Self.seed), "re-run with INIT_WRITE_ACHIEVEMENT_SEED to regenerate the seed block")
        for definition in AchievementCatalog.baseDefinitions {
            #expect(sql.contains(Self.row(definition)), "\(definition.id) is seeded")
        }
    }

    @Test("Migration 0030 seeds the focus achievements, row for row")
    func focusSeedMatchesCatalog() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        let sql = try String(contentsOf: url.appending(path: "supabase/migrations/0030_goal_matching_focus.sql"), encoding: .utf8)
        for definition in AchievementCatalog.focusDefinitions {
            #expect(sql.contains(Self.row(definition)), "\(definition.id) is seeded by 0030")
        }
        #expect(AchievementCatalog.focusDefinitions.count == 9)
    }

    @Test("Migration 0017 enables RLS on every achievement table and grants only select")
    func tablesAreProtected() throws {
        let sql = try Self.migration
        for table in ["achievement_definitions", "user_achievements", "achievement_progress", "achievement_events"] {
            #expect(sql.contains("alter table public.\(table) enable row level security"), "\(table) has RLS")
            #expect(sql.contains("revoke all on table public.\(table) from public, anon, authenticated"))
            #expect(sql.contains("grant select on table public.\(table) to authenticated"))
            #expect(!sql.contains("grant insert on table public.\(table)"), "writes go through functions only")
            #expect(!sql.contains("grant update on table public.\(table)"))
            #expect(!sql.contains("grant delete on table public.\(table)"))
        }
        #expect(sql.contains("unique (user_id, achievement_id)"))
        #expect(sql.contains("unique (user_id, idempotency_key)"))
        #expect(sql.contains("references public.profiles (id) on delete cascade"))
    }

    @Test("The server never learns health: no health kind exists and every health definition is private and unchecked")
    func healthNeverReachesTheServer() throws {
        let sql = try Self.migration
        #expect(sql.contains("kind in ('circle_joined', 'circle_created', 'challenge_completed')"))
        for word in ["steps", "distance", "workout", "mindful", "flights"] {
            // The words appear only in comments and definition copy, never as an event kind or a column.
            #expect(!sql.contains("kind = '\(word)"), "\(word)")
        }
        #expect(sql.contains("not health_derived or default_sharing = 'private'"))
        #expect(sql.contains("not (health_derived and server_eligible)"))
        #expect(sql.contains("or def.health_derived"), "progress for a health achievement is refused")
        for definition in AchievementCatalog.definitions where definition.healthDerived {
            #expect(definition.defaultVisibility == .privateOnly && !definition.serverEligible)
        }
    }

    @Test("Every server-eligible achievement has a server-side check, and nothing else does")
    func serverChecksMatchCatalog() throws {
        let sql = try Self.migration
        let eligible = AchievementCatalog.definitions.filter(\.serverEligible).map(\.id.rawValue)
        #expect(!eligible.isEmpty)
        for id in eligible {
            #expect(sql.contains("when '\(id)' then"), "\(id) is checked against real data")
        }
        let checked = sql.matches(of: #/when '([a-z-]+)' then/#).map { String($0.output.1) }
        #expect(Set(checked) == Set(eligible))
    }

    @Test("Blocked people see nothing: visibility is checked against blocks in both directions")
    func blocksRespected() throws {
        let sql = try Self.migration
        #expect(sql.contains("not init_authorization.is_blocked_with(owner)"))
        #expect(!sql.contains("service_role"))
    }
}
