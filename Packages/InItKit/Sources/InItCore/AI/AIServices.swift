import Foundation

/// Everything InIt AI needs on the device, assembled once by the composition root.
/// `nil` in `AppDependencies` means this build has AI off: Milo uses built-in rules only.
public struct AIServices: Sendable {
    public let gateway: any AIGatewayClient
    public let settings: any AISettingsStore
    public let memories: any MiloMemoryRepository
    /// Explicit preferences the person set. `nil` keeps none (development builds without a store).
    public let preferences: (any MiloPreferenceStore)?
    public let dailyCheckIn: DailyCheckInService
    /// Says plainly what answers: "InIt AI" or "Development mock (no AI model)".
    public let label: String
    public let isMock: Bool

    public init(
        gateway: any AIGatewayClient,
        settings: any AISettingsStore,
        memories: any MiloMemoryRepository,
        label: String,
        isMock: Bool,
        preferences: (any MiloPreferenceStore)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.preferences = preferences
        self.gateway = gateway
        self.settings = settings
        self.memories = memories
        self.label = label
        self.isMock = isMock
        dailyCheckIn = DailyCheckInService(gateway: gateway, settings: settings, now: now)
    }

    /// Milo for the signed-in person, with `fallback` (the built-in rules) underneath.
    public func miloProvider(for user: UserID, fallback: any MiloModelProvider) -> any MiloModelProvider {
        GatewayMiloProvider(gateway: gateway, settings: settings, userID: user, fallback: fallback)
    }
}
