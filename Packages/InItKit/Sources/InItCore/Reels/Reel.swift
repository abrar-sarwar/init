import Foundation

public typealias ReelID = Identifier<Reel>

/// A plan someone can adopt as their own goal: the bridge from watching to doing.
public struct ReelJourneyTemplate: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public var title: String
    public var summary: String
    public var category: GoalCategory
    public var metric: GoalMetric
    /// Per period, in the metric's base unit (seconds for duration).
    public var targetValue: Double
    public var cadence: GoalCadence
    public var durationDays: Int
    public var level: String
    public var milestones: [String]

    public init(
        id: UUID = UUID(),
        title: String,
        summary: String,
        category: GoalCategory,
        metric: GoalMetric,
        targetValue: Double,
        cadence: GoalCadence,
        durationDays: Int,
        level: String = "Beginner-friendly",
        milestones: [String] = []
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.category = category
        self.metric = metric
        self.targetValue = targetValue
        self.cadence = cadence
        self.durationDays = durationDays
        self.level = level
        self.milestones = milestones
    }

    /// The viewer's own goal for this journey. Private by default, like every goal.
    public func makeGoal(ownerID: UserID, now: Date) -> Goal {
        Goal(
            ownerID: ownerID,
            title: title,
            detail: summary,
            category: category,
            target: GoalTarget(metric: metric, value: max(targetValue, 1), cadence: cadence),
            journeyID: id,
            createdAt: now
        )
    }

    /// A journey built from a goal the author chose to attach. Carries the shape, never the progress.
    public init(sharing goal: Goal, durationDays: Int = 30) {
        self.init(
            title: goal.title,
            summary: goal.detail ?? "",
            category: goal.category,
            metric: goal.target.metric,
            targetValue: goal.target.value,
            cadence: goal.target.cadence,
            durationDays: durationDays,
            level: "Open to anyone"
        )
    }

    /// "15 min daily", "3 runs a week".
    public var rhythm: String {
        let amount: String = switch metric {
        case .duration: "\(Int((targetValue / 60).rounded())) min"
        case let .count(unit), let .quantity(unit): "\(targetValue.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit)"
        case .completion: "Once"
        }
        switch cadence {
        case .daily: return "\(amount) daily"
        case .weekly: return "\(amount) a week"
        case .monthly: return "\(amount) a month"
        case .total: return "\(amount) in total"
        }
    }
}

public struct CaptionCue: Sendable, Codable, Hashable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Where a reel's video lives.
public enum ReelMedia: Sendable, Codable, Hashable {
    /// A file in the app's media directory, by name. Names (not full paths) survive reinstalls.
    case local(fileName: String)
    /// A streaming URL from a hosting provider. Not used until one is chosen and approved.
    case remote(URL)
    /// A generated sample clip, rendered on the device the first time it is needed.
    case sample(clipID: String)
}

public enum ReelVisibility: String, Sendable, Codable, CaseIterable, Identifiable {
    case onlyMe
    case circles
    case everyone

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .onlyMe: "Only me"
        case .circles: "My circles"
        case .everyone: "Everyone"
        }
    }
}

public enum ModerationStatus: String, Sendable, Codable {
    /// Waiting for review. Visible to its author only.
    case pending
    case approved
    /// Taken out of feeds after reports, pending a decision.
    case hidden
    case removed

    public var title: String {
        switch self {
        case .pending: "In review"
        case .approved: "Live"
        case .hidden: "Hidden while we look into reports"
        case .removed: "Removed"
        }
    }
}

public struct Reel: Identifiable, Sendable, Codable, Hashable {
    public let id: ReelID
    public let authorID: UserID
    public var caption: String
    public var media: ReelMedia
    /// File name of the cover image in the media directory, when one was chosen.
    public var coverFileName: String?
    public var duration: TimeInterval
    public var visibility: ReelVisibility
    public var moderation: ModerationStatus
    public var categories: [GoalCategory]
    public var captions: [CaptionCue]
    public var journey: ReelJourneyTemplate?
    public var goalID: GoalID?
    public var circleID: CircleID?
    public var challengeID: ChallengeID?
    /// True for the made-up clips that ship with development builds.
    public var isSample: Bool
    public let createdAt: Date

