import Foundation
import InItConfiguration
import Supabase

/// Builds the single shared Supabase client from public configuration.
///
/// The client only ever holds the anon/publishable key. Authorization is enforced by PostgreSQL
/// row-level security on the server; the key merely identifies the project.
public enum SupabaseClientFactory {
    public static func makeClient(_ configuration: SupabaseConfiguration) -> SupabaseClient {
        SupabaseClient(
            supabaseURL: configuration.url,
            supabaseKey: configuration.anonKey,
            options: SupabaseClientOptions(
                global: SupabaseClientOptions.GlobalOptions(headers: ["x-init-client": "ios"])
            )
        )
    }
}
