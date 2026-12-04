import Foundation

/// An achievement a friend unlocked, with who they let see it.
public struct FriendAchievement: Sendable, Codable, Hashable, Identifiable {
    public let achievementID: String
    public let unlockedAt: Date?
    public let visibility: AchievementVisibility

    public var id: String {
        achievementID
    }

    public init(achievementID: String, unlockedAt: Date? = nil, visibility: AchievementVisibility) {
        self.achievementID = achievementID
        self.unlockedAt = unlockedAt
        self.visibility = visibility
    }
}

/// A circle the viewer and a friend are both members of.
public struct FriendSharedCircle: Sendable, Codable, Hashable, Identifiable {
    public let id: CircleID
    public let name: String

    public init(id: CircleID, name: String) {
        self.id = id
        self.name = name
    }
}

/// A group challenge or commitment the viewer and a friend are both taking part in.
public struct FriendSharedChallenge: Sendable, Codable, Hashable, Identifiable {
    public let id: UUID
    public let title: String
    /// A group commitment (it has its own screen); otherwise an older group challenge.
    public let isCommitment: Bool

    public init(id: UUID, title: String, isCommitment: Bool) {
        self.id = id
        self.title = title
        self.isCommitment = isCommitment
    }
}

/// One of the friend's own goals that they shared with a circle the viewer is also in, with its progress.
public struct FriendSharedGoal: Sendable, Codable, Hashable, Identifiable {
    public enum Period: String, Sendable, Codable, Hashable {
        case day
        case week
        case month
        case total
    }

    public let id: GoalID
    public let title: String
    /// The circles (both of yours) it was shared with.
    public let circleNames: [String]
    public let period: Period
    /// 0...1 for the current period.
    public let fraction: Double
    public let isComplete: Bool

    public init(id: GoalID, title: String, circleNames: [String], period: Period, fraction: Double, isComplete: Bool) {
        self.id = id
        self.title = title
        self.circleNames = circleNames
        self.period = period
        self.fraction = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        self.isComplete = isComplete
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case circleNames
        case period
        case fraction
        case isComplete
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(GoalID.self, forKey: .id),
            title: c.decode(String.self, forKey: .title),
            circleNames: c.decodeIfPresent([String].self, forKey: .circleNames) ?? [],
            period: (try? c.decodeIfPresent(Period.self, forKey: .period)) ?? .total,
            fraction: c.decodeIfPresent(Double.self, forKey: .fraction) ?? 0,
            isComplete: c.decodeIfPresent(Bool.self, forKey: .isComplete) ?? false
        )
    }
}

/// What an accepted friend's profile shows beyond their name and picture: what you have in common and what they chose
/// to show their friends. Served only to an accepted friend, never across a block (migration 0035 on the server,
/// `FriendProfileRules` on this device).
public struct FriendProfileDetails: Sendable, Codable, Hashable {
    /// A few of each, for names; the counts are the full numbers.
    public static let previewLimit = 3

    public let sharedCircles: [FriendSharedCircle]
    public let sharedCircleCount: Int
    public let sharedChallenges: [FriendSharedChallenge]
    public let sharedChallengeCount: Int
    public let mutualFriends: [FriendProfile]
    public let mutualFriendCount: Int
    /// Only unlocks they made visible to friends, never a health-derived one.
    public let achievements: [FriendAchievement]
    /// Only goals they shared with a circle you are both in. A private goal never appears here, not even as a count.
    public let sharedGoals: [FriendSharedGoal]

    public init(
        sharedCircles: [FriendSharedCircle] = [],
        sharedCircleCount: Int? = nil,
        sharedChallenges: [FriendSharedChallenge] = [],
        sharedChallengeCount: Int? = nil,
        mutualFriends: [FriendProfile] = [],
        mutualFriendCount: Int? = nil,
        achievements: [FriendAchievement] = [],
        sharedGoals: [FriendSharedGoal] = []
    ) {
        self.sharedCircles = sharedCircles
        self.sharedCircleCount = max(sharedCircleCount ?? sharedCircles.count, sharedCircles.count)
        self.sharedChallenges = sharedChallenges
        self.sharedChallengeCount = max(sharedChallengeCount ?? sharedChallenges.count, sharedChallenges.count)
        self.mutualFriends = mutualFriends
        self.mutualFriendCount = max(mutualFriendCount ?? mutualFriends.count, mutualFriends.count)
        self.achievements = achievements
        self.sharedGoals = sharedGoals
    }

