import Foundation
import InItCore
import Testing

/// Contract between the InItCore domain and `supabase/migrations/0001_initial_schema.sql`.
///
/// The SQL is read from disk, so these tests fail loudly if a table is added without row level
/// security, if an enum case is renamed without updating a CHECK constraint, or if a privileged
/// credential name ever appears in the migration.
@Suite("Supabase schema contract")
struct SupabaseSchemaContractTests {
    private static let requiredTables: Set<String> = [
        "profiles", "goals", "progress_entries", "circles", "circle_members", "goal_circle_shares", "user_blocks",
    ]

    /// Packages/InItKit/Tests/InItCoreTests/<this file> → repository root.
    private static var migrationURL: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return url.appending(path: "supabase/migrations/0001_initial_schema.sql")
    }

    /// Every migration, in order, as one script: the contract is with the schema they add up to.
    private static func loadSQL() throws -> String {
        let directory = migrationURL.deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "sql" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    /// Lower-cased first capture group of every match of `pattern` (case-insensitive).
    private static func captures(_ pattern: String, in sql: String) throws -> [String] {
        let regex = try Regex(pattern).ignoresCase().anchorsMatchLineEndings()
        return sql.matches(of: regex).compactMap { match in
            match.output[1].substring.map { $0.lowercased() }
        }
    }

    private static func createdTables(in sql: String) throws -> Set<String> {
        // Tables in a private schema (`init_account_deletion.*`, `init_ai.*`) are not API tables: no API role has any access to the
        // schema, and `accountDeletionContract` checks that separately.
        try Set(captures(
            #"create\s+table\s+(?!(?:if\s+not\s+exists\s+)?(?:init_account_deletion|init_ai)\.)(?:if\s+not\s+exists\s+)?(?:public\.)?([a-z_]+)"#,
            in: sql
        ))
    }

    private static func rlsEnabledTables(in sql: String) throws -> Set<String> {
        try Set(captures(
            #"alter\s+table\s+(?:only\s+)?(?:public\.)?([a-z_]+)\s+enable\s+row\s+level\s+security"#,
            in: sql
        ))
    }

    /// Policies on Supabase's own `storage.objects` are not on a table these migrations create.
    private static func policyTables(in sql: String) throws -> [String] {
        try captures(#"create\s+policy\s+"[^"]*"\s+on\s+(?:public\.)?(?!storage\.)([a-z_]+)"#, in: sql)
    }

    /// `habitReduction` → `habit_reduction`, matching the SQL CHECK constraints.
    private static func snakeCase(_ camel: String) -> String {
        camel.reduce(into: "") { result, character in
            if character.isUppercase {
                result.append("_")
                result.append(contentsOf: character.lowercased())
            } else {
                result.append(character)
            }
        }
    }

    @Test("Migration file exists and is not empty")
    func migrationExists() throws {
        let sql = try Self.loadSQL()
        #expect(!sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @Test("All required tables are created")
    func requiredTablesExist() throws {
        let tables = try Self.createdTables(in: Self.loadSQL())
        #expect(Self.requiredTables.isSubset(of: tables), "Missing: \(Self.requiredTables.subtracting(tables))")
    }

    @Test("Every CREATE TABLE has a matching ENABLE ROW LEVEL SECURITY")
    func everyTableHasRowLevelSecurity() throws {
        let sql = try Self.loadSQL()
        let tables = try Self.createdTables(in: sql)
        let secured = try Self.rlsEnabledTables(in: sql)
        #expect(!tables.isEmpty)
        #expect(tables == secured, "Without RLS: \(tables.subtracting(secured)); RLS without table: \(secured.subtracting(tables))")
    }

    /// Policies on Supabase's own `storage.objects` are validated here instead of by the table
    /// checks above: each must be scoped to one bucket, and every bucket the migrations create
    /// must be private.
    @Test("Storage policies are scoped to a bucket and buckets are private")
    func storagePolicies() throws {
        let sql = try Self.loadSQL()
        let statements = try sql.split(separator: ";").map(String.init).filter {
            $0.lowercased().contains("on storage.objects")
        }
        let policies = statements.filter { $0.lowercased().contains("create policy") }
        #expect(!policies.isEmpty)
        for policy in policies {
            #expect(policy.contains("bucket_id ="), "Unscoped storage policy: \(policy.prefix(120))")
        }
        let buckets = try Self.captures(#"insert\s+into\s+storage\.buckets[^;]*?values\s*\(\s*'([a-z0-9-]+)'[^;]*?(true|false)"#, in: sql)
        #expect(!buckets.isEmpty)
        let bucketSQL = sql.lowercased().components(separatedBy: "insert into storage.buckets").dropFirst()
        for statement in bucketSQL {
            let head = statement.prefix(while: { $0 != ";" })
            #expect(head.contains(", false,"), "Every bucket must be created with public = false")
        }
    }

    @Test("Circle admins are limited to a whitelist of columns that excludes ownership")
    func adminGuardWhitelist() throws {
        let sql = try Self.loadSQL()
        let guardBody = try #require(sql.components(separatedBy: "function public.guard_circle_admin_updates()").dropFirst().first)
        let list = try #require(guardBody.components(separatedBy: "delegated constant text[] := array[").last?.components(separatedBy: "];")
            .first)
        for forbidden in ["owner_id", "visibility", "focus_categories", "created_at", "id"] {
            #expect(!list.contains("'\(forbidden)'"), "\(forbidden) must stay owner-only")
        }
        for allowed in ["name", "tagline", "identity_kind", "avatar_path"] {
            #expect(list.contains("'\(allowed)'"))
        }
    }

    @Test("Every table has at least one policy")
    func everyTableHasPolicies() throws {
        let sql = try Self.loadSQL()
        let tables = try Self.createdTables(in: sql)
        let withPolicies = try Set(Self.policyTables(in: sql))
        #expect(tables == withPolicies, "Tables without policies: \(tables.subtracting(withPolicies))")
    }

    /// `"select, insert,\n update"` → `["select", "insert", "update"]` (lower-cased, trimmed).
    private static func sqlList(_ text: Substring?) -> Set<String> {
        Set(String(text ?? "").lowercased().split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        })
    }

    private typealias TableGrant = (operations: Set<String>, roles: Set<String>)

    /// Every `GRANT <ops> ON TABLE public.<relation> TO <roles>` in the migration, keyed by relation.
    private static func tableGrants(in sql: String) throws -> [String: [TableGrant]] {
        let regex = try Regex(#"grant\s+([a-z,\s]+?)\s+on\s+table\s+(?:public\.)?([a-z_]+)\s+to\s+([a-z_,\s]+?)\s*;"#)
            .ignoresCase()
            .anchorsMatchLineEndings()
        var grants: [String: [TableGrant]] = [:]
        for match in sql.matches(of: regex) {
            let relation = String(match.output[2].substring ?? "").lowercased()
            grants[relation, default: []].append((
                operations: sqlList(match.output[1].substring),
                roles: sqlList(match.output[3].substring)
            ))
        }
        return grants
    }

    /// Relations whose default privileges are dropped for every API role before anything is granted back.
    private static func relationsWithDefaultsRevoked(in sql: String) throws -> Set<String> {
        let regex = try Regex(#"revoke\s+all\s+on\s+table\s+(?:public\.)?([a-z_]+)\s+from\s+([a-z_,\s]+?)\s*;"#)
            .ignoresCase()
            .anchorsMatchLineEndings()
        var relations: Set<String> = []
        for match in sql.matches(of: regex) {
            if sqlList(match.output[2].substring).isSuperset(of: ["public", "anon", "authenticated"]) {
                relations.insert(String(match.output[1].substring ?? "").lowercased())
            }
        }
        return relations
    }

    /// Operations each table's policies are written for (`for all` counts as every operation).
    private static func policyOperations(in sql: String) throws -> [String: Set<String>] {
        let regex = try Regex(#"create\s+policy\s+"[^"]*"\s+on\s+(?:public\.)?([a-z_]+)\s+for\s+(select|insert|update|delete|all)\b"#)
            .ignoresCase()
            .anchorsMatchLineEndings()
        var operations: [String: Set<String>] = [:]
        for match in sql.matches(of: regex) {
            let table = String(match.output[1].substring ?? "").lowercased()
            let command = String(match.output[2].substring ?? "").lowercased()
            operations[table, default: []].formUnion(command == "all" ? Self.rowOperations : [command])
        }
        return operations
    }

    private static let rowOperations: Set<String> = ["select", "insert", "update", "delete"]

    @Test("No privileged credential names appear in the migration")
    func noPrivilegedCredentials() throws {
        let sql = try Self.loadSQL().lowercased()
        // Assembled at runtime so the forbidden literals never appear in source either.
        let forbidden = [["service", "role"].joined(separator: "_"), ["sb", "secret", ""].joined(separator: "_")]
        for literal in forbidden {
            #expect(!sql.contains(literal), "Found forbidden literal \(literal)")
        }
    }

    @Test("CHECK constraints mirror InItCore enum raw values")
    func enumValuesMirrored() throws {
        let sql = try Self.loadSQL()
        var expected: [String] = []
        expected += GoalCategory.allCases.map(\.rawValue)
        expected += GoalVisibility.allCases.map(\.rawValue)
        expected += CircleVisibility.allCases.map(\.rawValue)
        expected += EvidenceClassification.allCases.map(\.rawValue)
        expected += TrackingPreference.allCases.map(\.rawValue)
        // Enums with associated values are not CaseIterable; their case names are listed by hand.
        expected += ["count", "duration", "quantity", "completion"] // GoalMetric
        expected += ["daily", "weekly", "monthly", "total"] // GoalCadence
        expected += ["manual", "timer", "healthKit", "motion", "location", "integration"] // ProgressSource

        for value in expected {
            let literal = "'\(Self.snakeCase(value))'"
            #expect(sql.contains(literal), "SQL is missing enum literal \(literal)")
        }
    }

    @Test("A goal period is completed at most once, insert-only, by the goal's owner")
    func periodCompletionsAreUniqueAndOwnerOnly() throws {
        let sql = try Self.loadSQL()
        #expect(sql.contains("constraint goal_period_completions_pkey primary key (goal_id, period_key)"))
        #expect(!sql.contains("on public.goal_period_completions for update"), "a completion is never rewritten")
        #expect(!sql.contains("on public.goal_period_completions for delete"))
        #expect(sql.contains("grant select, insert on table public.goal_period_completions to authenticated;"))
        #expect(sql.contains("where g.id = goal_period_completions.goal_id and g.owner_id = (select auth.uid())"))
        // The period keys the app writes match the format the table accepts.
        let regex = try Regex(#"^(d:\d{4}-\d{2}-\d{2}|w:\d{4}-\d{2}-\d{2}|m:\d{4}-\d{2}|whole)$"#)
        for key in ["d:2026-12-01", "w:2026-11-29", "m:2026-12", "whole"] {
            #expect(key.wholeMatch(of: regex) != nil, "\(key)")
        }
    }

    @Test("Presence is per device, four statuses only, and visible only through the friends function")
    func presenceDevices() throws {
        let sql = try Self.loadSQL()
        #expect(sql.contains("constraint friend_presence_devices_pkey primary key (user_id, device_id)"))
        #expect(sql.contains("status text not null check (status in ('online', 'away', 'focusing', 'offline'))"))
        #expect(sql.contains("grant select on table public.friend_presence_devices to authenticated;"))
        #expect(!sql.contains("on public.friend_presence_devices for insert"), "devices are written only through publish_device_presence")
        #expect(sql.contains("revoke execute on function public.publish_device_presence(text, text) from public, anon, authenticated;"))
    }

    @Test("Goals and circles default to private visibility")
    func privateByDefault() throws {
        let sql = try Self.loadSQL()
        let defaults = try Self.captures(#"visibility\s+text\s+not\s+null\s+default\s+'([a-z_]+)'"#, in: sql)
        #expect(defaults.count == 2)
        #expect(defaults.allSatisfy { $0 == "private" })
    }

    /// docs/SECURITY.md: "Profiles expose only handle, display name, bio and media the user uploaded."
    @Test("public_profiles view exposes only the documented public surface")
    func publicProfilesSurface() throws {
        let sql = try Self.loadSQL()
        let regex = try Regex(#"create\s+view\s+public\.public_profiles\s+as\s+select(.*?)\s+from\s+public\.profiles"#)
            .ignoresCase()
            .dotMatchesNewlines()
        let selectList = try #require(sql.firstMatch(of: regex)?.output[1].substring.map(String.init))
        let columns = Set(
            selectList
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .map { $0.hasPrefix("p.") ? String($0.dropFirst(2)) : $0 }
        )
        #expect(columns == ["id", "handle", "display_name", "bio", "avatar_url", "banner_url"])
    }

    /// The view reads `profiles` with its owner's privileges, so any write privilege on it would
    /// bypass the ownership policies. It must be SELECT-only for `authenticated` and nothing for anon.
    @Test("public_profiles view is read-only for every API role")
    func publicProfilesViewIsReadOnly() throws {
        let sql = try Self.loadSQL()
        #expect(try Self.relationsWithDefaultsRevoked(in: sql).contains("public_profiles"))
        let grants = try #require(Self.tableGrants(in: sql)["public_profiles"])
        #expect(!grants.isEmpty)
        for grant in grants {
            #expect(grant.operations == ["select"], "public_profiles must be SELECT-only, got \(grant.operations)")
            #expect(grant.roles == ["authenticated"], "public_profiles is for signed-in users only, got \(grant.roles)")
        }
    }

    /// Table privileges sit below RLS: default `GRANT ALL` is revoked everywhere and `authenticated`
    /// receives exactly the row operations its policies cover. TRUNCATE / REFERENCES / TRIGGER are
    /// never granted, and anon receives nothing.
    @Test("Every table has explicit least-privilege grants matching its policies")
    func tableGrantsMatchPolicies() throws {
        let sql = try Self.loadSQL()
        let tables = try Self.createdTables(in: sql)
        let revoked = try Self.relationsWithDefaultsRevoked(in: sql)
        let grants = try Self.tableGrants(in: sql)
        let policyOperations = try Self.policyOperations(in: sql)

        #expect(tables.isSubset(of: revoked), "Default privileges not revoked on: \(tables.subtracting(revoked))")
        for table in tables.sorted() {
            let tableGrants = try #require(grants[table], "No explicit grant for \(table)")
            var granted: Set<String> = []
            for grant in tableGrants {
                #expect(grant.roles == ["authenticated"], "\(table) granted to unexpected roles \(grant.roles)")
                #expect(grant.operations.isSubset(of: Self.rowOperations), "\(table) grants non-row privilege \(grant.operations)")
                granted.formUnion(grant.operations)
            }
            let expected = try #require(policyOperations[table], "No policies for \(table)")
            #expect(granted == expected, "\(table): granted \(granted.sorted()) but policies cover \(expected.sorted())")
        }
    }

    @Test("Other users never read the profiles table directly")
    func profilesTableIsOwnerOnly() throws {
        let sql = try Self.loadSQL()
        let selectPolicies = try Self.captures(
            #"create\s+policy\s+"[^"]*"\s+on\s+public\.profiles\s+for\s+select[^;]*using\s*\(([^;]*)\)\s*;"#,
            in: sql
        )
        #expect(!selectPolicies.isEmpty)
        for policy in selectPolicies {
            #expect(policy.contains("auth.uid()"), "profiles select policy is not owner-scoped: \(policy)")
            #expect(!policy.contains("true"), "profiles select policy must not be unconditional: \(policy)")
        }
    }

    /// Task rule: circle_members insert only via the owner or an approved request.
    @Test("Circle admission: approved requests and definer functions only; the owner re-roles (0042)")
    func circleAdmissionRule() throws {
        let sql = try Self.loadSQL()
        let writePolicies = try Self.captures(
            #"create\s+policy\s+"[^"]*"\s+on\s+public\.circle_members\s+for\s+(?:insert|update)([^;]*);"#,
            in: sql
        )
        #expect(writePolicies.count == 2, "Expected one insert and one update policy on circle_members")
        for policy in writePolicies {
            #expect(policy.contains("is_circle_owner(circle_id)"), "Owner is not the admitting authority: \(policy)")
            #expect(!policy.contains("is_circle_admin"), "Admins must not admit or re-role members: \(policy)")
            #expect(!policy.contains("visibility"), "No visibility-based self-service join: \(policy)")
            #expect(policy.contains("role <> 'owner'"), "Owner row must be untouchable: \(policy)")
        }
        let insertPolicy = try #require(writePolicies.first)
        #expect(insertPolicy.contains("r.status = 'approved'"))
        // 0042 (friends beta): the owner may no longer insert a row for someone else. Through the API a person
        // inserts only their own row, as a member, holding an approved request; every other admission goes through
        // the definer functions (invite code, public join, request approval).
        let tightened = try Self.captures(
            #"alter\s+policy\s+"circle_members: self-join with approved request"\s+on\s+public\.circle_members\s+with\s+check\s*\(([^;]*)\)\s*;"#,
            in: sql
        )
        let check = try #require(tightened.last, "0042 must tighten the circle_members insert policy")
        #expect(check.contains("user_id = (select auth.uid())"))
        #expect(check.contains("role = 'member'"))
        #expect(check.contains("r.status = 'approved'"))
        #expect(!check.contains("is_circle_owner"), "An owner must not add other people directly")
        // Approvals are consumed on join and cleared when the membership ends.
        #expect(sql.contains("after insert on public.circle_members"))
        #expect(sql.contains("after delete on public.circle_members"))
    }

    @Test("Sign-up trigger truncates untrusted metadata names to the display_name limit")
    func signupTriggerTruncatesNames() throws {
        let sql = try Self.loadSQL()
        let limit = try #require(Self.captures(
            #"char_length\(display_name\)\s+between\s+1\s+and\s+([0-9]+)"#,
            in: sql
        ).first)
        #expect(sql.contains("left(btrim(new.raw_user_meta_data ->> 'display_name'), \(limit))"))
        #expect(sql.contains("left(btrim(new.raw_user_meta_data ->> 'full_name'), \(limit))"))
    }

    @Test("Evidence is metadata only: no weighting column")
    func evidenceNeverDiscountsProgress() throws {
        let sql = try Self.loadSQL()
        #expect(sql.contains("'self_reported'"))
        let weightColumns = try Self.captures(
            #"^\s*([a-z_]*weight[a-z_]*)\s+(?:double\s+precision|numeric|real|integer|smallint|bigint)"#,
            in: sql
        )
        #expect(weightColumns.isEmpty, "Unexpected weighting column(s): \(weightColumns)")
    }

    // MARK: Pea-pod redesign (0003)

    private static func podMigration() throws -> String {
        try String(
            contentsOf: migrationURL.deletingLastPathComponent().appending(path: "0003_pea_pod_redesign.sql"),
            encoding: .utf8
        )
    }

    /// The SQL without `--` comments, lower-cased, so prose about what is *not* done can't match.
    private static func statements(_ sql: String) -> String {
        sql.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in line.range(of: "--").map { String(line[..<$0.lowerBound]) } ?? String(line) }
            .joined(separator: "\n")
            .lowercased()
    }

    @Test("The pod migration is additive: nothing existing is dropped, rewritten or emptied")
    func podMigrationIsAdditive() throws {
        let sql = try Self.statements(Self.podMigration())
        for forbidden in [
            "drop ", "truncate", "delete from", "update public.", "alter column", "rename ", "disable row level security",
            "create view", "create or replace view", "force row level security",
        ] {
            #expect(!sql.contains(forbidden), "0003 must stay additive but contains '\(forbidden)'")
        }
        // Every column it adds is nullable or has a default, so existing rows stay valid.
        let added = try Self.captures(#"add\s+column\s+if\s+not\s+exists\s+([a-z_]+)"#, in: sql)
        #expect(Set(added) == ["milo_appearance", "shows_milo_to_others", "pod_style_id", "pod_decoration_id"])
        let required = try Self.captures(#"add\s+column\s+if\s+not\s+exists\s+([a-z_]+)\s+[a-z]+\s+not\s+null(?!\s+default)"#, in: sql)
        #expect(required.isEmpty, "a new NOT NULL column needs a default: \(required)")
    }

    @Test("A Milo lives on its owner's profile and never joins the public profile surface")
    func miloIsNotPublic() throws {
        let sql = try Self.loadSQL()
        #expect(sql.contains("add column if not exists milo_appearance jsonb"))
        // The column default and the domain default agree: shown unless the person turns it off.
        #expect(sql.contains("add column if not exists shows_milo_to_others boolean not null default true"))
        #expect(UserProfile(handle: "sam", displayName: "Sam").sharesMilo)
        // Check every version of the public projection, including policy-only revisions.
        let views = try Self.captures(#"create\s+(?:or\s+replace\s+)?view\s+public\.([a-z_]+)"#, in: sql)
        #expect(Set(views) == ["public_profiles"])
        let projections = try Self.captures(
            #"view\s+public\.public_profiles\s+as\s+select\s+([^;]+?)\s+from\s+public\.profiles"#,
            in: sql
        )
        #expect(projections.count == views.count)
        // Since 0024 the projection also carries the worn frame and banner, only through the guard that checks the viewer
        // is authorised, the item is still owned and it is not a private health-derived one (supabase/tests/profile_cosmetics.sql).
        let base = "p.id, p.handle, p.display_name, p.bio, p.avatar_url, p.banner_url"
        let guarded = base + ", init_authorization.visible_cosmetic(p.id, p.equipped_frame_id) as equipped_frame_id"
            + ", init_authorization.visible_cosmetic(p.id, p.equipped_banner_id) as equipped_banner_id"
        // Since 0035 the banner photo is only for the owner and accepted friends (ADR 0041); nothing else changes.
        let friendsBanner = "p.id, p.handle, p.display_name, p.bio, p.avatar_url, case when p.id = (select auth.uid())"
            + " or init_authorization.is_accepted_friend(p.id) then p.banner_url end as banner_url"
            + ", init_authorization.visible_cosmetic(p.id, p.equipped_frame_id) as equipped_frame_id"
            + ", init_authorization.visible_cosmetic(p.id, p.equipped_banner_id) as equipped_banner_id"
        for projection in projections {
            let normalized = projection.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            #expect(
                normalized == base || normalized == guarded || normalized == friendsBanner,
                "unexpected public projection: \(normalized)"
            )
        }
        #expect(projections.last.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") } == friendsBanner)
        // A stored look is bounded, so a profile row can't be used to park arbitrary data.
        #expect(sql.contains("octet_length(milo_appearance::text) <= 2048"))
        let encoded = try JSONEncoder().encode(MiloAppearance(
            colorID: String(repeating: "x", count: 32), outfitID: String(repeating: "x", count: 32),
            accessoryID: String(repeating: "x", count: 32), hatID: String(repeating: "x", count: 32),
            expressionID: String(repeating: "x", count: 32), shoesID: String(repeating: "x", count: 32),
            backgroundID: String(repeating: "x", count: 32), decorationID: String(repeating: "x", count: 32)
        ))
        #expect(encoded.count < 2048, "a real look fits comfortably inside the limit")
    }

    @Test("Blocks are private to the person who made them, and the lookup is not callable by clients")
    func blocksArePrivate() throws {
        let sql = try Self.loadSQL()
        #expect(try Self.createdTables(in: sql).contains("user_blocks"))
        #expect(try Self.policyOperations(in: sql)["user_blocks"] == ["select", "insert", "delete"], "a block is never edited")
        let conditions = try Self.captures(
            #"create\s+policy\s+"[^"]*"\s+on\s+public\.user_blocks\s+for\s+[a-z]+\s+to\s+authenticated\s+(?:using|with\s+check)\s*\(([^;]*)\)\s*;"#,
            in: sql
        )
        #expect(conditions.count == 3)
        for condition in conditions {
            #expect(condition.contains("blocker_id = (select auth.uid())"), "not scoped to the blocker: \(condition)")
            #expect(!condition.contains("blocked_id"), "the blocked person must never be able to read a block: \(condition)")
        }
        #expect(sql.contains("constraint user_blocks_not_self check (blocker_id <> blocked_id)"))
        // Asked directly, the lookup would tell someone they had been blocked.
        #expect(sql.contains("revoke execute on function public.is_blocked_with(uuid) from public, anon, authenticated;"))
        let callable = try Self.captures(#"grant\s+execute\s+on\s+function\s+public\.([a-z_]+)\("#, in: sql)
        #expect(!callable.contains("is_blocked_with"))
    }

    @Test("circle_pod migration declares its projection, predicates, seat cap and grants")
    func circlePodRules() throws {
        let sql = try Self.loadSQL()
        let regex = try Regex(#"create\s+or\s+replace\s+function\s+public\.circle_pod\((.*?)\$\$(.*?)\$\$"#)
            .ignoresCase()
            .dotMatchesNewlines()
        let match = try #require(sql.firstMatch(of: regex))
        let signature = try #require(match.output[1].substring.map { $0.lowercased() })
        let body = try #require(match.output[2].substring.map { $0.lowercased() })

        #expect(body.contains("and public.is_circle_member(target_circle_id)"), "someone outside the circle gets no rows")
        #expect(body.contains("not public.is_blocked_with(m.user_id)"), "a block in either direction removes the row")
        #expect(body.contains("p.shows_milo_to_others then p.milo_appearance"), "a hidden Milo is never returned")
        #expect(body.contains("limit least(greatest(coalesce(max_seats, \(PodRoster.loadLimit)), 1), \(PodRoster.loadLimit))"))
        #expect(signature.contains("default \(PodRoster.loadLimit)"), "the server's cap is the app's cap")
        // It hands back a name and a look, nothing else from the owner-only profile row.
        for column in ["handle", "bio", "avatar_url", "banner_url", "theme_id"] {
            #expect(!body.contains("p.\(column)"), "circle_pod must not return \(column)")
        }
        #expect(signature.contains("security definer") && signature.contains("set search_path = ''"))
        #expect(sql.contains("revoke execute on function public.circle_pod(uuid, integer) from public, anon;"))
        #expect(sql.contains("grant execute on function public.circle_pod(uuid, integer) to authenticated;"))
    }

    @Test("A circle's pod look is a short lowercase id, like the ones the app ships")
    func podLookColumns() throws {
        let sql = try Self.loadSQL()
        #expect(sql.contains("pod_style_id is null or pod_style_id ~ '^[a-z0-9_]{1,32}$'"))
        #expect(sql.contains("pod_decoration_id is null or pod_decoration_id ~ '^[a-z0-9_]{1,32}$'"))
        // Both are optional in the domain too: a circle that never chose follows its theme.
        let circle = Circle(name: "Sunday Long Runs", ownerID: UserID())
        #expect(circle.podStyleID == nil && circle.podDecorationID == nil)
    }

    // MARK: Group commitments (0016)

    private static func groupCommitmentsSQL() throws -> String {
        try String(contentsOf: migrationURL.deletingLastPathComponent().appending(path: "0016_group_commitments.sql"), encoding: .utf8)
    }

    @Test("0016 source classes are exactly the app's TrackingRegistry")
    func sourceClassesMatchRegistry() throws {
        let sql = try Self.groupCommitmentsSQL()
        let rows = try Self.captures(#"\(\s*'([a-z.\-]+)',\s*'(personal_only|collective_only|competitive_eligible)'\)"#, in: sql)
        // captures() returns the first group only; read the pairs directly.
        let regex = try Regex(#"\(\s*'([a-z.\-]+)',\s*'(personal_only|collective_only|competitive_eligible)'\)"#)
        var seeded: [String: String] = [:]
        for match in sql.matches(of: regex) {
            if let source = match.output[1].substring, let sharing = match.output[2].substring {
                seeded[String(source)] = String(sharing)
            }
        }
        #expect(!rows.isEmpty && seeded.count == 14)
        let known: [TrackingSourceID] = [
            .healthSteps, .healthWorkouts, .healthWorkoutMinutes, .healthDistance, .healthSleep, .healthActiveEnergy,
            .healthExerciseMinutes,
            .healthFlightsClimbed, .healthStandHours, .healthCyclingDistance, .healthSwimmingDistance, .healthMindfulMinutes,
            .gymAttendance,
            .focusTimer,
        ]
        #expect(Set(seeded.keys) == Set(known.map(\.rawValue)))
        for source in known {
            let expected: String = switch TrackingRegistry.sharing(of: source) {
            case .personalOnly: "personal_only"
            case .collectiveOnly: "collective_only"
            case .competitiveEligible: "competitive_eligible"
            }
            #expect(
                seeded[source.rawValue] == expected,
                "\(source.rawValue) is \(seeded[source.rawValue] ?? "missing"), the app says \(expected)"
            )
        }
        // Per-kind workouts are rankable in the app and in SQL.
        for category in WorkoutCategory.allCases {
            #expect(TrackingRegistry.sharing(of: .healthWorkouts(of: category)) == .competitiveEligible)
        }
        #expect(sql.contains("source like 'healthkit.workouts.%'"))
    }

    @Test("0016 enumerations match the Swift raw values")
    func groupCommitmentEnumerations() throws {
        let sql = try Self.groupCommitmentsSQL()
        for kind in CircleActivityKind.allCases {
            #expect(sql.contains("'\(Self.snakeCase(kind.rawValue))'"), "event kind \(kind.rawValue)")
        }
        for reaction in ReactionKind.allCases {
            #expect(sql.contains("'\(reaction.rawValue)'"), "reaction \(reaction.rawValue)")
        }
        for preset in EncouragementPreset.allCases {
            #expect(sql.contains("'\(Self.snakeCase(preset.rawValue))'"), "preset \(preset.rawValue)")
        }
        for level in NotificationLevel.allCases {
            #expect(sql.contains("'\(Self.snakeCase(level.rawValue))'"), "level \(level.rawValue)")
        }
        for state in ParticipationState.allCases where state != .invited {
            #expect(sql.contains("'\(state.rawValue)'"), "state \(state.rawValue)")
        }
        for tag in SensitiveMetricTag.allCases {
            #expect(sql.contains("'\(Self.snakeCase(tag.rawValue))'"), "sensitive tag \(tag.rawValue)")
        }
        for period in TargetPeriod.allCases {
            #expect(sql.contains("'\(period.rawValue)'"))
        }
        #expect(sql.contains("'completion_only'") && sql.contains("'amount'"))
        // The mode names the list function hands back are the app's.
        for mode in CommitmentMode.allCases {
            #expect(sql.contains("'\(mode.rawValue)'"), "mode \(mode.rawValue)")
        }
        #expect(CircleActivityEvent.milestonePercents == [25, 50, 75, 100])
        #expect(sql.contains("milestone_percent in (25, 50, 75, 100)"))
        #expect(sql.contains("kind <> 'competitive' or") || sql
            .contains("new.kind = 'competitive' and new.metric_sharing <> 'competitive_eligible'"))
    }

    @Test("0016: the feed table has no column that could hold a measurement or health value")
    func eventsHaveNoSensitiveColumns() throws {
        let sql = try Self.groupCommitmentsSQL()
        let regex = try Regex(#"create table public\.circle_activity_events \((.*?)\n\);"#).dotMatchesNewlines()
        let body = try #require(sql.firstMatch(of: regex)?.output[1].substring.map { String($0).lowercased() })
        for word in ["value", "amount", "steps", "weight", "calorie", "sleep", "heart_rate", "health", "measure"] {
            #expect(!body.contains(word), "circle_activity_events must not have a \(word) column")
        }
        let contributions = try #require(try sql
            .firstMatch(of: Regex(#"create table public\.commitment_contributions \((.*?)\n\);"#).dotMatchesNewlines())?.output[1]
            .substring)
        #expect(!contributions.contains("sample") && !contributions.contains("raw"), "contributions are derived summaries, not samples")
    }

    @Test("0016: every function is closed to public and anonymous roles and opened to signed-in people")
    func groupCommitmentFunctionGrants() throws {
        let sql = try Self.groupCommitmentsSQL()
        let created = try Self.captures(#"create (?:or replace )?function public\.([a-z_]+)\("#, in: sql)
        let api = created.filter { $0 != "group_challenges_guard" }
        #expect(api.count >= 25)
        for name in Set(api) {
            #expect(sql.contains("revoke execute on function public.\(name)("), "\(name) must revoke from public/anon")
            #expect(sql.contains("grant execute on function public.\(name)("), "\(name) must be granted to authenticated")
        }
        #expect(sql.contains("revoke execute on function public.group_challenges_guard() from public, anon, authenticated;"))
        // Every function acts as the caller and fixes its search path.
        let definers = try Self.captures(#"(security definer set search_path = '')"#, in: sql)
        #expect(definers.count >= api.count)
        #expect(!sql.lowercased().contains("service_role"))
    }

    @Test("0016: ranking is refused in the database, not just in the app")
    func rankingRefusedServerSide() throws {
        let sql = try Self.groupCommitmentsSQL()
        #expect(sql.contains("new.kind = 'competitive' and new.metric_sharing <> 'competitive_eligible'"))
        #expect(sql.contains("mode_kind = 'competitive' and class <> 'competitive_eligible'"))
        #expect(sql.contains("room.metric_sharing = 'personal_only' and day_value <> 0"), "a number for a personal-only metric is refused")
        #expect(
            sql.contains("room.kind = 'competitive' and not member.competitive_consent"),
            "only consenting members contribute to a ranking"
        )
        #expect(sql.contains("array['finance', 'habit_reduction', 'wellness', 'recovery', 'sleep']"))
        for category in GoalCategory.allCases where category.isSensitiveByDefault {
            #expect(sql.contains("'\(Self.snakeCase(category.rawValue))'"), "sensitive category \(category.rawValue)")
        }
    }

    @Test("Achievements: tables, policies and CHECKs mirror the domain, writes only through functions")
    func achievementSchema() throws {
        let sql = try Self.loadSQL()
        let tables = try Self.createdTables(in: sql)
        let protected = try Self.rlsEnabledTables(in: sql)
        let policies = try Self.policyTables(in: sql)
        for table in ["achievement_definitions", "user_achievements", "achievement_progress", "achievement_events"] {
            #expect(tables.contains(table), "\(table) exists")
            #expect(protected.contains(table), "\(table) has row level security")
            #expect(policies.contains(table), "\(table) has a policy")
        }
        // The CHECK constraints name exactly the domain's categories, rarities and visibilities.
        func quoted(_ values: [String]) -> String {
            values.map { "'\($0)'" }.joined(separator: ", ")
        }
        #expect(sql.contains("category in\n    (\(quoted(AchievementCategory.allCases.map(\.rawValue))))"))
        #expect(sql.contains("rarity in (\(quoted(AchievementRarity.allCases.map(\.rawValue))))"))
        #expect(sql.contains("visibility in (\(quoted(AchievementVisibility.allCases.map(\.rawValue))))"))
        // Writes go through SECURITY DEFINER functions that act as auth.uid(); API roles may only call them.
        for function in ["submit_achievement_unlock", "record_achievement_events", "report_achievement_progress", "list_my_achievements"] {
            #expect(sql.contains("function public.\(function)("), "\(function) is declared")
        }
        #expect(sql
            .contains(
                "revoke execute on function public.submit_achievement_unlock(text, text, timestamptz, text, integer) from public, anon;"
            ))
        // The idempotency key is the achievement's own id, so a replay can only ever be the same unlock.
        #expect(sql.contains("check (idempotency_key = 'unlock:' || achievement_id)"))
        let unlock = AchievementUnlock(achievementID: .firstGoal, unlockedAt: Date(), definitionVersion: 1, visibility: .friends)
        #expect(unlock.idempotencyKey == "unlock:first-goal")
    }

    @Test("Rewards: tables and policies exist, the only write is a checking function, and the catalog mirrors the domain")
    func rewardSchema() throws {
        let sql = try Self.loadSQL()
        let tables = try Self.createdTables(in: sql)
        let protected = try Self.rlsEnabledTables(in: sql)
        let policies = try Self.policyTables(in: sql)
        for table in ["reward_definitions", "cosmetic_inventory", "reward_grants"] {
            #expect(tables.contains(table), "\(table) exists")
            #expect(protected.contains(table), "\(table) has row level security")
            #expect(policies.contains(table), "\(table) has a policy")
        }
        func quoted(_ values: [String]) -> String {
            values.map { "'\($0)'" }.joined(separator: ", ")
        }
        #expect(sql.contains("rarity in (\(quoted(AchievementRarity.allCases.map(\.rawValue))))"))
        for kind in RewardCatalog.standard.definitions.map(\.kind.slotName) {
            #expect(sql.contains("'\(kind)'"), "reward kind \(kind) is allowed by the CHECK")
        }
        #expect(sql.contains("function public.claim_reward(reward text, grant_key text)"))
        #expect(sql.contains("function public.list_my_rewards()"))
        // A grant key is exactly what the domain builds, so the client and the server agree on it.
        let reward = try #require(RewardCatalog.standard.definition("hat:crown"))
        #expect(reward.grantKey() == "grant:hat:crown:achievement:first-commitment")
        #expect(sql.contains("grant_key = 'grant:' || cosmetic_ref || ':' || source_type || ':' || source_ref"))
    }

    // MARK: 0019 authorization hardening

    private static func hardeningSQL() throws -> String {
        let url = migrationURL.deletingLastPathComponent().appending(path: "0019_authorization_hardening.sql")
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test("0019: every function is SECURITY DEFINER with an empty search_path, and nothing is granted to PUBLIC or anon")
    func hardeningFunctionsAreLocked() throws {
        let sql = try Self.hardeningSQL()
        let starts = try sql.matches(of: Regex(#"(?m)^create (?:or replace )?function "#)).map(\.range.lowerBound)
        #expect(starts.count >= 20, "expected the hardening functions, found \(starts.count)")
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : sql.endIndex
            let block = String(sql[start ..< end])
            let name = block.prefix(90).split(separator: "\n").first.map(String.init) ?? ""
            #expect(block.contains("set search_path = ''"), "\(name) must pin search_path")
            if block.contains("security definer") == false {
                // The only function that is not a definer is the pure JSON helper.
                #expect(name.contains("close_open_pauses"), "\(name) is neither a definer nor the pure helper")
            }
        }
        let grantsToOpenRoles = try Regex(#"grant\s[^;]*\sto\s+[^;]*\b(public|anon)\b"#).ignoresCase()
        #expect(sql.firstMatch(of: grantsToOpenRoles) == nil, "nothing is granted to PUBLIC or anon")
        #expect(!sql.lowercased().contains("grant all"))
    }

    @Test("0019: new helpers are not callable by API roles, and the trigger function is private")
    func hardeningHelpersAreRevoked() throws {
        let sql = try Self.hardeningSQL()
        for signature in [
            "init_authorization.local_today(text)",
            "init_authorization.close_open_pauses(jsonb, date)",
            "init_authorization.challenge_finished_with_others(uuid, uuid, boolean)",
            "public.delete_personal_circle_events()",
        ] {
            #expect(sql.contains("revoke execute on function \(signature) from public, anon, authenticated;"), "\(signature) is revoked")
        }
    }

    @Test("0019: hidden names use a random alias, members are not readable directly, standings refuse commitments")
    func hardeningMembershipPrivacy() throws {
        let sql = try Self.hardeningSQL()
        #expect(sql.contains("add column alias uuid not null default gen_random_uuid()"))
        #expect(sql.contains("revoke select on table public.challenge_members from public, anon, authenticated;"))
        #expect(!sql.contains("md5("), "no reversible pseudonym")
        #expect(sql.contains("m.alias"))
        for name in [
            "group_challenge_standings", "list_commitment_participants", "list_commitment_contributions", "commitment_total",
            "record_commitment_contribution", "leave_group_challenge", "join_group_commitment", "remove_commitment_member",
            "create_group_commitment", "create_group_challenge", "submit_achievement_unlock", "record_achievement_events",
            "claim_reward", "publish_circle_activity", "react_to_event", "send_encouragement",
        ] {
            #expect(sql.contains("function public.\(name)("), "\(name) is replaced")
        }
        // Circle-wide visibility is for commitments only.
        #expect(sql.contains("c.start_day is not null"))
        #expect(sql.contains("m.state in ('joined', 'paused') and m.left_at is null"))
    }

    @Test("0019: rewards, achievements, feed and caps carry their guards")
    func hardeningGuards() throws {
        let sql = try Self.hardeningSQL()
        #expect(sql.contains("get diagnostics inserted = row_count"))
        #expect(sql.contains("def.window_start"))
        #expect(sql.contains("count(distinct k.user_id) from public.challenge_contributions k where k.challenge_id = g.id) >= 2"))
        #expect(sql.contains("starts < now() - interval '5 minutes'"))
        #expect(sql.contains("or metric_source is null"))
        #expect(sql.contains("before delete on public.profiles"))
        #expect(sql.components(separatedBy: "pg_advisory_xact_lock(hashtext(me::text))").count - 1 >= 3)
        #expect(sql.contains("circle_activity_events_personal_key"))
        #expect(sql.contains("publisher_id"))
        #expect(sql.contains("rank_me <= rank_target"))
    }

    private static func deletionSQL() throws -> String {
        try String(contentsOf: migrationURL.deletingLastPathComponent().appending(path: "0025_account_deletion.sql"), encoding: .utf8)
    }

    @Test("0025: delete_my_account is bound to the caller, pinned, closed to public and anon, open to signed-in people")
    func accountDeletionFunction() throws {
        let sql = try Self.deletionSQL()
        let lower = sql.lowercased()
        let definition = try #require(lower.range(of: "create or replace function public.delete_my_account()"))
        let body = String(lower[definition.lowerBound...])
        #expect(body.contains("returns boolean"))
        #expect(body.contains("security definer"))
        #expect(body.contains("set search_path = ''"))
        // No parameters: nobody can name another person. The identity is the JWT's.
        #expect(body.contains("me uuid := (select auth.uid())"))
        #expect(body.contains("if me is null then"))
        #expect(body.contains("raise exception 'not authenticated'"))
        #expect(body.contains("delete from auth.users where id = me"))
        #expect(body.contains("revoke execute on function public.delete_my_account() from public, anon;"))
        #expect(body.contains("grant execute on function public.delete_my_account() to authenticated;"))
        #expect(!lower.contains("grant execute on function public.delete_my_account() to public"))
        #expect(!lower.contains("to anon"))
        #expect(!lower.contains("service_role"))
    }

    @Test("0025: every helper is a pinned definer closed to every API role, and the queue has no API access")
    func accountDeletionHelpers() throws {
        let sql = try Self.deletionSQL()
        let lower = sql.lowercased()
        let helpers = try Self.captures(#"create or replace function (init_account_deletion\.[a-z_]+)\("#, in: sql)
        #expect(Set(helpers) == ["init_account_deletion.prepare", "init_account_deletion.before_user_delete"])
        for name in helpers {
            #expect(lower.contains("revoke execute on function \(name)("), "\(name) must be closed to API roles")
        }
        #expect(lower.components(separatedBy: "security definer").count - 1 >= 3)
        #expect(lower.components(separatedBy: "set search_path = ''").count - 1 >= 3)
        #expect(lower.contains("revoke all on schema init_account_deletion from public, anon, authenticated;"))
        #expect(lower.contains("revoke all on init_account_deletion.storage_cleanup_queue from public, anon, authenticated;"))
        #expect(lower.contains("alter table init_account_deletion.storage_cleanup_queue enable row level security;"))
        #expect(lower.contains("before delete on auth.users"))
    }

    @Test("0025: an owner or creator can no longer cascade into other people's circle or commitment")
    func accountDeletionForeignKeys() throws {
        let lower = try Self.deletionSQL().lowercased()
        #expect(lower.contains("circles_owner_id_fkey foreign key (owner_id) references auth.users (id) on delete restrict"))
        #expect(lower
            .contains("group_challenges_creator_id_fkey foreign key (creator_id) references public.profiles (id) on delete restrict"))
        // The handover happens first: owners by admin then tenure, creators by circle role then tenure.
        #expect(lower.contains("order by (m.role = 'admin') desc, m.created_at, m.user_id"))
        #expect(lower.contains("when 'owner' then 0 when 'admin' then 1 else 2 end"))
    }

    @Test("0025: a SQL test covers deletion, handover, anonymisation, sessions and authorization")
    func accountDeletionHasSQLTest() throws {
        let url = Self.migrationURL.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "tests/account_deletion.sql")
        let sql = try String(contentsOf: url, encoding: .utf8)
        for needle in [
            "FK scan", "column scan", "O1 should pass to the admin", "O3 should pass to the longest-standing member",
            "G1 should pass to the new circle owner", "G3 survived", "refresh tokens survived", "anon executed delete_my_account",
            "unauthenticated", "second call", "decided_by should be cleared", "carry no personal identifier",
        ] {
            #expect(sql.contains(needle), "the SQL test should check: \(needle)")
        }
    }

    @Test("0019: a SQL test reproduces each finding")
    func hardeningHasSQLTest() throws {
        let url = Self.migrationURL.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "tests/authorization_hardening.sql")
        let sql = try String(contentsOf: url, encoding: .utf8)
        for finding in ["H1", "H2a", "H2b", "M1", "M2", "M3", "M4", "M5", "M6", "L1", "L2", "L3", "L5", "L6", "L7"] {
            #expect(sql.contains("'\(finding) "), "the SQL test checks \(finding)")
        }
    }

    // MARK: 0021 group commitment invitations

    @Test("0021: creating is for circle members, ranking needs an admin, the circle is invited, and the functions are locked")
    func invitationsMigration() throws {
        let url = Self.migrationURL.deletingLastPathComponent().appending(path: "0021_group_commitment_invitations.sql")
        let sql = try String(contentsOf: url, encoding: .utf8)
        #expect(sql.contains("if not public.is_circle_member(commitment_circle) then return false; end if;"))
        #expect(sql.contains("if mode_kind = 'competitive' and not public.is_circle_admin(commitment_circle) then return false; end if;"))
        #expect(sql.contains("insert into public.challenge_invitations"))
        #expect(sql.contains("not init_authorization.is_blocked_with(m.user_id)"))
        #expect(sql.contains("ranking is refused for this metric"), "the ranking refusal is kept")
        #expect(sql.contains("interval '1 day'") && sql.contains(">= 5"), "a per-day cap on starting commitments")
        let starts = try sql.matches(of: Regex(#"(?m)^create (?:or replace )?function "#)).map(\.range.lowerBound)
        #expect(starts.count == 2)
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : sql.endIndex
            let block = String(sql[start ..< end])
            #expect(block.contains("security definer") && block.contains("set search_path = ''"))
        }
        let grantsToOpenRoles = try Regex(#"grant\s[^;]*\sto\s+[^;]*\b(public|anon)\b"#).ignoresCase()
        #expect(sql.firstMatch(of: grantsToOpenRoles) == nil)
        #expect(sql.contains("revoke execute on function public.list_my_commitment_invitations() from public, anon, authenticated;"))
        #expect(sql.contains("grant execute on function public.list_my_commitment_invitations() to authenticated;"))
    }

    // MARK: 0029 shared circles

    @Test("0029: codes are unambiguous and server-made, redeem is uniform and rate limited, nothing is open to public or anon")
    func sharedCircles() throws {
        let url = Self.migrationURL.deletingLastPathComponent().appending(path: "0029_shared_circles.sql")
        let sql = try String(contentsOf: url, encoding: .utf8)
        let lower = sql.lowercased()
        // The alphabet the schema accepts and the one the app uses for its own codes have no 0, O, 1 or I.
        #expect(sql.contains("[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{10}"))
        #expect(sql.contains("'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'"))
        #expect(Circle.makeInviteCode().allSatisfy { "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".contains($0) })
        #expect(lower.contains("raise exception 'rate_limited'") && lower.contains(">= 8"))
        // Every function is a pinned definer; grants never name public or anon.
        let starts = try sql.matches(of: Regex(#"(?m)^create (?:or replace )?function "#)).map(\.range.lowerBound)
        #expect(starts.count >= 20)
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : sql.endIndex
            let block = String(sql[start ..< end])
            let header = String(block.prefix(600))
            let isGuardTrigger = header.contains("guard_circle_shared_fields")
            #expect(block.contains("set search_path = ''"), "pinned search_path: \(header.prefix(80))")
            #expect(block.contains("security definer") || isGuardTrigger, "definer: \(header.prefix(80))")
        }
        let grantsToOpenRoles = try Regex(#"grant\s[^;]*\sto\s+[^;]*\b(public|anon)\b"#).ignoresCase()
        #expect(sql.firstMatch(of: grantsToOpenRoles) == nil)
        // The card type that discovery and detail return has no code column, and the code table has no write grant.
        let card = try #require(lower.range(of: "create type public.circle_card as ("))
        let cardBody = String(lower[card.upperBound...].prefix(while: { $0 != ";" }))
        #expect(!cardBody.contains("code") && !cardBody.contains("invite"))
        #expect(lower.contains("grant select on table public.circle_invites to authenticated;"))
        #expect(!lower.contains("on table public.circle_invites to authenticated;\ngrant insert"))
        // Admission goes through one trigger, and no new write policy was added to circle_members.
        #expect(lower.contains("create trigger circle_members_enforce_admission"))
        #expect(!lower.contains("create policy \"circle_members"))
    }

    @Test("0029: a SQL test covers each rule")
    func sharedCirclesHaveSQLTest() throws {
        let url = Self.migrationURL.deletingLastPathComponent().deletingLastPathComponent().appending(path: "tests/shared_circles.sql")
        let sql = try String(contentsOf: url, encoding: .utf8)
        for needle in [
            "creating a circle makes the creator its owner member", "a stranger cannot read the code", "redeeming again is a no-op",
            "an unknown code fails with null", "the code of a request-only circle fails exactly like an unknown one", "the limit held",
            "someone who blocked the owner cannot redeem", "approving admits the person", "the owner cannot leave without a transfer",
            "an admin cannot remove the owner", "the old code no longer works", "the ninth failed guess in ten minutes is refused",
            "a local circle is adopted under its own id", "deleting an owner hands the circle over",
            "discovery lists public and request-only circles only",
            "a person owns at most 50 circles", "SECURITY DEFINER with an empty search_path",
        ] {
            #expect(sql.contains(needle), "the SQL test should check: \(needle)")
        }
    }
}
