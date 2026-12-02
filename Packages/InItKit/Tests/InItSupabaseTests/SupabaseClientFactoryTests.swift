import Foundation
import InItConfiguration
import InItSupabase
import Testing

@Suite("Supabase client")
struct SupabaseClientFactoryTests {
    @Test("Client can be constructed from public configuration without network access")
    func construct() async throws {
        let config = try SupabaseConfiguration(url: #require(URL(string: "https://example.supabase.co")), anonKey: "sb_publishable_test")
        let client = SupabaseClientFactory.makeClient(config)
        // Construction must be side-effect free: no network, no crash, auth namespace available.
        let user = try? await client.auth.user()
        #expect(user == nil)
    }

    @Test("Auth repository reports signed out when no session is stored")
    func signedOut() async throws {
        let config = try SupabaseConfiguration(url: #require(URL(string: "https://example.supabase.co")), anonKey: "sb_publishable_test")
        let repo = SupabaseAuthRepository(client: SupabaseClientFactory.makeClient(config), configuration: config)
        let state = await repo.currentState()
        #expect(state == .signedOut)
    }
}
