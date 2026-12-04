import Foundation

public typealias ChallengeID = Identifier<Challenge>

/// How people take part.
public enum ChallengeKind: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Everyone adds to one shared total.
    case collective
    /// Everyone works on their own commitments over the same dates. No ranking.
    case parallel
    /// People who opted in are ranked on something comparable.
    case competitive

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .collective: "Together"
        case .parallel: "Side by side"
        case .competitive: "Friendly competition"
        }
    }

    public var detail: String {
        switch self {
        case .collective: "Everyone adds to one shared target."
        case .parallel: "Everyone keeps their own commitments over the same dates."
        case .competitive: "People who opt in are ranked. Not available for sensitive goals."
        }
    }

    public var symbolName: String {
        switch self {
        case .collective: "person.3.sequence"
        case .parallel: "arrow.triangle.branch"
        case .competitive: "trophy"
        }
    }
}

public extension Challenge {
    /// The SF Symbol a challenge is drawn with: its first category when it has one, its kind otherwise.
    var symbolName: String {
        categories.first?.symbolName ?? kind.symbolName
    }
}

/// What a challenge adds up.
public enum ChallengeMeasure: Sendable, Codable, Hashable {
    /// Time on duration goals, in seconds.
    case duration
    /// Amounts logged on goals counted in the same unit ("steps", "pages").
    case count(unitLabel: String)
    /// Number of logged sessions, whatever each one measured.
    case sessions(unitLabel: String)
    /// How fully each person kept their own commitments (0…1). Lets different goals share a board.
    case commitment

    public var isCommitment: Bool {
        self == .commitment
    }

    public var unitLabel: String {
        switch self {
        case .duration: "hours"
        case let .count(unitLabel), let .sessions(unitLabel): unitLabel
        case .commitment: "% of commitments"
        }
    }
}

/// Which progress entries a challenge accepts. A filter on what counts *here*; an entry that is
/// left out still counts in full toward the person's own goal.
public enum ChallengeEvidenceRule: String, Sendable, Codable, CaseIterable, Identifiable {
    case any
    /// Timed in the app or recorded by a device the person authorised.
    case recorded

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .any: "Any check-in"
        case .recorded: "Timed or device-recorded"
        }
    }

    public func accepts(_ entry: ProgressEntry) -> Bool {
        switch self {
        case .any: true
        case .recorded: entry.evidence >= .attendanceDetected
        }
    }
}

public enum ChallengeVisibility: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Members of the circle it belongs to.
    case circle
    /// Listed in Explore for anyone to join.
    case `public`

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .circle: "Circle members"
        case .public: "Anyone on InIt"
        }
    }
}

/// A shared effort with a start, an end and a way of adding up.
public struct Challenge: Identifiable, Sendable, Codable, Hashable {
    public let id: ChallengeID
    /// The circle that runs it. `nil` for platform-wide challenges.
    public var circleID: CircleID?
    public let creatorID: UserID
    public var title: String
    public var detail: String
    /// Legacy. Challenges no longer show an emoji; see `symbolName`. Kept so saved challenges still
    /// decode. Never sent to the server (`group_challenges` has no such column).
    public var emoji: String
    public var coverURL: URL?
    public var startDate: Date
    public var endDate: Date
    public var kind: ChallengeKind
    public var measure: ChallengeMeasure
    /// Collective: the shared total. Competitive: the most one person's score can count for.
    /// Unused for commitment measures. In the measure's base unit (seconds for duration).
    public var target: Double
    /// Goals in these categories count. Empty means any category.
    public var categories: [GoalCategory]
    public var evidenceRule: ChallengeEvidenceRule
    public var memberLimit: Int?
    public var visibility: ChallengeVisibility
    public var leaderboardEnabled: Bool
    public var rewardDescription: String?
    /// Days off per week that never count against anyone on daily commitments.
    public var restDaysPerWeek: Int
    public var participationNote: String?
    /// Set when the challenge belongs to a sponsored campaign. See `SponsoredCampaign`.
    public var campaignID: UUID?
    public let createdAt: Date