    public init(
        id: ReelID = ReelID(),
        authorID: UserID,
        caption: String,
        media: ReelMedia,
        coverFileName: String? = nil,
        duration: TimeInterval,
        visibility: ReelVisibility = .onlyMe,
        moderation: ModerationStatus = .pending,
        categories: [GoalCategory] = [],
        captions: [CaptionCue] = [],
        journey: ReelJourneyTemplate? = nil,
        goalID: GoalID? = nil,
        circleID: CircleID? = nil,
        challengeID: ChallengeID? = nil,
        isSample: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.authorID = authorID
        self.caption = caption
        self.media = media
        self.coverFileName = coverFileName
        self.duration = duration
        self.visibility = visibility
        self.moderation = moderation
        self.categories = categories
        self.captions = captions
        self.journey = journey
        self.goalID = goalID
        self.circleID = circleID
        self.challengeID = challengeID
        self.isSample = isSample
        self.createdAt = createdAt
    }

    public static let maxCaptionLength = 300
    public static let maxDuration: TimeInterval = 60
    public static let minDuration: TimeInterval = 1

    /// Whether the reel leads somewhere: a journey to start, a circle or challenge to join.
    public var isActionable: Bool {
        journey != nil || circleID != nil || challengeID != nil
    }

    public func caption(at time: TimeInterval) -> String? {
        captions.first { time >= $0.start && time < $0.end }?.text
    }
}

public struct ReelComment: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public let reelID: ReelID
    public let authorID: UserID
    public var text: String
    public let createdAt: Date

    public init(id: UUID = UUID(), reelID: ReelID, authorID: UserID, text: String, createdAt: Date) {
        self.id = id
        self.reelID = reelID
        self.authorID = authorID
        self.text = text
        self.createdAt = createdAt
    }

    public static let maxLength = 300
}

public enum ReportReason: String, Sendable, Codable, CaseIterable, Identifiable {
    case spam
    case harassment
    case unsafe
    case misleading
    case notRelevant
    case other

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .spam: "Spam or scam"
        case .harassment: "Harassment or hate"
        case .unsafe: "Dangerous or harmful"
        case .misleading: "Misleading"
        case .notRelevant: "Doesn't belong on InIt"
        case .other: "Something else"
        }
    }
}

public struct ContentReport: Identifiable, Sendable, Codable, Hashable {
    public enum Target: Sendable, Codable, Hashable {
        case reel(ReelID)
        case user(UserID)
    }

    public let id: UUID
    public let reporterID: UserID
    public let target: Target
    public let reason: ReportReason
    public let createdAt: Date

    public init(id: UUID = UUID(), reporterID: UserID, target: Target, reason: ReportReason, createdAt: Date) {
        self.id = id
        self.reporterID = reporterID
        self.target = target
        self.reason = reason
        self.createdAt = createdAt
    }
}

public enum ReelError: Error, Sendable, Hashable, LocalizedError {
    case notAllowed
    case empty
    case tooLong
    case rateLimited(retryAfter: TimeInterval)
    case durationOutOfRange
    case notFound

    public var errorDescription: String? {
        switch self {
        case .notAllowed: "You can't do that."
        case .empty: "Write something first."
        case .tooLong: "Keep it under \(Reel.maxCaptionLength) characters."
        case let .rateLimited(retryAfter):
            "You're going fast. Try again in \(max(1, Int((retryAfter / 60).rounded(.up)))) min."
        case .durationOutOfRange: "Clips need to be between 1 and \(Int(Reel.maxDuration)) seconds. Trim it and try again."
        case .notFound: "That's no longer available."
        }
    }
}

/// Basic limits against flooding. Counts recent actions in a sliding window.
public struct RateLimit: Sendable, Hashable {
    public let maximum: Int
    public let window: TimeInterval

    public init(maximum: Int, window: TimeInterval) {
        self.maximum = maximum
        self.window = window
    }

    public static let posts = RateLimit(maximum: 5, window: 3600)
    public static let comments = RateLimit(maximum: 10, window: 300)
    public static let reports = RateLimit(maximum: 10, window: 3600)

    /// `nil` when another action is allowed now, otherwise how long to wait.
    public func retryAfter(previous: [Date], now: Date) -> TimeInterval? {
        let recent = previous.filter { $0 > now.addingTimeInterval(-window) && $0 <= now }.sorted()
        guard recent.count >= maximum, let oldestCounted = recent.dropFirst(recent.count - maximum).first else { return nil }
        return max(1, oldestCounted.addingTimeInterval(window).timeIntervalSince(now))
    }
}
