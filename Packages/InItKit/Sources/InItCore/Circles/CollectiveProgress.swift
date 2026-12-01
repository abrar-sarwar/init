import Foundation

// Collective progress: how a circle moves forward together.
//
// A circle has shared goals ("Read more", "Move every day"). A shared goal holds no numbers of its
// own. Each member who wants to take part links one of their own commitments to it, with whatever
// target suits them. What the circle sees is how far each person is through *their own* week, so
// someone reading 5 pages a day and someone reading 50 count the same when they both keep to it.
//
// How the number is made, for one shared goal and one week:
//
//   completion of a commitment
//     daily goal   = days this week on which the day's target was met ÷ days in the week
//     weekly goal  = progress this week ÷ the weekly target, capped at 1
//     one big goal = progress so far ÷ the target, capped at 1
//
//   a member's share  = the average completion of the commitments they linked (0...1)
//   numerator         = the sum of every taking-part member's share
//   denominator       = the number of members taking part
//   collective        = numerator ÷ denominator, or nothing at all when nobody takes part
//
// "This week" starts when the commitment was linked if that was partway through the week, so
// joining on a Thursday does not start someone three days behind.
//
// What never counts: a commitment whose owner has left the circle, has stopped sharing it, has
// archived it, or has connected it to Apple Health; and any single entry that came from Apple
// Health. No reading leaves the device this way, and no total is built from one.
//
// Nothing here ranks anyone. Contributions come back in a fixed order that has nothing to do
// with how anyone is doing, and carry a fraction, never the amount behind it.

public typealias CircleGoalID = Identifier<CircleGoal>

/// Something a circle works toward together. Members bring their own commitments to it.
public struct CircleGoal: Identifiable, Sendable, Codable, Hashable {
    public let id: CircleGoalID
    public let circleID: CircleID
    public var title: String
    public var detail: String?
    public var category: GoalCategory?
    public let createdBy: UserID
    public let createdAt: Date
    public var archivedAt: Date?

    public init(
        id: CircleGoalID = CircleGoalID(),
        circleID: CircleID,
        title: String,
        detail: String? = nil,
        category: GoalCategory? = nil,
        createdBy: UserID,
        createdAt: Date,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.circleID = circleID
        self.title = title
        self.detail = detail
        self.category = category
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.archivedAt = archivedAt
    }

    public var isActive: Bool {
        archivedAt == nil
    }
}

/// One member's choice to count one of their commitments toward a shared goal. Opt-in, one
/// commitment at a time, and undone the same way.
public struct CommitmentShare: Identifiable, Sendable, Codable, Hashable {
    public let circleID: CircleID
    public let circleGoalID: CircleGoalID
    public let goalID: GoalID
    public let ownerID: UserID
    public let sharedAt: Date
    public var endedAt: Date?

    public init(circleID: CircleID, circleGoalID: CircleGoalID, goalID: GoalID, ownerID: UserID, sharedAt: Date, endedAt: Date? = nil) {
        self.circleID = circleID
        self.circleGoalID = circleGoalID
        self.goalID = goalID
        self.ownerID = ownerID
        self.sharedAt = sharedAt
        self.endedAt = endedAt
    }

    public var id: String {
        "\(circleGoalID)|\(goalID)"
    }

    public var isActive: Bool {
        endedAt == nil
    }
}

/// Which commitments may be counted toward a shared goal, and why not when they may not.
public enum CollectivePolicy {
    public enum Ineligibility: Sendable, Hashable {
        case notYours
        case archived
        /// Filled in from Apple Health. Health readings never leave the device or feed a shared total.
        case appleHealth
        /// Filled in automatically and not yet agreed to share, or a source that must stay personal.
        case notShared
        /// An "at most" commitment: doing less is the goal, so it can't be added into a total.
        case limit

        public var explanation: String {
            switch self {
            case .notYours: "Only your own commitments can be shared."
            case .archived: "This commitment is archived."
            case .appleHealth:
                "This commitment is filled in from Apple Health, which stays private to you. A commitment you check in by hand can be shared."
            case .limit:
                "This commitment is a limit you stay under, so it can't be added into a shared total."
            case .notShared:
                "This commitment fills in automatically, so it is only shared once you turn on sharing its progress."
            }
        }
    }