    public init(
        id: ChallengeID = ChallengeID(),
        circleID: CircleID?,
        creatorID: UserID,
        title: String,
        detail: String = "",
        emoji: String = "",
        coverURL: URL? = nil,
        startDate: Date,
        endDate: Date,
        kind: ChallengeKind,
        measure: ChallengeMeasure,
        target: Double = 0,
        categories: [GoalCategory] = [],
        evidenceRule: ChallengeEvidenceRule = .any,
        memberLimit: Int? = nil,
        visibility: ChallengeVisibility = .circle,
        leaderboardEnabled: Bool = false,
        rewardDescription: String? = nil,
        restDaysPerWeek: Int = 1,
        participationNote: String? = nil,
        campaignID: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.circleID = circleID
        self.creatorID = creatorID
        self.title = title
        self.detail = detail
        self.emoji = emoji
        self.coverURL = coverURL
        self.startDate = startDate
        self.endDate = endDate
        self.kind = kind
        self.measure = measure
        self.target = target
        self.categories = categories
        self.evidenceRule = evidenceRule
        self.memberLimit = memberLimit
        self.visibility = visibility
        self.leaderboardEnabled = leaderboardEnabled
        self.rewardDescription = rewardDescription
        self.restDaysPerWeek = restDaysPerWeek
        self.participationNote = participationNote
        self.campaignID = campaignID
        self.createdAt = createdAt
    }

    public func hasStarted(_ now: Date) -> Bool {
        now >= startDate
    }

    public func hasEnded(_ now: Date) -> Bool {
        now >= endDate
    }

    public func isActive(_ now: Date) -> Bool {
        hasStarted(now) && !hasEnded(now)
    }

    /// True when any counted category is one where comparing people could do harm.
    public var touchesSensitiveGoals: Bool {
        categories.contains(where: \.isSensitiveByDefault)
    }
}

/// A person's commitment as it stood when they joined. Scoring always uses this frozen copy, so
/// lowering a goal's target afterwards cannot improve a ranking.
public struct ChallengeCommitment: Sendable, Codable, Hashable {
    public let goalID: GoalID
    public let category: GoalCategory
    public let metric: GoalMetric
    public let cadence: GoalCadence
    public let targetValue: Double
    /// The automatic source that fills the goal in, frozen at join time. `nil` for goals checked in by hand.
    public let trackingSource: TrackingSourceID?
    /// Whether the person agreed to share this commitment's progress when they joined. Scoring asks `SharingPolicy`.
    public let sharesProgress: Bool
    /// An "at most" commitment, which is never added up or ranked (`SharingPolicy`).
    public let isLimit: Bool

    public init(goal: Goal) {
        goalID = goal.id
        category = goal.category
        metric = goal.target.metric
        cadence = goal.target.cadence
        targetValue = goal.target.value
        trackingSource = SharingPolicy.automaticSource(of: goal)
        sharesProgress = goal.sharesProgress
        isLimit = goal.target.isLimit
    }

    public init(
        goalID: GoalID,
        category: GoalCategory,
        metric: GoalMetric,
        cadence: GoalCadence,
        targetValue: Double,
        trackingSource: TrackingSourceID? = nil,
        sharesProgress: Bool = false,
        isLimit: Bool = false
    ) {
        self.isLimit = isLimit
        self.goalID = goalID
        self.category = category
        self.metric = metric
        self.cadence = cadence
        self.targetValue = targetValue
        self.trackingSource = trackingSource
        self.sharesProgress = sharesProgress
    }

    private enum CodingKeys: String, CodingKey {
        case goalID
        case category
        case metric
        case cadence
        case targetValue
        case trackingSource
        case sharesProgress
        case isLimit
    }

    /// Commitments saved before sources and consent existed read as hand-entered, as they were.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        goalID = try c.decode(GoalID.self, forKey: .goalID)
        category = try c.decode(GoalCategory.self, forKey: .category)
        metric = try c.decode(GoalMetric.self, forKey: .metric)
        cadence = try c.decode(GoalCadence.self, forKey: .cadence)
        targetValue = try c.decode(Double.self, forKey: .targetValue)
        trackingSource = try c.decodeIfPresent(TrackingSourceID.self, forKey: .trackingSource)
        sharesProgress = try c.decodeIfPresent(Bool.self, forKey: .sharesProgress) ?? false
        isLimit = try c.decodeIfPresent(Bool.self, forKey: .isLimit) ?? false
    }
}

public struct ChallengeParticipant: Sendable, Codable, Hashable, Identifiable {
    public let challengeID: ChallengeID
    public let userID: UserID
    public var joinedAt: Date
    /// The goals this person brought, frozen at join time.
    public var commitments: [ChallengeCommitment]
    /// Set when the person leaves. The enrolment is kept so coming back restores the original join
    /// date and commitments: leaving and rejoining can't reset a score.
    public var leftAt: Date?

    public var id: String {
        "\(challengeID)|\(userID)"
    }

    public var isActive: Bool {
        leftAt == nil
    }

    public init(challengeID: ChallengeID, userID: UserID, joinedAt: Date, commitments: [ChallengeCommitment], leftAt: Date? = nil) {
        self.challengeID = challengeID
        self.userID = userID
        self.joinedAt = joinedAt
        self.commitments = commitments
        self.leftAt = leftAt
    }
}