    private enum CodingKeys: String, CodingKey {
        case sharedCircles
        case sharedCircleCount
        case sharedChallenges
        case sharedChallengeCount
        case mutualFriends
        case mutualFriendCount
        case achievements
        case sharedGoals
    }

    /// Tolerant: a section the server didn't send is empty, and an achievement with a visibility this build doesn't
    /// know is dropped rather than failing the profile.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let achievements = try c.decodeIfPresent([Lenient<FriendAchievement>].self, forKey: .achievements) ?? []
        try self.init(
            sharedCircles: c.decodeIfPresent([FriendSharedCircle].self, forKey: .sharedCircles) ?? [],
            sharedCircleCount: c.decodeIfPresent(Int.self, forKey: .sharedCircleCount),
            sharedChallenges: c.decodeIfPresent([FriendSharedChallenge].self, forKey: .sharedChallenges) ?? [],
            sharedChallengeCount: c.decodeIfPresent(Int.self, forKey: .sharedChallengeCount),
            mutualFriends: c.decodeIfPresent([FriendProfile].self, forKey: .mutualFriends) ?? [],
            mutualFriendCount: c.decodeIfPresent(Int.self, forKey: .mutualFriendCount),
            achievements: achievements.compactMap(\.value),
            sharedGoals: c.decodeIfPresent([FriendSharedGoal].self, forKey: .sharedGoals) ?? []
        )
    }

    public var isEmpty: Bool {
        sharedCircleCount == 0 && sharedChallengeCount == 0 && mutualFriendCount == 0 && achievements.isEmpty && sharedGoals.isEmpty
    }
}

private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// The extra parts of an accepted friend's profile. `nil` means there is nothing more to show: the person is not an
/// accepted friend of the viewer, or either has blocked the other. Implementations decide that themselves; they never
/// trust the caller's idea of the friendship.
public protocol FriendProfileDetailsRepository: Sendable {
    func details(of friend: UserID, viewer: UserID) async throws -> FriendProfileDetails?
}

/// The rules for what a friend's profile may show, applied to data the device already holds. The server applies the
/// same rules in `friend_profile_details` (migration 0035).
public enum FriendProfileRules {
    /// A group challenge or commitment, with who is taking part in it right now.
    public struct ChallengeMembership: Sendable, Hashable {
        public let challenge: FriendSharedChallenge
        /// People who joined and haven't left (a pause still counts).
        public let activeMembers: Set<UserID>
        /// Members who asked to be shown without a name. Being in it together is not revealed for them.
        public let hiddenNames: Set<UserID>
        /// When it stops running (`nil`: no end known).
        public let endsAt: Date?
        /// Ended early or completed.
        public let isOver: Bool

        public init(
            challenge: FriendSharedChallenge,
            activeMembers: Set<UserID>,
            hiddenNames: Set<UserID> = [],
            endsAt: Date? = nil,
            isOver: Bool = false
        ) {
            self.challenge = challenge
            self.activeMembers = activeMembers
            self.hiddenNames = hiddenNames
            self.endsAt = endsAt
            self.isOver = isOver
        }

        /// Running at `now`: not ended or completed, and its end still ahead.
        public func isRunning(at now: Date) -> Bool {
            !isOver && (endsAt.map { $0 > now } ?? true)
        }
    }

    /// One of the friend's goals with its progress, as the device holds it.
    public struct GoalProgress: Sendable {
        public let goal: Goal
        public let snapshot: ProgressSnapshot?

        public init(goal: Goal, snapshot: ProgressSnapshot?) {
            self.goal = goal
            self.snapshot = snapshot
        }
    }

    public struct Input: Sendable {
        public var viewer: UserID
        public var friend: UserID
        /// An accepted friendship (a pending request is not one).
        public var areFriends: Bool
        /// Either has blocked the other.
        public var blocked: Bool
        /// Everyone the viewer must not see (blocked either way).
        public var hiddenFromViewer: Set<UserID>
        /// Everyone blocked with the friend, either way. Never named as a mutual friend.
        public var hiddenFromFriend: Set<UserID>
        public var viewerCircles: [Circle]
        public var friendCircleIDs: Set<CircleID>
        public var challenges: [ChallengeMembership]
        /// The viewer's accepted friends, as the viewer sees them.
        public var viewerFriends: [FriendProfile]
        public var friendFriendIDs: Set<UserID>
        public var unlocks: [FriendAchievement]
        public var goals: [GoalProgress]
        public var now: Date