    public static func ineligibility(of goal: Goal, for owner: UserID) -> Ineligibility? {
        if goal.ownerID != owner {
            return .notYours
        }
        if goal.isArchived {
            return .archived
        }
        if isHealthFed(goal) {
            return .appleHealth
        }
        if goal.target.isLimit {
            return .limit
        }
        if !SharingPolicy.mayContribute(goal, to: .sharedTotal) {
            return .notShared
        }
        return nil
    }

    /// True when the goal's progress is written by Apple Health rather than by the person.
    public static func isHealthFed(_ goal: Goal) -> Bool {
        guard goal.tracking == .automaticWhenAuthorized else { return false }
        if let source = goal.trackingSource {
            return TrackingSource.source(source)?.permission == .health
        }
        // Step goals from before sources could be chosen are filled from Health too.
        return StepGoal.isTrackable(goal)
    }

    /// Other members see a commitment's name only if its owner already shows that goal to this
    /// circle. Opting in to a shared goal shares how far along you are, not what a private goal is called.
    public static func showsTitle(of goal: Goal, in circle: CircleID) -> Bool {
        goal.visibility != .private && goal.sharedWith.contains(circle)
    }
}

/// How one member is doing on a shared goal this week, as a fraction of their own target.
public struct CollectiveContribution: Identifiable, Sendable, Hashable {
    public let ownerID: UserID
    /// 0...1: the average completion of the commitments this member linked.
    public let fraction: Double
    public let commitmentCount: Int
    /// False when nothing has been logged this week. That is "no check-ins yet", not a failure.
    public let hasData: Bool
    /// Names of the linked commitments that the member already shows to this circle.
    public let visibleTitles: [String]

    public var id: UserID {
        ownerID
    }

    public var isComplete: Bool {
        fraction >= 1
    }
}

public struct CollectiveProgress: Sendable, Hashable, Identifiable {
    public let circleGoalID: CircleGoalID
    public let week: DateInterval
    /// One per member taking part, in an order unrelated to progress.
    public let contributions: [CollectiveContribution]

    public var id: CircleGoalID {
        circleGoalID
    }

    /// The numerator: the sum of members' completion.
    public var total: Double {
        contributions.reduce(0) { $0 + $1.fraction }
    }

    /// The denominator: members taking part.
    public var participantCount: Int {
        contributions.count
    }

    public var completedCount: Int {
        contributions.filter(\.isComplete).count
    }

    /// `nil` when nobody is taking part: an empty shared goal has no progress to show, not zero.
    public var fraction: Double? {
        contributions.isEmpty ? nil : total / Double(contributions.count)
    }

    public var everyoneFinished: Bool {
        !contributions.isEmpty && completedCount == contributions.count
    }

    public func contribution(of user: UserID) -> CollectiveContribution? {
        contributions.first { $0.ownerID == user }
    }
}

public struct CollectiveEngine: Sendable {
    public struct Input: Sendable {
        public let share: CommitmentShare
        public let goal: Goal
        public let entries: [ProgressEntry]

        public init(share: CommitmentShare, goal: Goal, entries: [ProgressEntry]) {
            self.share = share
            self.goal = goal
            self.entries = entries
        }
    }

    public var progression: ProgressionEngine

    public init(progression: ProgressionEngine = ProgressionEngine()) {
        self.progression = progression
    }

    private var calendar: Calendar {
        progression.calendar
    }