public enum ChallengeError: Error, Sendable, Hashable, LocalizedError {
    case notAllowed
    case sensitiveCompetition
    case invalidTitle
    case invalidDates
    case invalidTarget
    case invalidLimit
    case lockedAfterStart
    case full
    case notMember
    case ended
    case noEligibleGoals
    case tooManyGoals

    public var errorDescription: String? {
        switch self {
        case .notAllowed: "Only circle admins can do that."
        case .sensitiveCompetition:
            "Challenges that touch money, recovery, habits, sleep or wellbeing can't be ranked. Make it a together or side-by-side challenge instead."
        case .invalidTitle: "Give the challenge a name (up to 60 characters)."
        case .invalidDates: "The challenge needs to end after it starts, and run for at most a year."
        case .invalidTarget: "Set a target greater than zero."
        case .invalidLimit: "The member limit can't be lower than the number of people already in."
        case .lockedAfterStart: "Once a challenge has started, how it's scored can't be changed."
        case .full: "This challenge is full."
        case .notMember: "Join the circle to take part in its challenges."
        case .ended: "This challenge has ended."
        case .noEligibleGoals: "Pick at least one goal that fits this challenge."
        case .tooManyGoals: "Bring up to \(ChallengePolicy.maxRankedGoals) goals to a competition."
        }
    }
}

/// The rules that keep challenges safe and fair. Pure, so every rule has a test.
public enum ChallengePolicy {
    /// The most goals one person can bring to a ranked challenge.
    public static let maxRankedGoals = 3

    /// Ranking people is never offered when sensitive goals or a sensitive circle are involved.
    public static func allowsRanking(categories: [GoalCategory], circle: Circle?) -> Bool {
        !categories.contains(where: \.isSensitiveByDefault) && !(circle?.focusCategories.contains(where: \.isSensitiveByDefault) ?? false)
    }

    /// Whether the name, description or unit reads as weight, food, body measurements or sleep (a client-side word screen).
    public static func looksBodyRelated(_ challenge: Challenge) -> Bool {
        SensitiveMetricTag.looksBodyRelated(title: "\(challenge.title) \(challenge.detail)", unit: challenge.measure.unitLabel)
    }

    public static func showsLeaderboard(_ challenge: Challenge, circle: Circle?) -> Bool {
        guard allowsRanking(categories: challenge.categories, circle: circle), !looksBodyRelated(challenge) else { return false }
        switch challenge.kind {
        case .competitive: return true
        case .collective: return challenge.leaderboardEnabled
        case .parallel: return false
        }
    }

    public static func validate(_ challenge: Challenge, circle: Circle?, participantCount: Int = 0) throws {
        let title = challenge.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 60 else { throw ChallengeError.invalidTitle }
        let length = challenge.endDate.timeIntervalSince(challenge.startDate)
        guard length >= 3600, length <= 366 * 86_400 else { throw ChallengeError.invalidDates }
        if challenge.kind == .competitive,
           !allowsRanking(categories: challenge.categories, circle: circle) || looksBodyRelated(challenge) {
            throw ChallengeError.sensitiveCompetition
        }
        if !challenge.measure.isCommitment, challenge.kind != .parallel, challenge.target <= 0 {
            throw ChallengeError.invalidTarget
        }
        if let limit = challenge.memberLimit, limit < max(1, participantCount) {
            throw ChallengeError.invalidLimit
        }
        guard (0 ... 6).contains(challenge.restDaysPerWeek) else { throw ChallengeError.invalidDates }
    }

    /// Circle challenges are run by the circle's owner and admins. Platform challenges only by their creator.
    public static func canManage(_ challenge: Challenge, actor: UserID, role: CircleMembershipRole?) -> Bool {
        if challenge.circleID == nil {
            return challenge.creatorID == actor
        }
        return role == .owner || role == .admin
    }

    /// After the start, anything that changes how scores are computed is frozen.
    public static func changesScoring(from old: Challenge, to new: Challenge) -> Bool {
        old.kind != new.kind || old.measure != new.measure || old.target != new.target || old.categories != new.categories
            || old.evidenceRule != new.evidenceRule || old.startDate != new.startDate || old.endDate != new.endDate
            || old.restDaysPerWeek != new.restDaysPerWeek
    }

