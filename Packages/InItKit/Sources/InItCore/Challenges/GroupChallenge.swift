import Foundation

// Challenges among friends, kept on the server so every member sees the same thing
// (migration 0012). The definition is the existing `Challenge`; what's added here is who was
// invited, who accepted, and each member's contributions.
//
// - Nobody is enrolled without accepting. Invitations can be declined, and withdrawn while pending.
// - A member's progress reaches the challenge as one contribution per progress entry, from the
//   goals they chose to bring. Sending the same entry again replaces it; it never counts twice.
// - No circle is needed: a group of friends is enough, and the group ends with the challenge.

/// Where the viewer stands with a group challenge.
public enum GroupChallengeStatus: String, Sendable, Codable, Hashable {
    case member
    case pending
    case accepted
    case declined
    case withdrawn
}

public struct GroupChallenge: Identifiable, Sendable, Hashable {
    public let challenge: Challenge
    public let status: GroupChallengeStatus

    public init(challenge: Challenge, status: GroupChallengeStatus) {
        self.challenge = challenge
        self.status = status
    }

    public var id: ChallengeID {
        challenge.id
    }
}

public struct GroupChallengeStanding: Identifiable, Sendable, Hashable {
    public let userID: UserID
    public let displayName: String
    /// In the challenge's measure: seconds for duration, units otherwise.
    public let total: Double
    public let joinedAt: Date

    public init(userID: UserID, displayName: String, total: Double, joinedAt: Date) {
        self.userID = userID
        self.displayName = displayName
        self.total = total
        self.joinedAt = joinedAt
    }

    public var id: UserID {
        userID
    }
}

public struct GroupChallengeInvitation: Identifiable, Sendable, Hashable {
    public let inviteeID: UserID
    public let status: GroupChallengeStatus

    public init(inviteeID: UserID, status: GroupChallengeStatus) {
        self.inviteeID = inviteeID
        self.status = status
    }

    public var id: UserID {
        inviteeID
    }
}

/// One progress entry's part in a challenge.
public struct GroupChallengeContribution: Sendable, Hashable {
    public let entryID: ProgressEntryID
    public let amount: Double
    public let recordedAt: Date

    public init(entryID: ProgressEntryID, amount: Double, recordedAt: Date) {
        self.entryID = entryID
        self.amount = amount
        self.recordedAt = recordedAt
    }
}

public protocol GroupChallengeRepository: Sendable {
    func challenges(viewer: UserID) async throws -> [GroupChallenge]
    /// Creates the challenge with the viewer as its first member, then invites `invitees`.
    /// Returns how many invitations were made (people who can't be invited are skipped).
    func create(_ challenge: Challenge, inviting invitees: [UserID], viewer: UserID) async throws -> Int
    func invite(_ invitees: [UserID], to id: ChallengeID, viewer: UserID) async throws -> Int
    func respond(to id: ChallengeID, accept: Bool, viewer: UserID) async throws
    func withdraw(invitation invitee: UserID, from id: ChallengeID, viewer: UserID) async throws
    func leave(_ id: ChallengeID, viewer: UserID) async throws
    func invitations(for id: ChallengeID, viewer: UserID) async throws -> [GroupChallengeInvitation]
    func standings(for id: ChallengeID, viewer: UserID) async throws -> [GroupChallengeStanding]
    func contribute(_ contributions: [GroupChallengeContribution], to id: ChallengeID, viewer: UserID) async throws
}

public enum GroupChallengeRules {
    public static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    /// The contributions a member's goals make to a challenge: entries on the goals they brought,
    /// inside the challenge's dates and not in the future, counted in the challenge's measure.
    /// Apple Health readings stay private (`ProgressEntry.isShareable`) and never contribute, and a goal
    /// `SharingPolicy` keeps out of this kind of group (an automatic one whose progress was not shared, a
    /// personal-only source, a source that can't be ranked) contributes nothing. The time sent is the start
    /// of the entry's day in the goal's own time zone, never the minute (a visit's end time included).
    public static func contributions(
        to challenge: Challenge,
        goals: [Goal],
        entries: [GoalID: [ProgressEntry]],
        now: Date,
        calendar: Calendar = GroupChallengeRules.utc
    ) -> [GroupChallengeContribution] {
        var seen = Set<ProgressEntryID>()
        var result: [GroupChallengeContribution] = []
        let use: ShareUse = challenge.kind == .competitive ? .individualRanking : .sharedTotal
        let eligible = ChallengePolicy.eligibleGoals(goals, for: challenge, circle: nil)
            .filter { SharingPolicy.mayContribute($0, to: use) }
        for goal in eligible {
            let own = CommitmentCalendar(calendar: calendar).ownCalendar(for: goal)
            let qualifying = CommitmentCalendar(calendar: calendar).qualifying(entries[goal.id] ?? [], for: goal, asOf: now)
            for entry in qualifying where entry.isShareable && entry.value > 0 && entry.recordedAt >= challenge.startDate
                && entry.recordedAt < challenge.endDate && entry.recordedAt <= now && challenge.evidenceRule.accepts(entry) {
                guard seen.insert(entry.id).inserted else { continue }
                let amount: Double = switch challenge.measure {
                case .duration, .count: entry.value
                case .sessions: 1
                // Keeping one's own commitment is worked out per person; a day kept counts as one.
                case .commitment: 1
                }
                let day = max(own.startOfDay(for: entry.recordedAt), challenge.startDate)
                result.append(GroupChallengeContribution(entryID: entry.id, amount: amount, recordedAt: day))
            }
        }
        return result.sorted { ($0.recordedAt, $0.entryID.description) < ($1.recordedAt, $1.entryID.description) }
    }

    /// Group progress toward a shared target, 0...1. `nil` when the challenge has no shared target.
    public static func collectiveFraction(_ challenge: Challenge, standings: [GroupChallengeStanding]) -> Double? {
        guard challenge.kind == .collective, challenge.target > 0 else { return nil }
        return min(1, standings.reduce(0) { $0 + $1.total } / challenge.target)
    }

    /// The milestones (quarter marks) the group has reached. Never fabricated: from the totals only.
    public static func milestonesReached(_ challenge: Challenge, standings: [GroupChallengeStanding]) -> [Double] {
        guard let fraction = collectiveFraction(challenge, standings: standings) else { return [] }
        return ChallengeEngine.milestoneFractions.filter { fraction >= $0 }
    }
}