    /// The week `now` falls in, by the calendar the progression engine uses. Its first weekday and
    /// time zone are the device's, the same boundaries personal weekly goals already follow.
    public func week(containing now: Date) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: calendar.startOfDay(for: now), duration: 7 * 86_400)
    }

    /// - Parameters:
    ///   - inputs: every linked commitment with its goal and entries. Anything that should not
    ///     count is dropped here, so callers may pass what they have.
    ///   - members: who is in the circle now. A share from someone who has left is ignored.
    public func progress(for circleGoal: CircleGoal, inputs: [Input], members: Set<UserID>, asOf now: Date) -> CollectiveProgress {
        let week = week(containing: now)
        var seen: Set<String> = []
        var byOwner: [UserID: [(fraction: Double, hasData: Bool, title: String?)]] = [:]
        for input in inputs {
            let share = input.share
            guard circleGoal.isActive, share.circleGoalID == circleGoal.id, share.circleID == circleGoal.circleID, share.isActive,
                  share.goalID == input.goal.id, share.ownerID == input.goal.ownerID, members.contains(share.ownerID),
                  share.sharedAt < week.end, share.sharedAt <= now,
                  CollectivePolicy.ineligibility(of: input.goal, for: share.ownerID) == nil,
                  seen.insert(share.id).inserted else { continue }
            let result = completion(of: input.goal, entries: input.entries, share: share, week: week, now: now)
            let title = CollectivePolicy.showsTitle(of: input.goal, in: circleGoal.circleID) ? input.goal.title : nil
            byOwner[share.ownerID, default: []].append((result.fraction, result.hasData, title))
        }
        let contributions = byOwner.map { owner, parts in
            CollectiveContribution(
                ownerID: owner,
                fraction: parts.reduce(0) { $0 + $1.fraction } / Double(parts.count),
                commitmentCount: parts.count,
                hasData: parts.contains { $0.hasData },
                visibleTitles: parts.compactMap(\.title).sorted()
            )
        }
        // A stable order that says nothing about who is ahead.
        .sorted { $0.ownerID.description < $1.ownerID.description }
        return CollectiveProgress(circleGoalID: circleGoal.id, week: week, contributions: contributions)
    }

    /// One commitment's completion for the week, from the entries the circle is allowed to count.
    func completion(
        of goal: Goal,
        entries: [ProgressEntry],
        share: CommitmentShare,
        week: DateInterval,
        now: Date
    ) -> (fraction: Double, hasData: Bool) {
        // The same entry delivered twice counts once; the later copy wins, as it does when recording.
        var unique: [ProgressEntryID: ProgressEntry] = [:]
        for entry in entries
            where entry.goalID == goal.id && entry.isShareable && entry.recordedAt <= now && entry.recordedAt >= goal.startDate {
            unique[entry.id] = entry
        }
        let usable = Array(unique.values)
        let target = goal.target.value
        func sum(_ interval: DateInterval) -> Double {
            usable.filter { $0.recordedAt >= interval.start && $0.recordedAt < interval.end }
                .reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
        }
        func ratio(_ value: Double) -> Double {
            guard target > 0 else { return value > 0 ? 1 : 0 }
            return min(1, max(0, value / target))
        }
        // The week as it applies to this commitment: from the day it was linked, if that was midweek.
        let windowStart = max(week.start, calendar.startOfDay(for: share.sharedAt))
        guard windowStart < week.end else { return (0, false) }
        let window = DateInterval(start: windowStart, end: week.end)
        switch goal.target.cadence {
        case .daily:
            var days = 0
            var met = 0
            var day = windowStart
            while day < week.end, days < 14 {
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
                days += 1
                if target > 0 ? sum(DateInterval(start: day, end: next)) >= target : sum(DateInterval(start: day, end: next)) > 0 {
                    met += 1
                }
                day = next
            }
            return (days == 0 ? 0 : Double(met) / Double(days), sum(window) > 0)
        case .weekly:
            let value = sum(window)
            return (ratio(value), value > 0)
        case .monthly:
            // A month's target is measured over the month the week falls in, so the figure climbs
            // through the month rather than restarting every week.
            let month = calendar.dateInterval(of: .month, for: min(now, week.end.addingTimeInterval(-1)))
                ?? DateInterval(start: week.start, duration: 30 * 86_400)
            let start = max(month.start, calendar.startOfDay(for: share.sharedAt))
            guard start < month.end else { return (0, false) }
            return (ratio(sum(DateInterval(start: start, end: month.end))), sum(window) > 0)
        case let .total(deadline):
            // One long push: how far along the whole of it is. A week is not a meaningful slice.
            let end = min(now.addingTimeInterval(1), deadline ?? .distantFuture)
            guard goal.startDate < end else { return (0, false) }
            let value = sum(DateInterval(start: goal.startDate, end: end))
            return (ratio(value), sum(window) > 0)
        }
    }

    /// Several shared goals as one figure for the circle: every (member, shared goal) pair counts
    /// once, so a circle with two shared goals is not weighted toward whichever has more people.
    public static func combined(_ goals: [CollectiveProgress]) -> (total: Double, count: Int, fraction: Double?) {
        let total = goals.reduce(0) { $0 + $1.total }
        let count = goals.reduce(0) { $0 + $1.participantCount }
        return (total, count, count == 0 ? nil : total / Double(count))
    }
}

