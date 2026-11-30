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

/// Everything the app needs to know about where and how it is running.
public struct AppConfiguration: Sendable, Hashable {
    public let environment: AppEnvironment
    /// `nil` means no backend is configured. Allowed in development (fixture mode) only.
    public let supabase: SupabaseConfiguration?
    public let appVersion: String
    public let buildNumber: String

    public init(environment: AppEnvironment, supabase: SupabaseConfiguration?, appVersion: String, buildNumber: String) {
        self.environment = environment
        self.supabase = supabase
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
