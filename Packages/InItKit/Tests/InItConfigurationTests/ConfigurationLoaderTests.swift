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

    @Test("A development build that was archived refuses to load; a normal build of it still runs")
    func developmentArchiveIsRefused() throws {
        #expect(throws: ConfigurationError.developmentBuildArchived) {
            try loader([ConfigurationKey.environment: "development", ConfigurationKey.buildAction: "install"]).load()
        }
        // `build` (what scripts/deploy-iphone.sh does) and an absent key are fine.
        _ = try loader([ConfigurationKey.environment: "development", ConfigurationKey.buildAction: "build"]).load()
        _ = try loader([ConfigurationKey.environment: "development"]).load()
        // Production archives are what distribution is: never refused for this reason.
        _ = try loader([
            ConfigurationKey.environment: "production", ConfigurationKey.buildAction: "install",
            ConfigurationKey.supabaseURL: "https://abc.supabase.co", ConfigurationKey.supabaseAnonKey: "sb_publishable_abc123",
        ]).load()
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

    @Test("Profiles stay on the device unless the project is declared to have the profile-sync migration")
    func profileSyncIsOptIn() throws {
        func supabase(_ flag: String?) throws -> SupabaseConfiguration {
            var values = [
                ConfigurationKey.environment: "development",
                ConfigurationKey.supabaseURL: "https://abc.supabase.co",
                ConfigurationKey.supabaseAnonKey: "sb_publishable_ok",
            ]
            values[ConfigurationKey.supabaseProfileSync] = flag
            return try #require(loader(values).load().supabase)
        }
        for off in [nil, "", "NO", "no", "0", "maybe"] {
            #expect(try !supabase(off).syncsProfiles, "\(off ?? "absent") must not turn server profiles on")
        }
        for on in ["YES", "yes", "true", "1", " YES "] {
            #expect(try supabase(on).syncsProfiles)
        }
    }

    @Test("Support values are read from build configuration; empty or malformed ones count as not set")
    func support() throws {
        func support(_ url: String?, _ email: String?) throws -> SupportConfiguration {
            var values = [ConfigurationKey.environment: "development"]
            values[ConfigurationKey.supportURL] = url
            values[ConfigurationKey.supportEmail] = email
            return try loader(values).load().support
        }
        #expect(try support(nil, nil) == .none)
        #expect(try support("", " ") == .none, "the xcconfig default is empty")
        let set = try support("https://help.example.com/init", "support@example.com")
        #expect(set.url?.absoluteString == "https://help.example.com/init")
        #expect(set.email == "support@example.com")
        #expect(try support("http://help.example.com", "not-an-address").url == nil, "help must be https")
        #expect(try support("javascript:alert(1)", "a@b").email == nil)
        #expect(try support("javascript:alert(1)", "x@y.co?subject=hi").email == nil)
        #expect(try support("https:/", nil).url == nil)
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

    @Test("Plain HTTP is accepted only for a local stack on this Mac, and only in development")
    func localStack() throws {
        let local = try loader([
            ConfigurationKey.environment: "development",
            ConfigurationKey.supabaseURL: "http://127.0.0.1:54321",
            ConfigurationKey.supabaseAnonKey: "sb_publishable_local",
        ]).load()
        #expect(local.supabase?.url.absoluteString == "http://127.0.0.1:54321")
        #expect(throws: ConfigurationError.invalidURL("http://127.0.0.1:54321")) {
            try loader([
                ConfigurationKey.environment: "production",
                ConfigurationKey.supabaseURL: "http://127.0.0.1:54321",
                ConfigurationKey.supabaseAnonKey: "sb_publishable_local",
            ]).load()
        }
    }

    @Test("In development the owner's own iPhone may reach the Mac's stack over the home network; nothing public and nothing in production")
    func privateNetworkStackForTheOwnersPhone() throws {
        func load(_ url: String, _ environment: String = "development") throws -> AppConfiguration {
            try loader([
                ConfigurationKey.environment: environment,
                ConfigurationKey.supabaseURL: url,
                ConfigurationKey.supabaseAnonKey: "sb_publishable_local",
            ]).load()
        }
        for accepted in [
            "http://192.168.1.20:54321", "http://10.0.0.5:54321", "http://172.16.4.2:54321", "http://172.31.255.1:54321",
            "http://169.254.10.10:54321", "http://my-mac.local:54321", "http://localhost:54321", "http://127.0.0.1:54321",
        ] {
            #expect(try load(accepted).supabase?.url.absoluteString == accepted, "\(accepted) is the owner's local network")
        }
        for refused in [
            "http://abc.supabase.co", "http://8.8.8.8:54321", "http://172.32.0.1:54321", "http://172.15.0.1:54321",
            "http://192.169.1.1:54321", "http://11.0.0.1:54321", "http://192.168.1.20.evil.com:54321", "http://192.168.1:54321",
            "http://192.168.1.999:54321", "http://notlocal.localhost.example.com:54321",
        ] {
            #expect(throws: ConfigurationError.invalidURL(refused), "\(refused) must not be accepted over plain HTTP") { try load(refused) }
        }
        // Production never accepts plain HTTP, whatever the address.
        #expect(throws: ConfigurationError.invalidURL("http://192.168.1.20:54321")) { try load("http://192.168.1.20:54321", "production") }
        // And HTTPS is always fine.
        #expect(try load("https://192.168.1.20:54321").supabase != nil)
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

    @Test("Phone sign-in is offered only when the project is declared to have an SMS provider")
    func phoneSignInIsOptIn() throws {
        func supabase(_ flag: String?) throws -> SupabaseConfiguration {
            var values = [
                ConfigurationKey.environment: "development",
                ConfigurationKey.supabaseURL: "https://abc.supabase.co",
                ConfigurationKey.supabaseAnonKey: "sb_publishable_ok",
            ]
            values[ConfigurationKey.supabasePhoneAuth] = flag
            return try #require(loader(values).load().supabase)
        }
        for off in [nil, "", "NO", "0"] {
            #expect(try !supabase(off).offersPhoneSignIn)
        }
        for on in ["YES", "true", "1"] {
            #expect(try supabase(on).offersPhoneSignIn)
        }
    }

    @Test("Milo's development tools need the explicit flag and a development environment")
    func aiDevTools() throws {
        #expect(try loader([ConfigurationKey.environment: "development"]).load().aiDevTools == false)
        #expect(try loader([ConfigurationKey.environment: "development", ConfigurationKey.aiDevTools: "YES"]).load().aiDevTools)
        let production = AppConfiguration(environment: .production, supabase: nil, aiDevTools: true, appVersion: "1", buildNumber: "1")
        #expect(production.aiDevTools == false)
    }
}

@Suite("Profile media needs a bare https project URL")
struct ProfileMediaProjectURLTests {
    @Test("Profile media turns on only for https://host with no path, user, query or fragment")
    func bareHTTPSOnly() throws {
        func enabled(_ text: String) throws -> Bool {
            let url = try #require(URL(string: text))
            return SupabaseConfiguration(url: url, anonKey: "anon", syncsProfiles: true, storesProfileMedia: true).storesProfileMedia
        }
        #expect(try enabled("https://abc.supabase.co"))
        #expect(try enabled("https://abc.supabase.co/"))
        #expect(try !enabled("http://abc.supabase.co"))
        #expect(try !enabled("https://abc.supabase.co/proxy"))
        #expect(try !enabled("https://user@abc.supabase.co"))
        #expect(try !enabled("https://abc.supabase.co/?x=1"))
        #expect(try !enabled("https://abc.supabase.co/#frag"))
        let url = try #require(URL(string: "https://abc.supabase.co"))
        #expect(!SupabaseConfiguration(url: url, anonKey: "anon", syncsProfiles: false, storesProfileMedia: true).storesProfileMedia)
    }
}
