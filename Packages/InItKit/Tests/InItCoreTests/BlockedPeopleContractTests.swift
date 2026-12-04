import Foundation
import Testing

/// Contract between the app and migration 0033 (`my_blocked_people`).
@Suite("Supabase 0033 contract")
struct BlockedPeopleContractTests {
    private static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return url
    }

    private static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    @Test("The function lists only the caller's own blocks, four columns, closed to public and anon; the SQL test covers it")
    func function() throws {
        let sql = try Self.read("supabase/migrations/0033_blocked_people_names.sql")
        #expect(sql.contains("create function public.my_blocked_people()"))
        #expect(sql.contains("returns table (blocked_id uuid, handle text, display_name text, blocked_at timestamptz)"))
        #expect(sql.contains("security definer"))
        #expect(sql.contains("stable"))
        #expect(sql.contains("set search_path = ''"))
        #expect(sql.contains("b.blocker_id = (select auth.uid())"))
        #expect(sql.contains("(select auth.uid()) is not null"))
        #expect(!sql.contains("b.blocked_id = (select auth.uid())"), "never who blocked the caller")
        for column in ["avatar_url", "banner_url", "bio", "goals"] {
            #expect(!sql.contains("p.\(column)") && !sql.contains("public.\(column)"), "\(column) is not exposed")
        }
        #expect(sql.contains("revoke execute on function public.my_blocked_people() from public, anon;"))
        #expect(sql.contains("grant execute on function public.my_blocked_people() to authenticated;"))
        let test = try Self.read("supabase/tests/blocked_people_names.sql")
        #expect(test.contains("The function reveals who blocked the caller"))
        #expect(test.contains("An unauthenticated caller gets rows"))
        // The name is the one shown at block time, never one chosen later or one hidden by a block the other way.
        #expect(sql.contains("before insert on public.user_blocks"))
        #expect(sql.contains("new.blocked_handle := null;"))
        #expect(sql.contains("select b.blocked_id, b.blocked_handle, b.blocked_display_name, b.created_at"))
        #expect(test.contains("A rename after the block is visible to the blocker"))
        #expect(test.contains("Blocking back reveals the name of someone who blocked the caller"))
    }
}
