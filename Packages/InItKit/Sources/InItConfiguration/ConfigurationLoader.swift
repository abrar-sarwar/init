import Foundation

public enum ConfigurationError: Error, Sendable, Hashable, CustomStringConvertible {
    case missingKey(String)
    case invalidEnvironment(String)
    case invalidURL(String)
    /// Production builds must point at a backend; shipping a fixture-only build is a mistake.
    case productionRequiresBackend
    /// The key in the bundle has privileged (service-role / secret) shape. Refuse to run.
    case privilegedKeyDetected
    /// A development-environment build (DevelopmentFixtures, Developer Tools) was ARCHIVED, which is how a build gets to
    /// TestFlight or the App Store. It refuses to start: a distribution build is the Production environment.
    case developmentBuildArchived

    public var description: String {
        switch self {
        case let .missingKey(key): "Missing configuration key \(key)."
        case let .invalidEnvironment(raw): "Unknown environment \(raw)."
        case let .invalidURL(raw): "Invalid Supabase URL \(raw)."
        case .productionRequiresBackend: "Production builds require Supabase configuration."
        case .privilegedKeyDetected: "A privileged Supabase key was found in the app bundle. Remove it immediately."
        case .developmentBuildArchived:
            "This is a development build (sample data and Developer Tools) that was archived for distribution. "
                + "It will not start. Archive the InIt-Production scheme instead."
        }
    }
}

/// Keys surfaced into Info.plist by project.yml / xcconfig.
public enum ConfigurationKey {
    public static let environment = "InItEnvironment"
    public static let supabaseURL = "InItSupabaseURL"
    public static let supabaseAnonKey = "InItSupabaseAnonKey"
    /// "YES" once the Supabase project has the profile-sync migration. Anything else keeps profiles on the device.
    public static let supabaseProfileSync = "InItSupabaseProfileSync"
    public static let supabaseFriendsSync = "InItSupabaseFriendsSync"
    public static let supabasePhoneAuth = "InItSupabasePhoneAuth"
    public static let supabaseGoalSync = "InItSupabaseGoalSync"
    public static let supabaseBetaReports = "InItSupabaseBetaReports"
    /// `off` (default), `gateway` or `mock` (development only). See `AIClientMode`.
    public static let aiMode = "InItAIMode"
    public static let aiDevTools = "InItAIDevTools"
    /// "YES" once the Supabase project has the profile-media migration (0034). Anything else keeps pictures on the device.
    public static let supabaseProfileMedia = "InItSupabaseProfileMedia"
    /// Help page (https) and problem-report address. Empty by default; set by the owner in build configuration.
    public static let supportURL = "InItSupportURL"
    public static let supportEmail = "InItSupportEmail"
    public static let googleClientID = "GIDClientID"
    public static let googleServerClientID = "GIDServerClientID"
    public static let shortVersion = "CFBundleShortVersionString"
    public static let buildNumber = "CFBundleVersion"
    /// The Xcode build action recorded in Info.plist (`$(ACTION)`): `build` for a normal build, `install` for an archive.
    public static let buildAction = "InItBuildAction"
}

/// Reads configuration from a dictionary of plain values (normally `Bundle.main.infoDictionary`).
/// Keeping the input a dictionary makes the loader fully unit-testable.
public struct ConfigurationLoader: Sendable {
    private let values: [String: String]

    public init(values: [String: String]) {
        self.values = values
    }

    public init(bundle: Bundle) {
        let info = bundle.infoDictionary ?? [:]
        var strings: [String: String] = [:]
        for (key, value) in info {
            if let string = value as? String {
                strings[key] = string
            }
        }
        self.init(values: strings)
    }

    public func load() throws -> AppConfiguration {
        let environmentRaw = try require(ConfigurationKey.environment)
        guard let environment = AppEnvironment(rawValue: environmentRaw) else {
            throw ConfigurationError.invalidEnvironment(environmentRaw)
        }

        if environment == .development, trimmed(ConfigurationKey.buildAction) == "install" {
            throw ConfigurationError.developmentBuildArchived
        }
        let supabase = try loadSupabase(environment: environment)
        if environment == .production, supabase == nil {
            throw ConfigurationError.productionRequiresBackend
        }

        return AppConfiguration(
            environment: environment,
            supabase: supabase,
            google: trimmed(ConfigurationKey.googleClientID).flatMap { id in
                id.hasSuffix(".apps.googleusercontent.com") ? GoogleConfiguration(
                    clientID: id,
                    serverClientID: trimmed(ConfigurationKey.googleServerClientID)
                ) : nil
            },
            aiMode: trimmed(ConfigurationKey.aiMode).flatMap { AIClientMode(rawValue: $0.lowercased()) } ?? .off,
            aiDevTools: trimmed(ConfigurationKey.aiDevTools)?.uppercased() == "YES",
            appVersion: trimmed(ConfigurationKey.shortVersion) ?? "0.0.0",
            buildNumber: trimmed(ConfigurationKey.buildNumber) ?? "0",
            support: loadSupport()
        )
    }

