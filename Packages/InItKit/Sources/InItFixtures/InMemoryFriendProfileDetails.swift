import Foundation
import InItCore

/// What the in-memory friend profile reads, as closures over whatever the device holds (the sample friends, this
/// device's circles, commitments and goals). Every closure answers for the user it is given.
public struct FriendProfileWorld: Sendable {
    /// Accepted friends of a user, as that user sees them.
    public var friends: @Sendable (UserID) async -> [FriendProfile]
    /// Everyone hidden from a user (blocked either way).
    public var hidden: @Sendable (UserID) async -> Set<UserID>
    public var circles: @Sendable (UserID) async -> [Circle]
    /// Group challenges and commitments a user is in, with who is taking part.
    public var challenges: @Sendable (UserID) async -> [FriendProfileRules.ChallengeMembership]
    public var goals: @Sendable (UserID) async -> [Goal]
    public var entries: @Sendable (GoalID) async -> [ProgressEntry]
    /// A user's achievement unlocks with the visibility they chose for each.
    public var unlocks: @Sendable (UserID) async -> [FriendAchievement]
    public var now: @Sendable () -> Date

    public init(
        friends: @escaping @Sendable (UserID) async -> [FriendProfile],
        hidden: @escaping @Sendable (UserID) async -> Set<UserID>,
        circles: @escaping @Sendable (UserID) async -> [Circle] = { _ in [] },
        challenges: @escaping @Sendable (UserID) async -> [FriendProfileRules.ChallengeMembership] = { _ in [] },
        goals: @escaping @Sendable (UserID) async -> [Goal] = { _ in [] },
        entries: @escaping @Sendable (GoalID) async -> [ProgressEntry] = { _ in [] },
        unlocks: @escaping @Sendable (UserID) async -> [FriendAchievement] = { _ in [] },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.friends = friends
        self.hidden = hidden
        self.circles = circles
        self.challenges = challenges
        self.goals = goals
        self.entries = entries
        self.unlocks = unlocks
        self.now = now
    }

    /// Friends read from a friend repository (the in-memory one answers for any user it is asked about).
    public static func friends(from repository: any FriendRepository) -> @Sendable (UserID) async -> [FriendProfile] {
        { user in
            await ((try? repository.connections(viewer: user)) ?? []).filter { $0.status == .friends }.map(\.person)
        }
    }

    /// Commitments the user is in, with who is taking part, read from a group commitment repository.
    public static func challenges(from repository: any GroupCommitmentRepository)
        -> @Sendable (UserID) async -> [FriendProfileRules.ChallengeMembership] {
        { user in
            var result: [FriendProfileRules.ChallengeMembership] = []
            let overviews = await (try? repository.overviews(viewer: user, circleID: nil)) ?? []
            for overview in overviews where overview.viewerState == .joined || overview.viewerState == .paused {
                guard let snapshot = try? await repository.snapshot(overview.id, viewer: user) else { continue }
                let active = snapshot.participations.filter { $0.state == .joined || $0.state == .paused }
                result.append(FriendProfileRules.ChallengeMembership(
                    challenge: FriendSharedChallenge(id: overview.id.rawValue, title: overview.commitment.title, isCommitment: true),
                    activeMembers: Set(active.map(\.userID)),
                    hiddenNames: Set(active.filter(\.hidesName).map(\.userID)),
                    // The server's rule: running until the end day is over everywhere (the latest zone).
                    endsAt: MemberCalendar.endOfDay(overview.commitment.endDay, timeZoneID: "Etc/GMT+12"),
                    isOver: overview.commitment.endedAt != nil || overview.commitment.completedAt != nil
                ))
            }
            return result
        }
    }
}

/// Friend profiles worked out on this device with `FriendProfileRules`, for previews, tests and offline walkthroughs.
public struct InMemoryFriendProfileDetailsRepository: FriendProfileDetailsRepository {
    private let world: FriendProfileWorld
    private let engine: ProgressionEngine

