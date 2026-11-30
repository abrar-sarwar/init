import Foundation
import InItConfiguration
import Testing

@Suite("ConfigurationLoader")
struct ConfigurationLoaderTests {
    private func loader(_ values: [String: String]) -> ConfigurationLoader {
        ConfigurationLoader(values: values)
    }

    @Test("Development with empty Supabase values runs offline")
    func developmentOffline() throws {
        let config = try loader([
            ConfigurationKey.environment: "development",
            ConfigurationKey.supabaseURL: "",
            ConfigurationKey.supabaseAnonKey: "   ",
            ConfigurationKey.shortVersion: "0.1.0",
            ConfigurationKey.buildNumber: "7",
        ]).load()
        #expect(config.environment == .development)
        #expect(config.supabase == nil)
        #expect(config.hasBackend == false)
        #expect(config.appVersion == "0.1.0")
        #expect(config.buildNumber == "7")
    }

    @Test("Production without a backend is rejected")
    func productionRequiresBackend() {
        #expect(throws: ConfigurationError.productionRequiresBackend) {
            try loader([ConfigurationKey.environment: "production"]).load()
        }
    }

    @Test("Valid Supabase values are parsed")
    func validSupabase() throws {
        let config = try loader([
            ConfigurationKey.environment: "production",
            ConfigurationKey.supabaseURL: "https://abc.supabase.co",
            ConfigurationKey.supabaseAnonKey: "sb_publishable_abc123",
        ]).load()
        #expect(config.supabase?.url.host() == "abc.supabase.co")
        #expect(config.supabase?.anonKey == "sb_publishable_abc123")
    }

    @Test("Non-HTTPS or malformed URLs are rejected")
    func invalidURL() {
        #expect(throws: ConfigurationError.invalidURL("http://abc.supabase.co")) {
            try loader([
                ConfigurationKey.environment: "development",
                ConfigurationKey.supabaseURL: "http://abc.supabase.co",
                ConfigurationKey.supabaseAnonKey: "sb_publishable_x",
            ]).load()
        }
    }

    @Test("Half-configured Supabase surfaces the missing key")
    func halfConfigured() {
        #expect(throws: ConfigurationError.missingKey(ConfigurationKey.supabaseAnonKey)) {
            try loader([
                ConfigurationKey.environment: "development",
                ConfigurationKey.supabaseURL: "https://abc.supabase.co",
            ]).load()
        }
    }

    @Test("Missing or unknown environment is rejected")
    func environmentValidation() {
        #expect(throws: ConfigurationError.missingKey(ConfigurationKey.environment)) {
            try loader([:]).load()
        }
        #expect(throws: ConfigurationError.invalidEnvironment("staging")) {
            try loader([ConfigurationKey.environment: "staging"]).load()
        }
    }

    @Test("Secret-prefixed keys are refused")
    func secretPrefix() {
        #expect(throws: ConfigurationError.privilegedKeyDetected) {
            try loader([
                ConfigurationKey.environment: "development",
                ConfigurationKey.supabaseURL: "https://abc.supabase.co",
                ConfigurationKey.supabaseAnonKey: "sb_secret_abc",
            ]).load()
        }
    }

    @Test("Legacy JWT keys with a service_role claim are refused, anon keys accepted")
    func jwtRoles() throws {
        func jwt(role: String) -> String {
            let header = Data("{\"alg\":\"HS256\",\"typ\":\"JWT\"}".utf8).base64EncodedString()
            let payload = Data("{\"iss\":\"supabase\",\"role\":\"\(role)\"}".utf8).base64EncodedString()
                .replacingOccurrences(of: "=", with: "")
            return "\(header).\(payload).signature"
        }
        #expect(KeyInspector.looksPrivileged(jwt(role: "service_role")))
        #expect(KeyInspector.looksPrivileged(jwt(role: "anon")) == false)
        #expect(KeyInspector.looksPrivileged("not-a-jwt") == false)

        let config = try loader([
            ConfigurationKey.environment: "development",
            ConfigurationKey.supabaseURL: "https://abc.supabase.co",
            ConfigurationKey.supabaseAnonKey: jwt(role: "anon"),
        ]).load()
        #expect(config.hasBackend)
    }
}
