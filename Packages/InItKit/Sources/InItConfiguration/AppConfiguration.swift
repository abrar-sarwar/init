import Foundation

public enum AppEnvironment: String, Sendable, CaseIterable, Codable {
    case development
    case production
}

/// Public connection details for the Supabase project. Contains only the anon/publishable key,
/// which is designed to ship in clients and is constrained server-side by row-level security.
public struct SupabaseConfiguration: Sendable, Hashable {
    public let url: URL
    public let anonKey: String

    public init(url: URL, anonKey: String) {
        self.url = url
        self.anonKey = anonKey
    }
}

/// Public OAuth client identifiers for native Google sign-in. Not secrets: an iOS OAuth client has
/// no client secret, and these ids are visible in any shipped app.
public struct GoogleConfiguration: Sendable, Hashable {
    public let clientID: String
    /// The Web client id registered with Supabase, so issued tokens carry the audience Supabase expects.
    public let serverClientID: String?

    public init(clientID: String, serverClientID: String?) {
        self.clientID = clientID
        self.serverClientID = serverClientID
    }
}

/// Everything the app needs to know about where and how it is running.
public struct AppConfiguration: Sendable, Hashable {
    public let environment: AppEnvironment
    /// `nil` means no backend is configured. Allowed in development (fixture mode) only.
    public let supabase: SupabaseConfiguration?
    public let google: GoogleConfiguration?
    public let appVersion: String
    public let buildNumber: String

    public init(
        environment: AppEnvironment,
        supabase: SupabaseConfiguration?,
        google: GoogleConfiguration? = nil,
        appVersion: String,
        buildNumber: String
    ) {
        self.environment = environment
        self.supabase = supabase
        self.google = google
        self.appVersion = appVersion
        self.buildNumber = buildNumber
    }

    public var hasBackend: Bool {
        supabase != nil
    }

    /// A safe-to-display, fixture-only configuration for previews and tests.
    public static let offlineDevelopment = AppConfiguration(
        environment: .development,
        supabase: nil,
        appVersion: "0.0.0",
        buildNumber: "0"
    )
}
