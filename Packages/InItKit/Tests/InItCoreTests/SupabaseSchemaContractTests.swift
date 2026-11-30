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
        "profiles", "goals", "progress_entries", "circles", "circle_members", "goal_circle_shares",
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
        try Set(captures(#"create\s+table\s+(?:if\s+not\s+exists\s+)?(?:public\.)?([a-z_]+)"#, in: sql))
    }

    private static func rlsEnabledTables(in sql: String) throws -> Set<String> {
        try Set(captures(
            #"alter\s+table\s+(?:only\s+)?(?:public\.)?([a-z_]+)\s+enable\s+row\s+level\s+security"#,
            in: sql
        ))
    }

    private static func policyTables(in sql: String) throws -> [String] {
        try captures(#"create\s+policy\s+"[^"]*"\s+on\s+(?:public\.)?([a-z_]+)"#, in: sql)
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
        expected += ["daily", "weekly", "total"] // GoalCadence
        expected += ["manual", "timer", "healthKit", "motion", "location", "integration"] // ProgressSource

        for value in expected {
            let literal = "'\(Self.snakeCase(value))'"
            #expect(sql.contains(literal), "SQL is missing enum literal \(literal)")
        }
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
    @Test("Circle admission is owner or approved request only")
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
}