    /// Which of a person's goals may count in this challenge.
    public static func eligibleGoals(_ goals: [Goal], for challenge: Challenge, circle: Circle?) -> [Goal] {
        goals.filter { goal in
            guard !goal.isArchived else { return false }
            if !challenge.categories.isEmpty, !challenge.categories.contains(goal.category) {
                return false
            }
            // Sensitive goals never enter anything that ranks people.
            if challenge.kind == .competitive || showsLeaderboard(challenge, circle: circle), goal.category.isSensitiveByDefault {
                return false
            }
            switch (challenge.measure, goal.target.metric) {
            case (.duration, .duration): return true
            case (.duration, _): return false
            case let (.count(unit), .count(goalUnit)), let (.count(unit), .quantity(goalUnit)):
                return unit.trimmingCharacters(in: .whitespaces).lowercased() == goalUnit.trimmingCharacters(in: .whitespaces).lowercased()
            case (.count, _): return false
            case (.sessions, _), (.commitment, _): return true
            }
        }
    }
}

// MARK: - Leaderboard history

public enum LeaderboardScope: Sendable, Codable, Hashable {
    case challenge(ChallengeID)
    case circleWeek(CircleID, start: Date)
    case circleMonth(CircleID, start: Date)
}

/// A ranking as it stood on one day. Kept so rank changes and past results can be shown.
public struct LeaderboardSnapshot: Sendable, Codable, Hashable, Identifiable {
    public struct Row: Sendable, Codable, Hashable {
        public let userID: UserID
        public let rank: Int
        public let score: Double

        public init(userID: UserID, rank: Int, score: Double) {
            self.userID = userID
            self.rank = rank
            self.score = score
        }
    }

    public let scope: LeaderboardScope
    /// Start of the day the snapshot describes.
    public let day: Date
    public var rows: [Row]
    /// True once the period is over and the result can no longer change.
    public var isFinal: Bool

    public var id: String {
        "\(scope)|\(day.timeIntervalSince1970)"
    }

    public init(scope: LeaderboardScope, day: Date, rows: [Row], isFinal: Bool) {
        self.scope = scope
        self.day = day
        self.rows = rows
        self.isFinal = isFinal
    }

    /// Places gained since `previous` (positive = moved up). People new to the board have no entry.
    public func changes(since previous: LeaderboardSnapshot?) -> [UserID: Int] {
        guard let previous else { return [:] }
        let before = Dictionary(previous.rows.map { ($0.userID, $0.rank) }, uniquingKeysWith: { first, _ in first })
        return rows.reduce(into: [:]) { result, row in
            if let old = before[row.userID] {
                result[row.userID] = old - row.rank
            }
        }
    }
}

// MARK: - Storage

/// Challenges, who is in them, and saved rankings, with the rules for changing them in one place
/// so every store enforces the same permissions.
public struct ChallengeBook: Sendable, Codable, Hashable {
    public var schemaVersion = 1
    public var challenges: [Challenge] = []
    public var participants: [ChallengeParticipant] = []
    public var snapshots: [LeaderboardSnapshot] = []

    public init(challenges: [Challenge] = [], participants: [ChallengeParticipant] = []) {
        self.challenges = challenges
        self.participants = participants
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case challenges
        case participants
        case snapshots
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        challenges = try c.decodeIfPresent([Challenge].self, forKey: .challenges) ?? []
        participants = try c.decodeIfPresent([ChallengeParticipant].self, forKey: .participants) ?? []
        snapshots = try c.decodeIfPresent([LeaderboardSnapshot].self, forKey: .snapshots) ?? []
    }

    /// People currently taking part.
    public func participants(of id: ChallengeID) -> [ChallengeParticipant] {
        participants.filter { $0.challengeID == id && $0.isActive }.sorted { ($0.joinedAt, $0.userID.description) < (
            $1.joinedAt,
            $1.userID.description
        ) }
    }

    public mutating func create(_ challenge: Challenge, actor: UserID, role: CircleMembershipRole?, circle: Circle?) throws {
        guard challenge.creatorID == actor, ChallengePolicy.canManage(challenge, actor: actor, role: role) else {
            throw ChallengeError.notAllowed
        }
        try ChallengePolicy.validate(challenge, circle: circle)
        guard !challenges.contains(where: { $0.id == challenge.id }) else { throw ChallengeError.notAllowed }
        var stored = challenge
        stored.title = challenge.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ChallengePolicy.allowsRanking(categories: stored.categories, circle: circle) {
            stored.leaderboardEnabled = false
        }
        challenges.append(stored)
    }

