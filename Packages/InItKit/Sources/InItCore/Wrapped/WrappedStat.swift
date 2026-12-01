import Foundation

/// What a stat is about. Drives the default sharing preferences and the order of story pages.
public enum WrappedCategory: String, CaseIterable, Sendable, Codable, Hashable, Identifiable {
    case commitments
    case consistency
    case focus
    case milestones
    case circles
    case challenges
    case achievements
    case milo
    case comebacks
    case health

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .commitments: "Commitments"
        case .consistency: "Consistency"
        case .focus: "Focus time"
        case .milestones: "Milestones"
        case .circles: "Circles"
        case .challenges: "Challenges"
        case .achievements: "Achievements"
        case .milo: "Milo"
        case .comebacks: "Comebacks"
        case .health: "Health"
        }
    }
}

/// How far a stat may travel. The class is set where the stat is built, from where its numbers
/// came from, and nothing downstream can loosen it.
public enum WrappedSensitivity: String, Sendable, Codable, Hashable {
    /// Counts of things the person did in the app. Fine on a card by default.
    case publicSafe
    /// About the person, and fine to share when they choose to. Names of commitments live here.
    case personal
    /// Derived from Apple Health or a body measurement. Off in every share until switched on, one by one.
    case healthDerived
    /// From a `personalOnly` tracking source (sleep, energy, heart readings). Viewed privately, never put on a card.
    case privateOnly

    /// Whether the stat can appear on a shared card at all.
    public var isShareable: Bool {
        self != .privateOnly
    }
}

/// A figure on a Wrapped: a stable id, a sensitivity class and whether it is on by default in a share.
public struct WrappedStat: Identifiable, Sendable, Hashable {
    /// A badge or a named item that belongs to a stat.
    public struct Item: Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        /// Selects the drawn badge (`BadgeArtwork`). `nil` for plain text items.
        public let artworkID: String?
        public let rarity: AchievementRarity?

        public init(id: String, title: String, artworkID: String? = nil, rarity: AchievementRarity? = nil) {
            self.id = id
            self.title = title
            self.artworkID = artworkID
            self.rarity = rarity
        }
    }

    /// Stable across builds, e.g. `commitments.completed`. Selections and preferences refer to it.
    public let id: String
    public let category: WrappedCategory
    public let sensitivity: WrappedSensitivity
    public let defaultIncluded: Bool
    /// The headline figure as shown: "12", "5 of 6", "2h 10m".
    public let value: String
    /// What the figure counts: "commitments met".
    public let label: String
    public let detail: String?
    public let symbolName: String
    public let items: [Item]
    /// True when the stat names one of the person's commitments.
    public let namesCommitments: Bool

    public init(
        id: String,
        category: WrappedCategory,
        sensitivity: WrappedSensitivity,
        defaultIncluded: Bool = true,
        value: String,
        label: String,
        detail: String? = nil,
        symbolName: String,
        items: [Item] = [],
        namesCommitments: Bool = false
    ) {
        self.id = id
        self.category = category
        self.sensitivity = sensitivity
        // Health-derived stats are off by default and private ones are never in; nothing can override that here.
        switch sensitivity {
        case .publicSafe, .personal: self.defaultIncluded = defaultIncluded && !namesCommitments
        case .healthDerived, .privateOnly: self.defaultIncluded = false
        }
        self.value = value
        self.label = label
        self.detail = detail
        self.symbolName = symbolName
        self.items = items
        self.namesCommitments = namesCommitments
    }

    /// "12 commitments met", for people who can't see the card.
    public var spoken: String {
        "\(value) \(label)"
    }
}

/// A person's look back over one period, ready to read, page through and (selectively) share.
public struct WrappedReport: Sendable, Hashable {
    public let period: WrappedPeriod
    public let periodLabel: String
    public let headline: String
    public let subhead: String
    /// What Milo says about it. Warm and about what happened, never a comparison.
    public let miloLine: String
    public let stats: [WrappedStat]
    /// Little or nothing was recorded. The report says so kindly instead of showing zeros.
    public let isQuiet: Bool

    public init(
        period: WrappedPeriod,
        periodLabel: String,
        headline: String,
        subhead: String,
        miloLine: String,
        stats: [WrappedStat],
        isQuiet: Bool
    ) {
        self.period = period
        self.periodLabel = periodLabel
        self.headline = headline
        self.subhead = subhead
        self.miloLine = miloLine
        self.stats = stats
        self.isQuiet = isQuiet
    }

    public func stat(_ id: String) -> WrappedStat? {
        stats.first { $0.id == id }
    }

    public func stats(in category: WrappedCategory) -> [WrappedStat] {
        stats.filter { $0.category == category }
    }
}
