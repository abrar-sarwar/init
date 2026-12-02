import Foundation
import InItCore
import Testing

/// The reward catalog lives twice: in `RewardCatalog.standard` (what the app grants and shows) and in
/// `supabase/migrations/0018_rewards.sql` (what `claim_reward` validates against). This pins them
/// together and checks the migration's write rules in text.
@Suite("Reward catalog and migration 0018")
struct RewardSeedTests {
    static func literal(_ text: String) -> String {
        AchievementSeedTests.literal(text)
    }

    static func row(_ definition: RewardDefinition) -> String {
        let fields = [
            literal(definition.id), literal(definition.kind.slotName), literal(definition.name), literal(definition.rarity.rawValue),
            literal(definition.source.kind), literal(definition.source.reference),
        ]
        return "  (" + fields.joined(separator: ", ") + ")"
    }

    /// The rewards seeded by 0027 (verified frames and banners), in the order that migration lists them. Everything else is 0018's.
    static let addedIn0027 = ["profileframe:finisher", "profilebanner:podpower", "profileframe:steadymonth", "profilebanner:steadyweek"]

    static var seed: String {
        seed(of: RewardCatalog.standard.definitions.filter { !addedIn0027.contains($0.id) })
    }

    static var seed0027: String {
        seed(of: addedIn0027.compactMap { RewardCatalog.standard.definition($0) })
    }

    static func seed(of definitions: [RewardDefinition]) -> String {
        let header = "insert into public.reward_definitions (id, kind, name, rarity, source_type, source_ref)\nvalues\n"
        let rows = definitions.map(row).joined(separator: ",\n")
        return header + rows + "\non conflict (id) do update set kind = excluded.kind, name = excluded.name, rarity = excluded.rarity,\n  source_type = excluded.source_type, source_ref = excluded.source_ref;\n"
    }

    static var migration: String {
        get throws {
            try AchievementSeedTests.finalSeedMigration
        }
    }

    @Test(
        "Writes the reward seed when asked (INIT_WRITE_REWARD_SEED=/path)",
        .enabled(if: ProcessInfo.processInfo.environment["INIT_WRITE_REWARD_SEED"] != nil)
    )
    func writeSeed() throws {
        let path = try #require(ProcessInfo.processInfo.environment["INIT_WRITE_REWARD_SEED"])
        try Self.seed.write(toFile: path, atomically: true, encoding: .utf8)
    }

