import Foundation

/// One member's part in a circle's Wrapped, as the viewer's device knows it. It only ever feeds
/// totals: no field of it reaches the report.
public struct CircleWrappedMember: Sendable, Hashable {
    public let userID: UserID
    /// Blocked either way, or an account that has been deleted. Their numbers are not counted.
    public let isHidden: Bool
    public let isDeleted: Bool
    /// The member's own choice to let this circle count what they've shared.
    public let sharesWithCircle: Bool
    /// They asked to be shown without a name. They still count, anonymously.
    public let hidesName: Bool
    /// Commitments met in the period, from goals the member shared with this circle. Never from a
    /// Health-fed or `personalOnly` commitment.
    public let completions: Int
    public let focusMinutes: Int

    public init(
        userID: UserID,
        isHidden: Bool = false,
        isDeleted: Bool = false,
        sharesWithCircle: Bool = true,
        hidesName: Bool = false,
        completions: Int = 0,
        focusMinutes: Int = 0
    ) {
        self.userID = userID
        self.isHidden = isHidden
        self.isDeleted = isDeleted
        self.sharesWithCircle = sharesWithCircle
        self.hidesName = hidesName
        self.completions = completions
        self.focusMinutes = focusMinutes
    }

    var counts: Bool {
        !isHidden && !isDeleted && sharesWithCircle
    }
}

public struct CircleWrappedInput: Sendable {
    public var circleName: String
    public var members: [CircleWrappedMember]
    /// The circle's group commitments.
    public var groupCommitments: [GroupCommitment]
    /// The circle's activity feed as the viewer sees it (it already leaves out hidden people).
    public var activity: [CircleActivityEvent]

    public init(
        circleName: String,
        members: [CircleWrappedMember],
        groupCommitments: [GroupCommitment] = [],
        activity: [CircleActivityEvent] = []
    ) {
        self.circleName = circleName
        self.members = members
        self.groupCommitments = groupCommitments
        self.activity = activity
    }
}

/// A circle's look back: collective only. It holds totals and nothing that says who did what, so
/// there is nothing in it to leak an individual's private numbers.
public struct CircleWrappedReport: Sendable, Hashable {
    public let circleName: String
    public let period: WrappedPeriod
    public let periodLabel: String
    public let headline: String
    public let subhead: String
    public let stats: [WrappedStat]
    /// How many members' contributions are in the totals. `nil` when too few to say without pointing at someone.
    public let contributors: Int?
    public let isQuiet: Bool

    public func stat(_ id: String) -> WrappedStat? {
        stats.first { $0.id == id }
    }

    /// Every sentence it shows, for the tone test.
    public var allText: [String] {
        [circleName, headline, subhead, periodLabel] + stats.flatMap { [$0.value, $0.label, $0.detail ?? ""] }
    }
}

public enum CircleWrappedBuilder {
    /// Totals that add up members' own numbers are only shown when at least this many members are
    /// in them. With fewer, subtracting your own number from the total would reveal someone else's.
    public static let minimumContributors = 5

    public static func report(for period: WrappedPeriod, input: CircleWrappedInput, calendar: Calendar, now: Date) -> CircleWrappedReport {
        let counted = input.members.filter(\.counts)
        let allowed = Set(counted.map(\.userID))
        // Only members with something countable are "in" the totals; a member who counts but did nothing adds
        // nothing, and must not make a small group look big enough to hide behind.
        let showedUp = counted.filter { $0.completions > 0 }
        let enough = showedUp.count >= minimumContributors
        var stats: [WrappedStat] = []

        if enough {
            let completions = showedUp.reduce(0) { $0 + $1.completions }
            if completions > 0 {
                stats.append(WrappedStat(
                    id: "circle.completions", category: .commitments, sensitivity: .publicSafe,
                    value: "\(completions)", label: "commitments met together", symbolName: "checkmark.seal.fill"
                ))
            }
            let minutes = showedUp.reduce(0) { $0 + $1.focusMinutes }
            if minutes > 0 {
                stats.append(WrappedStat(
                    id: "circle.focus", category: .focus, sensitivity: .publicSafe,
                    value: WrappedCopy.duration(minutes: minutes), label: "of focus time together", symbolName: "timer"
                ))
            }
        }

        let finished = input.groupCommitments.filter { $0.completedAt.map(period.contains) ?? false }
        if !finished.isEmpty {
            stats.append(WrappedStat(
                id: "circle.groupCommitments", category: .circles, sensitivity: .publicSafe,
                value: "\(finished.count)", label: finished.count == 1 ? "group commitment finished" : "group commitments finished",
                symbolName: "person.3.fill"
            ))
        }

        // Activity only counts when whoever it is about is a member who counts (or it is about the circle itself).
        let events = input.activity.filter { period.contains($0.occurredAt) && ($0.actorID.map(allowed.contains) ?? true) }
        let milestones = events.filter { $0.kind == .milestoneReached }.count
        if milestones > 0 {
            stats.append(WrappedStat(
                id: "circle.milestones", category: .milestones, sensitivity: .publicSafe,
                value: "\(milestones)", label: milestones == 1 ? "milestone reached" : "milestones reached", symbolName: "flag.checkered"
            ))
        }
        let challenges = events.filter { $0.kind == .challengeCompleted }.count
        if challenges > 0 {
            stats.append(WrappedStat(
                id: "circle.challenges", category: .challenges, sensitivity: .publicSafe,
                value: "\(challenges)", label: challenges == 1 ? "challenge completed" : "challenges completed", symbolName: "trophy.fill"
            ))
        }
        let unlocks = events.filter { $0.kind == .achievementUnlocked }.count
        // One person's unlock would be the whole count in a tiny circle, so it needs the same minimum.
        if enough, unlocks > 0 {
            stats.append(WrappedStat(
                id: "circle.achievements", category: .achievements, sensitivity: .publicSafe,
                value: "\(unlocks)", label: unlocks == 1 ? "achievement unlocked" : "achievements unlocked", symbolName: "rosette"
            ))
        }
        if enough, !stats.isEmpty {
            stats.append(WrappedStat(
                id: "circle.contributors", category: .circles, sensitivity: .publicSafe,
                value: "\(showedUp.count)", label: "members showed up", symbolName: "person.2.fill"
            ))
        }

        let quiet = stats.isEmpty
        return CircleWrappedReport(
            circleName: input.circleName,
            period: period,
            periodLabel: period.label(calendar: calendar),
            headline: quiet ? "A quiet \(period.kind.rawValue) together." : "\(input.circleName), together.",
            subhead: quiet
                ? "Nothing to add up this \(period.kind.rawValue), and that's fine. The pod is still here."
                : "What the circle grew, added up. No one's own numbers are shown.",
            stats: stats,
            contributors: enough ? showedUp.count : nil,
            isQuiet: quiet
        )
    }
}
