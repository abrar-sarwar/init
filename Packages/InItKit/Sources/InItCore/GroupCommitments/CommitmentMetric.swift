import Foundation

/// Measures whose comparison or total can push people toward harm. A commitment carrying any of these
/// can never be ranked, whatever else is true of it.
public enum SensitiveMetricTag: String, Sendable, Codable, CaseIterable, Hashable {
    case weightLoss
    case bodyComposition
    case calorieRestriction
    case fasting
    case sleep

    public var title: String {
        switch self {
        case .weightLoss: "weight loss"
        case .bodyComposition: "body measurements"
        case .calorieRestriction: "calorie restriction"
        case .fasting: "fasting"
        case .sleep: "sleep"
        }
    }
}

public extension SensitiveMetricTag {
    /// The tags a title or unit label suggests, from whole words only ("breakfast" is not "fast"). A client-side
    /// screen: it can be wrong in both directions, so it only ever makes things stricter (no ranking, personal numbers).
    static func detect(in text: String) -> Set<SensitiveMetricTag> {
        let lowered = text.lowercased()
        let words = Set(lowered.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        var tags: Set<SensitiveMetricTag> = []
        let weightWords: Set<String> = ["weight", "weights", "lbs", "lb", "kg", "kgs", "pounds", "pound", "weigh", "weighing", "scale"]
        if !words.isDisjoint(with: weightWords) {
            tags.insert(.weightLoss)
        }
        if words.contains("lose") || words.contains("loss") || words.contains("losing"),
           !words.isDisjoint(with: weightWords.union(["fat"])) {
            tags.insert(.weightLoss)
        }
        if !words.isDisjoint(with: ["bmi", "waist", "inches", "inch", "measurements"]) || lowered.contains("body fat") {
            tags.insert(.bodyComposition)
        }
        if !words.isDisjoint(with: ["calorie", "calories", "kcal", "kcals", "diet", "dieting", "macros"]) {
            tags.insert(.calorieRestriction)
        }
        if !words.isDisjoint(with: ["fast", "fasting", "fasted"]) {
            tags.insert(.fasting)
        }
        if lowered.contains("sleep deprivation") || lowered.contains("less sleep") || lowered.contains("no sleep") {
            tags.insert(.sleep)
        }
        return tags
    }

    /// Whether a commitment named like this looks like it is about the body, food or sleep.
    static func looksBodyRelated(title: String, unit: String = "") -> Bool {
        !detect(in: "\(title) \(unit)").isEmpty
    }
}

/// What a group commitment measures, and therefore how far its numbers may travel. The class comes from
/// `TrackingRegistry.sharing(of:)`; a sensitive tag or category can only make it stricter.
public struct CommitmentMetric: Sendable, Codable, Hashable {
    public var source: TrackingSourceID?
    public var category: GoalCategory
    public var tags: Set<SensitiveMetricTag>
    public var unitLabel: String

    public init(source: TrackingSourceID? = nil, category: GoalCategory, tags: Set<SensitiveMetricTag> = [], unitLabel: String = "") {
        self.source = source
        self.category = category
        self.tags = tags
        self.unitLabel = unitLabel
    }

    /// How widely this metric's numbers may be used among members.
    public var sharing: TrackingSharing {
        if !tags.isEmpty || category == .sleep {
            return .personalOnly
        }
        let base = source.map(TrackingRegistry.sharing(of:)) ?? .competitiveEligible
        if base == .personalOnly {
            return .personalOnly
        }
        // Money, recovery, wellness and habit goals may be counted together but never compared.
        return category.isSensitiveByDefault ? .collectiveOnly : base
    }

    /// Why ranking on this metric is refused, in words fit for the person; `nil` when it is allowed.
    public var rankingRefusal: String? {
        if let tag = tags.sorted(by: { $0.rawValue < $1.rawValue }).first {
            return "Ranking on \(tag.title) can push people to harm themselves, so InIt never ranks it."
        }
        switch sharing {
        case .competitiveEligible: return nil
        case .personalOnly: return "This is personal to each person. You can cheer each other on, but it can't be ranked."
        case .collectiveOnly: return "This counts toward a shared total, not a ranking."
        }
    }
}

/// A metric that has been checked and may be ranked. The only way to make one is `init(_:)`, which
/// throws for anything sensitive, so ranking code that takes a `CompetitiveMetric` cannot be handed a
/// weight-loss, calorie, sleep or other personal metric by mistake.
public struct CompetitiveMetric: Sendable, Hashable {
    public let metric: CommitmentMetric

    public init(_ metric: CommitmentMetric) throws {
        if let reason = metric.rankingRefusal {
            throw GroupCommitmentError.rankingRefused(reason)
        }
        self.metric = metric
    }
}

public enum GroupCommitmentError: Error, Sendable, Hashable, LocalizedError {
    case rankingRefused(String)
    case metricNotShareable
    case notAllowed
    case notParticipant
    case notConsenting
    case invalidTransition
    case ended
    case removed
    case restDayLimit
    case invalidTarget
    case invalidValue
    case invalidTimeZone
    case invalidDates
    case notFound
    case rateLimited

    public var errorDescription: String? {
        switch self {
        case let .rankingRefused(reason): reason
        case .metricNotShareable: "This is kept personal. Only done or not done can be shared."
        case .notAllowed: "You don't have permission to do that."
        case .notParticipant: "Join this commitment first."
        case .notConsenting: "Ranking only includes people who chose to take part in it."
        case .invalidTransition: "That isn't possible from where this commitment stands."
        case .ended: "This commitment has ended."
        case .removed: "You were removed from this commitment."
        case .restDayLimit: "That's all the rest days this week allows."
        case .invalidTarget: "Set a target above zero."
        case .invalidValue: "That amount can't be counted."
        case .invalidTimeZone: "That time zone isn't recognised."
        case .invalidDates: "The commitment needs to end on or after the day it starts, within about a year."
        case .notFound: "That commitment isn't available."
        case .rateLimited: "That's enough for today. Try again tomorrow."
        }
    }
}