    public mutating func update(_ challenge: Challenge, actor: UserID, role: CircleMembershipRole?, circle: Circle?, now: Date) throws {
        guard let index = challenges.firstIndex(where: { $0.id == challenge.id }) else { throw RepositoryError.notFound }
        let existing = challenges[index]
        guard ChallengePolicy.canManage(existing, actor: actor, role: role), challenge.circleID == existing.circleID else {
            throw ChallengeError.notAllowed
        }
        if existing.hasStarted(now), ChallengePolicy.changesScoring(from: existing, to: challenge) {
            throw ChallengeError.lockedAfterStart
        }
        try ChallengePolicy.validate(challenge, circle: circle, participantCount: participants(of: challenge.id).count)
        var stored = challenge
        if !ChallengePolicy.allowsRanking(categories: stored.categories, circle: circle) {
            stored.leaderboardEnabled = false
        }
        challenges[index] = stored
    }

    public mutating func delete(_ id: ChallengeID, actor: UserID, role: CircleMembershipRole?) throws {
        guard let existing = challenges.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        guard ChallengePolicy.canManage(existing, actor: actor, role: role) else { throw ChallengeError.notAllowed }
        challenges.removeAll { $0.id == id }
        participants.removeAll { $0.challengeID == id }
        snapshots.removeAll { $0.scope == .challenge(id) }
    }

    /// Joining twice is a no-op that keeps the original join date and commitments.
    public mutating func join(
        _ id: ChallengeID,
        userID: UserID,
        commitments: [ChallengeCommitment],
        isCircleMember: Bool,
        now: Date
    ) throws {
        guard let challenge = challenges.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        if let index = participants.firstIndex(where: { $0.challengeID == id && $0.userID == userID }) {
            // Already in: nothing changes. Coming back after leaving restores the original enrolment.
            if participants[index].leftAt != nil, !challenge.hasEnded(now) {
                if let limit = challenge.memberLimit, participants(of: id).count >= limit {
                    throw ChallengeError.full
                }
                participants[index].leftAt = nil
            }
            return
        }
        guard !challenge.hasEnded(now) else { throw ChallengeError.ended }
        if challenge.circleID != nil, challenge.visibility == .circle, !isCircleMember {
            throw ChallengeError.notMember
        }
        if let limit = challenge.memberLimit, participants(of: id).count >= limit {
            throw ChallengeError.full
        }
        // One commitment per goal, and a cap on how many goals can feed a ranking, so nobody
        // improves a score by bringing the same goal twice or padding with easy ones.
        var seen = Set<GoalID>()
        let unique = commitments.filter { seen.insert($0.goalID).inserted }
        guard !unique.isEmpty else { throw ChallengeError.noEligibleGoals }
        if challenge.kind == .competitive, unique.count > ChallengePolicy.maxRankedGoals {
            throw ChallengeError.tooManyGoals
        }
        participants.append(ChallengeParticipant(challengeID: id, userID: userID, joinedAt: now, commitments: unique))
    }

    public mutating func leave(_ id: ChallengeID, userID: UserID, now: Date) {
        guard let index = participants.firstIndex(where: { $0.challengeID == id && $0.userID == userID && $0.isActive }) else { return }
        participants[index].leftAt = now
    }

    /// One snapshot per scope per day; a final snapshot is never overwritten.
    public mutating func save(_ snapshot: LeaderboardSnapshot) {
        if let index = snapshots.firstIndex(where: { $0.scope == snapshot.scope && $0.day == snapshot.day }) {
            guard !snapshots[index].isFinal else { return }
            snapshots[index] = snapshot
        } else {
            snapshots.append(snapshot)
        }
    }

    public func snapshots(for scope: LeaderboardScope) -> [LeaderboardSnapshot] {
        snapshots.filter { $0.scope == scope }.sorted { $0.day < $1.day }
    }
}

/// Challenge storage. Local in development; with a backend the same rules are enforced by row-level
/// security and the server computes standings.
public protocol ChallengeRepository: Sendable {
    func challenges(in circleID: CircleID) async -> [Challenge]
    /// Challenges anyone can find: public ones and platform-wide ones.
    func discoverableChallenges() async -> [Challenge]
    func challenges(joinedBy userID: UserID) async -> [Challenge]
    func challenge(id: ChallengeID) async throws -> Challenge
    func create(_ challenge: Challenge, by actor: UserID) async throws
    func update(_ challenge: Challenge, by actor: UserID, now: Date) async throws
    func delete(_ id: ChallengeID, by actor: UserID) async throws
    func participants(of id: ChallengeID) async -> [ChallengeParticipant]
    func join(_ id: ChallengeID, userID: UserID, commitments: [ChallengeCommitment], now: Date) async throws
    func leave(_ id: ChallengeID, userID: UserID, now: Date) async
    func snapshots(for scope: LeaderboardScope) async -> [LeaderboardSnapshot]
    func save(_ snapshot: LeaderboardSnapshot) async
}
