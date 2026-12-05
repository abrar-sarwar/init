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
    /// Profiles live on the server. Off until the project has the profile-sync migration
    /// (`supabase/migrations/0005_profile_sync.sql`): without it the server can neither return a
    /// full profile nor check a username, so profiles stay on the device, as they did before.
    public let syncsProfiles: Bool
    public let syncsFriends: Bool
    /// Phone sign-in is offered. Off until the project has an SMS provider (`docs/PHONE_AUTH_SETUP.md`): without
    /// one no code is ever delivered, so the option must not be shown.
    public let offersPhoneSignIn: Bool
    /// Personal goals and check-ins are copied to the owner's server rows (migration 0041). Off until the project
    /// has that migration.
    public let syncsGoals: Bool
    /// Beta feedback and crash/error reports go to the project (migration 0043).
    public let collectsBetaReports: Bool

    public init(
        url: URL,
        anonKey: String,
        syncsProfiles: Bool = false,
        syncsFriends: Bool = false,
        offersPhoneSignIn: Bool = false,
        syncsGoals: Bool = false,
        collectsBetaReports: Bool = false
    ) {
        self.url = url
        self.anonKey = anonKey
        self.syncsProfiles = syncsProfiles
        self.syncsFriends = syncsProfiles && syncsFriends
        self.offersPhoneSignIn = offersPhoneSignIn
        self.syncsGoals = syncsGoals
        self.collectsBetaReports = collectsBetaReports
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

/// How Milo reaches InIt AI. The server's own kill switch (`AI_ENABLED`) and the person's consent
/// apply on top of this; this only decides whether the build tries at all.
public enum AIClientMode: String, Sendable, Hashable, CaseIterable {
    /// Built-in rules only. The default.
    case off
    /// The authenticated `ai-gateway` Edge Function on the configured Supabase project.
    case gateway
    /// The deterministic on-device mock gateway. Development builds only; labelled in the app.
    case mock
}

/// Everything the app needs to know about where and how it is running.
public struct AppConfiguration: Sendable, Hashable {
    public let environment: AppEnvironment
    /// `nil` means no backend is configured. Allowed in development (fixture mode) only.
    public let supabase: SupabaseConfiguration?
    public let google: GoogleConfiguration?
    public let aiMode: AIClientMode
    /// Milo's development tools (synthetic sample history). Only in development builds whose config asks for them
    /// (`AI_DEV_TOOLS = YES`, written by scripts/ai-dev-backend.sh): never in a build friends get.
    public let aiDevTools: Bool
    public let appVersion: String
    public let buildNumber: String

    public init(
        environment: AppEnvironment,
        supabase: SupabaseConfiguration?,
        google: GoogleConfiguration? = nil,
        aiMode: AIClientMode = .off,
        aiDevTools: Bool = false,
        appVersion: String,
        buildNumber: String
    ) {
        self.environment = environment
        self.supabase = supabase
        self.google = google
        // The mock is never allowed outside development; the gateway needs a backend.
        self.aiMode = switch aiMode {
        case .mock where environment != .development: .off
        case .gateway where supabase == nil: .off
        default: aiMode
        }
        self.aiDevTools = aiDevTools && environment == .development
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