    // MARK: - Private

    /// Help must be an https page; the address must look like one. Anything else is treated as not set, so its row is
    /// hidden rather than broken.
    private func loadSupport() -> SupportConfiguration {
        let url = trimmed(ConfigurationKey.supportURL).flatMap(URL.init(string:)).flatMap { url in
            url.scheme?.lowercased() == "https" && url.host() != nil ? url : nil
        }
        let email = trimmed(ConfigurationKey.supportEmail).flatMap { value in
            value.wholeMatch(of: /[^@\s:\/?#]+@[^@\s:\/?#]+\.[A-Za-z]{2,}/) != nil ? value : nil
        }
        return SupportConfiguration(url: url, email: email)
    }

    private func loadSupabase(environment: AppEnvironment) throws -> SupabaseConfiguration? {
        let urlRaw = trimmed(ConfigurationKey.supabaseURL)
        let keyRaw = trimmed(ConfigurationKey.supabaseAnonKey)

        // Both empty: no backend configured. Only one set: a mistake worth surfacing.
        switch (urlRaw, keyRaw) {
        case (nil, nil):
            return nil
        case (nil, _):
            throw ConfigurationError.missingKey(ConfigurationKey.supabaseURL)
        case (_, nil):
            throw ConfigurationError.missingKey(ConfigurationKey.supabaseAnonKey)
        case let (urlRaw?, keyRaw?):
            guard let url = URL(string: urlRaw), let scheme = url.scheme, url.host() != nil,
                  scheme == "https" || (environment == .development && scheme == "http" && Self.isLocalNetwork(url)) else {
                throw ConfigurationError.invalidURL(urlRaw)
            }
            if KeyInspector.looksPrivileged(keyRaw) {
                throw ConfigurationError.privilegedKeyDetected
            }
            let sync = trimmed(ConfigurationKey.supabaseProfileSync)?.lowercased()
            let friends = trimmed(ConfigurationKey.supabaseFriendsSync)?.lowercased()
            let phone = trimmed(ConfigurationKey.supabasePhoneAuth)?.lowercased()
            let goals = trimmed(ConfigurationKey.supabaseGoalSync)?.lowercased()
            let reports = trimmed(ConfigurationKey.supabaseBetaReports)?.lowercased()
            let media = trimmed(ConfigurationKey.supabaseProfileMedia)?.lowercased()
            let enabled = ["yes", "true", "1"]
            return SupabaseConfiguration(
                url: url, anonKey: keyRaw,
                syncsProfiles: enabled.contains(sync ?? ""),
                syncsFriends: enabled.contains(friends ?? ""),
                offersPhoneSignIn: enabled.contains(phone ?? ""),
                syncsGoals: enabled.contains(goals ?? ""),
                collectsBetaReports: enabled.contains(reports ?? ""),
                storesProfileMedia: enabled.contains(media ?? "")
            )
        }
    }

    /// A Supabase stack running on this Mac (`supabase start`): reachable from the simulator through the loopback
    /// address, and from the owner's own iPhone on the same Wi-Fi through the Mac's private-network address or its
    /// `.local` name. The only place plain HTTP is accepted, and only in development builds (iOS itself only allows
    /// it for local networking: `NSAllowsLocalNetworking`). A public host is never accepted over HTTP.
    static func isLocalNetwork(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        if ["127.0.0.1", "localhost", "::1"].contains(host) || host.hasSuffix(".local") {
            return true
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4, parts.allSatisfy({ (0 ... 255).contains($0) }) else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168), (169, 254), (127, _): return true // private, link-local, loopback ranges
        case (172, 16 ... 31): return true
        default: return false
        }
    }

    private func require(_ key: String) throws -> String {
        guard let value = trimmed(key) else { throw ConfigurationError.missingKey(key) }
        return value
    }

    /// Empty strings (the xcconfig default) are treated as absent.
    private func trimmed(_ key: String) -> String? {
        guard let raw = values[key] else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

/// Heuristics that catch the most common catastrophic mistake: embedding a service-role key.
public enum KeyInspector {
    public static func looksPrivileged(_ key: String) -> Bool {
        // New-style Supabase keys are prefixed; secret keys must never ship.
        if key.hasPrefix("sb_secret_") {
            return true
        }
        // Legacy keys are JWTs whose payload carries a "role" claim.
        if let role = jwtRole(key) {
            return role != "anon"
        }
        return false
    }

    static func jwtRole(_ token: String) -> String? {
        let segments = token.split(separator: ".")
        guard segments.count == 3 else { return nil }
        var payload = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 {
            payload.append("=")
        }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object["role"] as? String
    }
}