    public init(world: FriendProfileWorld, engine: ProgressionEngine = ProgressionEngine()) {
        self.world = world
        self.engine = engine
    }

    public func details(of friend: UserID, viewer: UserID) async throws -> FriendProfileDetails? {
        let hidden = await world.hidden(viewer)
        let hiddenFromFriend = await world.hidden(friend)
        let blocked = hidden.contains(friend) || hiddenFromFriend.contains(viewer)
        let viewerFriends = await world.friends(viewer)
        let areFriends = viewerFriends.contains { $0.id == friend }
        guard areFriends, !blocked else { return nil }
        let friendFriends = await Set(world.friends(friend).map(\.id))
        let friendCircles = await Set(world.circles(friend).map(\.id))
        let now = world.now()
        var goals: [FriendProfileRules.GoalProgress] = []
        for goal in await world.goals(friend) {
            let entries = await world.entries(goal.id).filter(\.isShareable)
            goals.append(.init(goal: goal, snapshot: engine.snapshot(for: goal, entries: entries, asOf: now)))
        }
        return await FriendProfileRules.details(.init(
            viewer: viewer,
            friend: friend,
            areFriends: areFriends,
            blocked: blocked,
            hiddenFromViewer: hidden,
            hiddenFromFriend: hiddenFromFriend,
            viewerCircles: world.circles(viewer),
            friendCircleIDs: friendCircles,
            challenges: world.challenges(viewer),
            viewerFriends: viewerFriends,
            friendFriendIDs: friendFriends,
            unlocks: world.unlocks(friend),
            goals: goals,
            now: now
        ))
    }
}

public extension DevelopmentFixtures {
    /// The sample people as friends see them: each wears a frame and most a banner, and shows their Milo. Theo has no
    /// banner, so the default pattern is seen too. Fictional; no photo links, so nothing is fetched.
    static let sampleFriendProfiles: [FriendProfile] = sampleProfiles.enumerated().map { index, profile in
        let banners: [String?] = ["profilebanner:meadow", nil, "profilebanner:grove", "profilebanner:podpower"]
        let frames = ["profileframe:leaf", "profileframe:bloom", "profileframe:finisher", "profileframe:steadymonth"]
        return FriendProfile(
            id: profile.id, handle: profile.handle, displayName: profile.displayName, bio: profile.bio,
            equippedFrameID: frames[index % frames.count], equippedBannerID: banners[index % banners.count],
            showsMilo: profile.sharesMilo, miloAppearance: profile.miloAppearance
        )
    }

    /// Unlocks of the sample people with the visibility each chose. The private and the health-derived ones never show
    /// on a friend's profile; they are here so the walkthrough shows that they don't.
    static let sampleFriendAchievements: [UserID: [FriendAchievement]] = {
        let day: TimeInterval = 86_400
        var result: [UserID: [FriendAchievement]] = [:]
        for (index, id) in sampleMemberIDs.enumerated() {
            result[id] = [
                FriendAchievement(
                    achievementID: AchievementID.dayOne.rawValue, unlockedAt: referenceDate.addingTimeInterval(-20 * day),
                    visibility: .friends
                ),
                FriendAchievement(
                    achievementID: (index.isMultiple(of: 2) ? AchievementID.firstPod : .theEncourager).rawValue,
                    unlockedAt: referenceDate.addingTimeInterval(-Double(5 + index) * day), visibility: .friends
                ),
                FriendAchievement(
                    achievementID: AchievementID.lockedIn.rawValue, unlockedAt: referenceDate.addingTimeInterval(-3 * day),
                    visibility: .privateOnly
                ),
                FriendAchievement(
                    achievementID: AchievementID.roadRunner.rawValue, unlockedAt: referenceDate.addingTimeInterval(-2 * day),
                    visibility: .friends
                ),
            ]
        }
        return result
    }()
}