        public init(
            viewer: UserID,
            friend: UserID,
            areFriends: Bool,
            blocked: Bool,
            hiddenFromViewer: Set<UserID> = [],
            hiddenFromFriend: Set<UserID> = [],
            viewerCircles: [Circle] = [],
            friendCircleIDs: Set<CircleID> = [],
            challenges: [ChallengeMembership] = [],
            viewerFriends: [FriendProfile] = [],
            friendFriendIDs: Set<UserID> = [],
            unlocks: [FriendAchievement] = [],
            goals: [GoalProgress] = [],
            now: Date = Date()
        ) {
            self.viewer = viewer
            self.friend = friend
            self.areFriends = areFriends
            self.blocked = blocked
            self.hiddenFromViewer = hiddenFromViewer
            self.hiddenFromFriend = hiddenFromFriend
            self.viewerCircles = viewerCircles
            self.friendCircleIDs = friendCircleIDs
            self.challenges = challenges
            self.viewerFriends = viewerFriends
            self.friendFriendIDs = friendFriendIDs
            self.unlocks = unlocks
            self.goals = goals
            self.now = now
        }
    }

    /// Whether a friend's unlock may appear on their profile: they chose friends, and it isn't health-derived.
    public static func isShownToFriends(_ unlock: FriendAchievement) -> Bool {
        guard unlock.visibility.visibleToFriends else { return false }
        return AchievementCatalog.definition(AchievementID(unlock.achievementID))?.healthDerived != true
    }

    /// Whether `goal` may appear on its owner's profile for a viewer in `sharedCircles` with them: not private, shared
    /// on purpose with one of those circles, and not filled in from Health.
    public static func isShown(_ goal: Goal, sharedCircles: Set<CircleID>) -> Bool {
        goal.visibility != .private && !goal.isArchived && !goal.sharedWith.filter(sharedCircles.contains).isEmpty
            && !CollectivePolicy.isHealthFed(goal)
    }

    public static func details(_ input: Input) -> FriendProfileDetails? {
        guard input.areFriends, !input.blocked, input.friend != input.viewer,
              !input.hiddenFromViewer.contains(input.friend) else { return nil }
        let circles = input.viewerCircles
            .filter { input.friendCircleIDs.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let challenges = input.challenges
            .filter {
                $0.activeMembers.contains(input.viewer) && $0.activeMembers.contains(input.friend)
                    && !$0.hiddenNames.contains(input.friend) && $0.isRunning(at: input.now)
            }
            .map(\.challenge)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let mutual = input.viewerFriends
            .filter {
                $0.id != input.friend && $0.id != input.viewer && input.friendFriendIDs.contains($0.id)
                    && !input.hiddenFromViewer.contains($0.id) && !input.hiddenFromFriend.contains($0.id)
            }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        let achievements = input.unlocks.filter(isShownToFriends)
            .sorted { ($0.unlockedAt ?? .distantPast) > ($1.unlockedAt ?? .distantPast) }
        let shared = Set(circles.map(\.id))
        let names = Dictionary(circles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let goals = input.goals
            .filter { $0.goal.ownerID == input.friend && isShown($0.goal, sharedCircles: shared) }
            .map { item in
                FriendSharedGoal(
                    id: item.goal.id,
                    title: item.goal.title,
                    circleNames: item.goal.sharedWith.compactMap { names[$0] },
                    period: period(item.goal.target.cadence),
                    fraction: item.snapshot?.completionFraction ?? 0,
                    isComplete: item.snapshot?.isComplete ?? false
                )
            }
        let limit = FriendProfileDetails.previewLimit
        return FriendProfileDetails(
            sharedCircles: Array(circles.prefix(limit)).map { FriendSharedCircle(id: $0.id, name: $0.name) },
            sharedCircleCount: circles.count,
            sharedChallenges: Array(challenges.prefix(limit)),
            sharedChallengeCount: challenges.count,
            mutualFriends: Array(mutual.prefix(limit)),
            mutualFriendCount: mutual.count,
            achievements: achievements,
            sharedGoals: goals
        )
    }

    static func period(_ cadence: GoalCadence) -> FriendSharedGoal.Period {
        switch cadence {
        case .daily: .day
        case .weekly: .week
        case .monthly: .month
        case .total: .total
        }
    }
}
