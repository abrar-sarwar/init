import Foundation

/// How much the person wants Milo to push. Shapes tone only; never targets or progress.
public enum AccountabilityStyle: String, Codable, Sendable, CaseIterable {
    case gentle
    case balanced
    case direct

    public var title: String {
        switch self {
        case .gentle: "Gentle"
        case .balanced: "Balanced"
        case .direct: "Direct"
        }
    }
}

/// The person's AI choices. Everything is off until they turn it on. Separate from Health permission:
/// letting InIt read Health never means letting an AI provider see Health data.
public struct AISettings: Codable, Sendable, Hashable {
    /// Consent to send minimised context (first name, goal titles and computed progress) to the AI
    /// provider through InIt's gateway. Without it, Milo uses built-in replies on this device.
    public var externalProcessing: Bool
    /// Consent for Milo to use memories the person approved.
    public var memoryEnabled: Bool
    public var accountabilityStyle: AccountabilityStyle
    /// Which consent text the person agreed to.
    public var consentVersion: String

    public static let currentConsentVersion = "ai-consent.v1"
    public static let off = AISettings(externalProcessing: false, memoryEnabled: false, accountabilityStyle: .balanced)

    /// Health-derived context for external AI. Held off in code and by a CHECK constraint in the database
    /// until its use is cleared against Apple's guidelines and the provider's terms (docs/ai/privacy-and-security.md).
    public static let healthContextAllowed = false

    public init(
        externalProcessing: Bool, memoryEnabled: Bool, accountabilityStyle: AccountabilityStyle = .balanced,
        consentVersion: String = AISettings.currentConsentVersion
    ) {
        self.externalProcessing = externalProcessing
        // Memory is only meaningful on top of external processing.
        self.memoryEnabled = memoryEnabled && externalProcessing
        self.accountabilityStyle = accountabilityStyle
        self.consentVersion = consentVersion
    }
}

/// Where the person's AI settings are kept (the `ai_settings` table, or memory in fixtures).
public protocol AISettingsStore: Sendable {
    func settings(for user: UserID) async throws -> AISettings
    func save(_ settings: AISettings, for user: UserID) async throws
    /// The account's own alpha access, from the server. For display only: the gateway enforces it.
    func access(for user: UserID) async -> AIAccess
}

/// Whether InIt AI is open to this account during the friends-only alpha (migration 0044).
public enum AIAccess: String, Sendable, Hashable {
    case allowed
    case notEnrolled = "not_enrolled"
    case paused
    /// Not known (offline, older backend). Treated like allowed: the server still decides.
    case unknown
}

public extension AISettingsStore {
    func access(for user: UserID) async -> AIAccess {
        .allowed
    }
}