// MARK: - Growth

/// How far a circle's shared garden has grown. It only ever grows: a quiet week adds nothing and
/// takes nothing away.
public enum CircleGrowthStage: Int, Sendable, Codable, CaseIterable, Comparable {
    case seed
    case sprout
    case vine
    case pod
    case garden

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var title: String {
        switch self {
        case .seed: "Seed"
        case .sprout: "Sprout"
        case .vine: "Growing vine"
        case .pod: "Shared pod"
        case .garden: "Flowering garden"
        }
    }

    /// Finished weeks (one member finishing one shared goal for one week) needed to reach the stage.
    public var threshold: Int {
        switch self {
        case .seed: 0
        case .sprout: 1
        case .vine: 5
        case .pod: 15
        case .garden: 40
        }
    }

    public var next: CircleGrowthStage? {
        CircleGrowthStage(rawValue: rawValue + 1)
    }

    /// The free pod decoration this stage unlocks for the circle, by the id the pod renderer uses.
    public var unlockedDecorationID: String? {
        switch self {
        case .seed: nil
        case .sprout: "leaves"
        case .vine: "sunshine"
        case .pod: "blossoms"
        case .garden: "confetti"
        }
    }

    public static func stage(forFinishedWeeks count: Int) -> CircleGrowthStage {
        allCases.last { count >= $0.threshold } ?? .seed
    }
}

public struct CircleMilestone: Identifiable, Sendable, Codable, Hashable {
    public enum Kind: String, Sendable, Codable {
        case stage
        case everyoneFinished
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let detail: String
    public let reachedAt: Date
}

/// A circle's garden: what has been earned so far. Stored per circle and only ever added to, so
/// deleting an old check-in, leaving, or a missed week cannot shrink it.
public struct CircleGrowth: Sendable, Codable, Hashable {
    /// "week|sharedGoal|member" for every finished week, with when it was earned.
    public private(set) var finishedWeeks: [String: Date]
    public private(set) var milestones: [CircleMilestone]

    public init(finishedWeeks: [String: Date] = [:], milestones: [CircleMilestone] = []) {
        self.finishedWeeks = finishedWeeks
        self.milestones = milestones
    }

    public var count: Int {
        finishedWeeks.count
    }

    public var stage: CircleGrowthStage {
        CircleGrowthStage.stage(forFinishedWeeks: count)
    }

    /// 0...1 toward the next stage; 1 once the garden is in flower.
    public var progressToNextStage: Double {
        guard let next = stage.next else { return 1 }
        let span = next.threshold - stage.threshold
        return span <= 0 ? 1 : min(1, Double(count - stage.threshold) / Double(span))
    }

    public var finishedWeeksToNextStage: Int? {
        stage.next.map { max(0, $0.threshold - count) }
    }

    /// Decorations the circle has unlocked so far. All free.
    public var unlockedDecorationIDs: [String] {
        CircleGrowthStage.allCases.filter { $0 <= stage }.compactMap(\.unlockedDecorationID)
    }