    static var migration0027: String {
        get throws {
            var url = URL(fileURLWithPath: #filePath)
            for _ in 0 ..< 5 {
                url.deleteLastPathComponent()
            }
            return try String(contentsOf: url.appending(path: "supabase/migrations/0027_circle_member_rewards.sql"), encoding: .utf8)
        }
    }

    @Test("Migrations 0018 and 0027 seed exactly the reward catalog, row for row")
    func seedMatchesCatalog() throws {
        let sql = try Self.migration
        #expect(sql.contains(Self.seed), "re-run with INIT_WRITE_REWARD_SEED to regenerate the seed block")
        let added = try Self.migration0027
        #expect(added.contains(Self.seed0027), "0027's rows match the catalog's verified frames and banners")
        for definition in RewardCatalog.standard.definitions {
            let home = Self.addedIn0027.contains(definition.id) ? added : sql
            #expect(home.contains(Self.row(definition)), "\(definition.id) is seeded")
        }
    }

    @Test("Every frame and banner other people can see comes from a source the server checks; growth ones do not")
    func shownToOthersMatchesServerSources() throws {
        let added = try Self.migration0027
        for reward in RewardCatalog.standard.profileRewards {
            #expect(reward.isShownToOthers == reward.source.isServerValidatable, "\(reward.id)")
            #expect(reward.isShownToOthers == Self.addedIn0027.contains(reward.id), "\(reward.id) is verifiable exactly when 0027 seeds it")
            #expect(reward.audienceLabel == (reward.isShownToOthers ? "Others can see this one" : "Only you see this one"))
        }
        // The server's rules for frames and banners, in text.
        #expect(added.contains("if is_profile and not achievement.server_eligible then"))
        #expect(added.contains("function public.claim_circle_member_reward(target_circle uuid, circle_achievement text)"))
        #expect(added.contains("having count(*) filter (where d.kept and d.day <= unlock_day) >= 3"))
        #expect(added.contains("revoke execute on function public.claim_circle_member_reward(uuid, text) from public, anon;"))
        #expect(added.contains("security definer set search_path = ''"))
        #expect(!added.contains("service_role"))
        // Each source achievement is something the server verifies: a server-eligible personal one, or a circle achievement.
        for reward in RewardCatalog.standard.profileRewards where reward.isShownToOthers {
            switch reward.source {
            case let .achievement(id): #expect(AchievementCatalog.definition(id)?.serverEligible == true, "\(reward.id)")
            case let .circleAchievement(id): #expect(CircleAchievementCatalog.definition(id) != nil, "\(reward.id)")
            default: Issue.record("\(reward.id) has a source the server cannot verify")
            }
        }
    }

    @Test("Every achievement reward points at a seeded reward whose source is that achievement")
    func achievementRewardsAreSeeded() {
        for definition in AchievementCatalog.definitions {
            guard let rewardID = definition.rewardID else { continue }
            let reward = RewardCatalog.standard.definition(rewardID)
            #expect(reward?.source.kind == "achievement" && reward?.source.reference == definition.id.rawValue)
        }
    }

    @Test("Inventory and audit tables are own-rows read-only; the only write is the checking function")
    func writeRules() throws {
        let sql = try Self.migration
        for table in ["reward_definitions", "cosmetic_inventory", "reward_grants"] {
            #expect(sql.contains("alter table public.\(table) enable row level security"), "\(table) has RLS")
            #expect(sql.contains("revoke all on table public.\(table) from public, anon, authenticated"))
            #expect(sql.contains("grant select on table public.\(table) to authenticated"))
            #expect(!sql.contains("grant insert on table public.\(table)"), "no client insert on \(table)")
            #expect(!sql.contains("grant update on table public.\(table)"))
            #expect(!sql.contains("grant delete on table public.\(table)"))
        }
        #expect(sql.contains("constraint cosmetic_inventory_unique_item unique (user_id, cosmetic_ref)"))
        #expect(sql.contains("constraint cosmetic_inventory_unique_key unique (user_id, grant_key)"))
        #expect(sql.contains("constraint reward_grants_unique_key unique (user_id, grant_key)"))
        #expect(sql.contains("user_id uuid not null references public.profiles (id) on delete cascade"))
        #expect(sql.contains("function public.claim_reward(reward text, grant_key text)"))
        #expect(sql.contains("security definer set search_path = ''"))
        #expect(sql.contains("revoke execute on function public.claim_reward(text, text) from public, anon;"))
        #expect(sql.contains("grant execute on function public.claim_reward(text, text) to authenticated;"))
        #expect(!sql.contains("service_role"))
    }

    @Test("The server grants only what it can check: achievements, held and (when eligible) verified")
    func serverChecksAchievement() throws {
        let sql = try Self.migration
        #expect(sql.contains("if def.source_type <> 'achievement' then"), "consistency and growth are never granted by the server")
        #expect(sql.contains("from public.user_achievements u where u.user_id = me and u.achievement_id = def.source_ref"))
        #expect(sql.contains("if achievement.server_eligible and not held.verified then"))
        #expect(sql.contains("grant_key is distinct from expected_key"), "the key must be the one the server derives")
        // Source kinds in the CHECK are exactly the domain's.
        #expect(sql.contains("source_type text not null check (source_type in ('achievement', 'track', 'growth', 'season', 'campaign'))"))
        let kinds = Set(RewardCatalog.standard.definitions.map(\.source.kind))
        #expect(kinds.isSubset(of: ["achievement", "track", "growth", "season", "campaign"]))
    }

    @Test("Client parameters name exactly the function's parameters")
    func parameterNames() throws {
        let sql = try Self.migration
        #expect(sql.contains("claim_reward(reward text, grant_key text)"))
    }
}
