import Foundation

/// What a person lets appear on a Wrapped card by default. Device-local by design: it is a
/// convenience, and the preview shown before every share is what actually decides.
public struct WrappedPreferences: Sendable, Codable, Hashable {
    /// Categories that start on in a share. Health is never on this list's defaults, and a
    /// Health-derived stat starts off whatever is chosen here.
    public var enabledCategories: Set<WrappedCategory>
    /// Whether the names of commitments start on in a share. Off until the person says otherwise.
    public var includesCommitmentNames: Bool
    /// "Your week is ready", on the first day of the week. Off until switched on.
    public var weeklyReadyNotification: Bool
    public var monthlyReadyNotification: Bool
    public var lastPeriodKind: WrappedPeriodKind

    public static let standard = WrappedPreferences(
        enabledCategories: Set(WrappedCategory.allCases.filter { $0 != .health }),
        includesCommitmentNames: false,
        weeklyReadyNotification: false,
        monthlyReadyNotification: false,
        lastPeriodKind: .week
    )

    public init(
        enabledCategories: Set<WrappedCategory>,
        includesCommitmentNames: Bool,
        weeklyReadyNotification: Bool,
        monthlyReadyNotification: Bool,
        lastPeriodKind: WrappedPeriodKind
    ) {
        self.enabledCategories = enabledCategories
        self.includesCommitmentNames = includesCommitmentNames
        self.weeklyReadyNotification = weeklyReadyNotification
        self.monthlyReadyNotification = monthlyReadyNotification
        self.lastPeriodKind = lastPeriodKind
    }

    private enum CodingKeys: String, CodingKey {
        case enabledCategories
        case includesCommitmentNames
        case weeklyReadyNotification
        case monthlyReadyNotification
        case lastPeriodKind
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.standard
        enabledCategories = try c.decodeIfPresent(Set<WrappedCategory>.self, forKey: .enabledCategories) ?? fallback.enabledCategories
        includesCommitmentNames = try c.decodeIfPresent(Bool.self, forKey: .includesCommitmentNames) ?? false
        weeklyReadyNotification = try c.decodeIfPresent(Bool.self, forKey: .weeklyReadyNotification) ?? false
        monthlyReadyNotification = try c.decodeIfPresent(Bool.self, forKey: .monthlyReadyNotification) ?? false
        lastPeriodKind = try c.decodeIfPresent(WrappedPeriodKind.self, forKey: .lastPeriodKind) ?? .week
    }
}

/// Per-account Wrapped preferences on this device.
public protocol WrappedPreferencesStoring: Sendable {
    func preferences(for user: UserID) async -> WrappedPreferences
    func save(_ preferences: WrappedPreferences, for user: UserID) async
}

/// Which stats are on a card. Built from a report's stats and the person's preferences, then
/// changed one toggle at a time in the preview.
///
/// A `privateOnly` stat can never be switched on: `set` ignores it, `isIncluded` is always false for
/// it, and `included(from:)` filters it again as a second line of defence.
public struct ShareSelection: Sendable, Hashable {
    private var state: [String: Bool]
    private let sensitivities: [String: WrappedSensitivity]

    public init(stats: [WrappedStat], preferences: WrappedPreferences = .standard) {
        var state: [String: Bool] = [:]
        var sensitivities: [String: WrappedSensitivity] = [:]
        for stat in stats {
            sensitivities[stat.id] = stat.sensitivity
            let allowedByCategory = preferences.enabledCategories.contains(stat.category) || stat.category == .health
            let allowedNames = !stat.namesCommitments || preferences.includesCommitmentNames
            // Health-derived stats are off whatever the preferences say (`defaultIncluded` is false for them).
            // A stat that names commitments is `defaultIncluded == false` too, so the preference lifts it.
            let natural = stat
                .defaultIncluded || (stat.namesCommitments && stat.sensitivity.isShareable && preferences.includesCommitmentNames)
            state[stat.id] = stat.sensitivity.isShareable && allowedByCategory && allowedNames && natural
        }
        self.state = state
        self.sensitivities = sensitivities
    }

    public func isIncluded(_ id: String) -> Bool {
        guard sensitivities[id]?.isShareable == true else { return false }
        return state[id] ?? false
    }

    /// Whether the person can toggle this stat. Private stats can only be viewed, never shared.
    public func canToggle(_ id: String) -> Bool {
        sensitivities[id]?.isShareable == true
    }

    public mutating func set(_ id: String, included: Bool) {
        guard canToggle(id) else { return }
        state[id] = included
    }

    /// The stats that will appear, in the report's order.
    public func included(from stats: [WrappedStat]) -> [WrappedStat] {
        stats.filter { $0.sensitivity.isShareable && isIncluded($0.id) }
    }
}

/// Keeps the card from being rendered or shared before the person has seen it.
///
/// `previewShown` is set by the preview screen when the card is on screen. Until then there is no
/// export: `canExport` is false and the view model hands out no image.
public struct ShareGate: Sendable, Hashable {
    public private(set) var previewShown = false

    public init() {}

    public mutating func markPreviewShown() {
        previewShown = true
    }

    public mutating func reset() {
        previewShown = false
    }

    public var canExport: Bool {
        previewShown
    }
}

/// A "your week is ready" notification, as the planner describes it. The scheduler turns it into a
/// repeating local notification.
public struct WrappedReadyRequest: Sendable, Hashable, Identifiable {
    public let kind: WrappedPeriodKind
    public let components: DateComponents
    public let title: String
    public let body: String

    public var id: String {
        "wrapped-ready|\(kind.rawValue)"
    }

    public init(kind: WrappedPeriodKind, components: DateComponents, title: String, body: String) {
        self.kind = kind
        self.components = components
        self.title = title
        self.body = body
    }
}

public enum WrappedReadyPlanner {
    /// Nine in the morning on the first day of the week or month, in the person's calendar.
    public static func requests(for preferences: WrappedPreferences, calendar: Calendar) -> [WrappedReadyRequest] {
        var requests: [WrappedReadyRequest] = []
        if preferences.weeklyReadyNotification {
            requests.append(WrappedReadyRequest(
                kind: .week,
                components: DateComponents(hour: 9, minute: 0, weekday: calendar.firstWeekday),
                title: "Your week is ready",
                body: "A look back at what you grew. Open it whenever you like."
            ))
        }
        if preferences.monthlyReadyNotification {
            requests.append(WrappedReadyRequest(
                kind: .month,
                components: DateComponents(day: 1, hour: 9, minute: 0),
                title: "Your month is ready",
                body: "A month of small steps, added up."
            ))
        }
        return requests
    }
}

/// Delivers the planned notifications on this device. Implementations never ask for permission
/// unless the person has just switched a notification on.
public protocol WrappedReadyScheduling: Sendable {
    func authorization() async -> ReminderAuthorization
    func requestAuthorization() async -> ReminderAuthorization
    /// Replaces every pending "ready" notification for this account with `requests`. Empty clears them.
    func apply(_ requests: [WrappedReadyRequest], for user: UserID) async
}