    /// Adds whatever `progress` shows as newly finished. Returns the milestones this reached, if any.
    @discardableResult
    public mutating func absorb(_ progress: CollectiveProgress, at now: Date) -> [CircleMilestone] {
        let before = stage
        let weekKey = String(Int(progress.week.start.timeIntervalSince1970))
        for contribution in progress.contributions where contribution.isComplete {
            let key = "\(weekKey)|\(progress.circleGoalID)|\(contribution.ownerID)"
            if finishedWeeks[key] == nil {
                finishedWeeks[key] = now
            }
        }
        var reached: [CircleMilestone] = []
        if progress.everyoneFinished, progress.participantCount > 1 {
            let id = "everyone|\(weekKey)|\(progress.circleGoalID)"
            if !milestones.contains(where: { $0.id == id }) {
                reached.append(CircleMilestone(
                    id: id,
                    kind: .everyoneFinished,
                    title: "Everyone finished the week",
                    detail: "All \(progress.participantCount) taking part kept their commitment.",
                    reachedAt: now
                ))
            }
        }
        let after = stage
        if after > before {
            for stage in CircleGrowthStage.allCases where stage > before && stage <= after {
                reached.append(CircleMilestone(
                    id: "stage|\(stage.rawValue)",
                    kind: .stage,
                    title: "The garden reached \(stage.title.lowercased())",
                    detail: stage.unlockedDecorationID == nil ? "Grown together." : "A new pod decoration is unlocked for the circle.",
                    reachedAt: now
                ))
            }
        }
        milestones.append(contentsOf: reached)
        return reached
    }
}

// MARK: - Storage

/// Shared goals, who linked what to them, and each circle's garden.
public protocol CollectiveRepository: Sendable {
    func circleGoals(in circle: CircleID) async -> [CircleGoal]
    func save(_ goal: CircleGoal) async
    func shares(in circle: CircleID) async -> [CommitmentShare]
    func shares(ownedBy user: UserID) async -> [CommitmentShare]
    /// Links a commitment. Linking the same commitment to the same shared goal again changes nothing.
    func add(_ share: CommitmentShare) async
    func endShare(goalID: GoalID, circleGoalID: CircleGoalID, at date: Date) async
    /// Ends everything a member linked in a circle (they left, or were removed).
    func endShares(ownedBy user: UserID, in circle: CircleID, at date: Date) async
    func growth(for circle: CircleID) async -> CircleGrowth
    func saveGrowth(_ growth: CircleGrowth, for circle: CircleID) async
    /// How many of a circle's milestones this person has already been shown. `nil` before their first visit.
    func seenMilestones(in circle: CircleID, by user: UserID) async -> Int?
    func setSeenMilestones(_ count: Int, in circle: CircleID, by user: UserID) async
}

/// Everything the collective store holds, as one value: used by both the in-memory and on-device stores.
public struct CollectiveBook: Sendable, Codable, Hashable {
    public var goals: [CircleGoal] = []
    public var shares: [CommitmentShare] = []
    public var growth: [String: CircleGrowth] = [:]
    /// "circle|member" to how many milestones that member has been shown.
    public var seenMilestones: [String: Int] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case goals
        case shares
        case growth
        case seenMilestones
    }

    /// Tolerant of missing fields so a file written by an earlier build still opens.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        goals = try c.decodeIfPresent([CircleGoal].self, forKey: .goals) ?? []
        shares = try c.decodeIfPresent([CommitmentShare].self, forKey: .shares) ?? []
        growth = try c.decodeIfPresent([String: CircleGrowth].self, forKey: .growth) ?? [:]
        seenMilestones = try c.decodeIfPresent([String: Int].self, forKey: .seenMilestones) ?? [:]
    }

    public static func seenKey(_ circle: CircleID, _ user: UserID) -> String {
        "\(circle)|\(user)"
    }

    public mutating func save(_ goal: CircleGoal) {
        if let index = goals.firstIndex(where: { $0.id == goal.id }) {
            goals[index] = goal
        } else {
            goals.append(goal)
        }
    }

    public mutating func add(_ share: CommitmentShare) {
        guard !shares.contains(where: { $0.id == share.id && $0.isActive }) else { return }
        shares.append(share)
    }

    public mutating func endShare(goalID: GoalID, circleGoalID: CircleGoalID, at date: Date) {
        for index in shares.indices
            where shares[index].goalID == goalID && shares[index].circleGoalID == circleGoalID && shares[index].isActive {
            shares[index].endedAt = date
        }
    }

    public mutating func endShares(ownedBy user: UserID, in circle: CircleID, at date: Date) {
        for index in shares.indices where shares[index].ownerID == user && shares[index].circleID == circle && shares[index].isActive {
            shares[index].endedAt = date
        }
    }
}
