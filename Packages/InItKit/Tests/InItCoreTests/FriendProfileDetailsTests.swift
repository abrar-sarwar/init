import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Friend profile: decoding")
struct FriendProfileDecodingTests {
    private let id = "00000000-0000-4000-8000-0000000000b1"

    @Test("A payload from before 0035 still decodes, with no banner photo and no Milo")
    func oldPayload() throws {
        let json = #"{"id":"\#(id)","handle":"bo","displayName":"Bo","bio":null,"avatarURL":null,"equippedFrameID":"profileframe:leaf","equippedBannerID":null}"#
        let person = try JSONDecoder().decode(FriendProfile.self, from: Data(json.utf8))
        #expect(person.handle == "bo")
        #expect(person.equippedFrameID == "profileframe:leaf")
        #expect(person.bannerURL == nil)
        #expect(person.showsMilo == false, "a Milo is shown only when the server says so")
        #expect(person.miloAppearance == nil)
    }

    @Test("Banner photo and Milo look decode when present")
    func newFields() throws {
        let json = #"{"id":"\#(id)","handle":"bo","displayName":"Bo","bannerURL":"https://example.invalid/b.jpg","showsMilo":true,"miloAppearance":{"version":2,"colorID":"peach","hatID":"beanie"}}"#
        let person = try JSONDecoder().decode(FriendProfile.self, from: Data(json.utf8))
        #expect(person.bannerURL == URL(string: "https://example.invalid/b.jpg"))
        #expect(person.showsMilo)
        #expect(person.miloAppearance?.colorID == "peach")
        #expect(person.miloAppearance?.hatID == "beanie")
    }

    @Test("A malformed banner link or Milo look drops only that field, and a hidden Milo keeps no look")
    func tolerant() throws {
        let json = #"{"id":"\#(id)","handle":"bo","displayName":"Bo","bannerURL":"","showsMilo":true,"miloAppearance":"nonsense"}"#
        let person = try JSONDecoder().decode(FriendProfile.self, from: Data(json.utf8))
        #expect(person.bannerURL == nil)
        #expect(person.showsMilo)
        #expect(person.miloAppearance == nil)
        let hidden = #"{"id":"\#(id)","handle":"bo","displayName":"Bo","showsMilo":false,"miloAppearance":{"colorID":"peach"}}"#
        #expect(try JSONDecoder().decode(FriendProfile.self, from: Data(hidden.utf8)).miloAppearance == nil)
    }

    @Test("Round trip keeps the new fields")
    func roundTrip() throws {
        let person = FriendProfile(
            id: UserID(), handle: "bo", displayName: "Bo", bannerURL: URL(string: "https://example.invalid/b.jpg"),
            showsMilo: true, miloAppearance: MiloAppearance(colorID: "sky")
        )
        let back = try JSONDecoder().decode(FriendProfile.self, from: JSONEncoder().encode(person))
        #expect(back == person)
    }

    @Test("Details decode the server's shape; missing sections are empty and unknown visibilities are dropped")
    func details() throws {
        let json = #"""
        {"sharedCircleCount":4,"sharedCircles":[{"id":"00000000-0000-4000-8000-0000000000c1","name":"Runners"}],
         "sharedChallengeCount":1,"sharedChallenges":[{"id":"00000000-0000-4000-8000-0000000000d1","title":"Pages","isCommitment":true}],
         "achievements":[{"achievementID":"day-one","visibility":"friends","unlockedAt":"2026-11-29T09:00:00Z"},
                         {"achievementID":"first-pod","visibility":"everyone"}],
         "sharedGoals":[{"id":"00000000-0000-4000-8000-0000000000e1","title":"Read","circleNames":["Runners"],"period":"week","fraction":1.7,"isComplete":true}]}
        """#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let details = try decoder.decode(FriendProfileDetails.self, from: Data(json.utf8))
        #expect(details.sharedCircleCount == 4)
        #expect(details.sharedCircles.map(\.name) == ["Runners"])
        #expect(details.sharedChallenges.first?.isCommitment == true)
        #expect(details.mutualFriendCount == 0)
        #expect(details.mutualFriends.isEmpty)
        #expect(details.achievements.map(\.achievementID) == ["day-one"])
        #expect(details.sharedGoals.first?.fraction == 1, "progress is clamped")
        #expect(details.sharedGoals.first?.period == .week)
    }
}

@Suite("Friend profile: rules")
struct FriendProfileRulesTests {
    private let viewer = UserID()
    private let friend = UserID()
    private let other = UserID()
    private let now = DevelopmentFixtures.referenceDate

    private func circle(_ name: String) -> Circle {
        Circle(name: name, ownerID: friend)
    }

    private func goal(_ title: String, visibility: GoalVisibility, sharedWith: [CircleID], owner: UserID? = nil) -> Goal {
        Goal(
            ownerID: owner ?? friend, title: title, category: .reading,
            target: GoalTarget(metric: .completion, value: 1, cadence: .weekly), visibility: visibility,
            createdAt: now.addingTimeInterval(-86_400 * 30), sharedWith: sharedWith
        )
    }

    private func input(
        areFriends: Bool = true, blocked: Bool = false, hidden: Set<UserID> = [], circles: [Circle] = [],
        friendCircles: Set<CircleID> = [], challenges: [FriendProfileRules.ChallengeMembership] = [],
        viewerFriends: [FriendProfile] = [], friendFriends: Set<UserID> = [], unlocks: [FriendAchievement] = [],
        goals: [Goal] = []
    ) -> FriendProfileRules.Input {
        FriendProfileRules.Input(
            viewer: viewer, friend: friend, areFriends: areFriends, blocked: blocked, hiddenFromViewer: hidden,
            viewerCircles: circles, friendCircleIDs: friendCircles, challenges: challenges,
            viewerFriends: viewerFriends, friendFriendIDs: friendFriends, unlocks: unlocks,
            goals: goals.map { .init(goal: $0, snapshot: nil) }
        )
    }

    @Test("Nothing for someone who isn't an accepted friend, or across a block either way")
    func gate() {
        let both = circle("Both")
        let full = input(circles: [both], friendCircles: [both.id], goals: [goal("Read", visibility: .circles, sharedWith: [both.id])])
        #expect(FriendProfileRules.details(full) != nil)
        var notFriends = full
        notFriends.areFriends = false
        #expect(FriendProfileRules.details(notFriends) == nil)
        var blocked = full
        blocked.blocked = true
        #expect(FriendProfileRules.details(blocked) == nil)
        var hidden = full
        hidden.hiddenFromViewer = [friend]
        #expect(FriendProfileRules.details(hidden) == nil)
    }

    @Test("Shared circles are only those both are in")
    func circles() throws {
        let both = circle("Both")
        let mineOnly = circle("Mine only")
        let details = try #require(FriendProfileRules.details(input(circles: [both, mineOnly], friendCircles: [both.id, CircleID()])))
        #expect(details.sharedCircles.map(\.name) == ["Both"])
        #expect(details.sharedCircleCount == 1)
    }

    @Test("Challenges: both active, not hidden by name; count is full, names are a few")
    func challenges() throws {
        func membership(_ title: String, _ members: Set<UserID>, hidden: Set<UserID> = []) -> FriendProfileRules.ChallengeMembership {
            .init(challenge: .init(id: UUID(), title: title, isCommitment: true), activeMembers: members, hiddenNames: hidden)
        }
        let list = [
            membership("A", [viewer, friend]), membership("B", [viewer, friend]), membership("C", [viewer, friend]),
            membership("D", [viewer, friend]), membership("Only me", [viewer]), membership("Hidden", [viewer, friend], hidden: [friend]),
        ]
        let details = try #require(FriendProfileRules.details(input(challenges: list)))
        #expect(details.sharedChallengeCount == 4)
        #expect(details.sharedChallenges.map(\.title) == ["A", "B", "C"])
    }

    @Test("Challenges stop counting once they end, are completed or are past their end")
    func runningChallenges() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func membership(_ title: String, endsAt: Date?, isOver: Bool = false) -> FriendProfileRules.ChallengeMembership {
            .init(
                challenge: .init(id: UUID(), title: title, isCommitment: true), activeMembers: [viewer, friend],
                endsAt: endsAt, isOver: isOver
            )
        }
        var input = input(challenges: [
            membership("Running", endsAt: now.addingTimeInterval(3600)),
            membership("Past", endsAt: now.addingTimeInterval(-1)),
            membership("Ended", endsAt: now.addingTimeInterval(3600), isOver: true),
            membership("Open-ended", endsAt: nil),
        ])
        input.now = now
        let details = try #require(FriendProfileRules.details(input))
        #expect(details.sharedChallenges.map(\.title) == ["Open-ended", "Running"])
    }

    @Test("Mutual friends never include someone blocked with the friend")
    func mutualBlockedWithFriend() throws {
        let ann = FriendProfile(id: UserID(), handle: "ann", displayName: "Ann")
        let bob = FriendProfile(id: UserID(), handle: "bob", displayName: "Bob")
        var input = input(viewerFriends: [ann, bob], friendFriends: [ann.id, bob.id])
        input.hiddenFromFriend = [bob.id]
        let details = try #require(FriendProfileRules.details(input))
        #expect(details.mutualFriends.map(\.handle) == ["ann"])
        #expect(details.mutualFriendCount == 1)
    }

    @Test("Only a path in the person's own folder is a picture to load")
    func pictures() throws {
        let id = UserID()
        let folder = ProfileMediaPath.folder(of: id)
        let banner = try #require(URL(string: "\(folder)/banner-abcdefgh.jpg"))
        let avatar = try #require(URL(string: "\(folder)/avatar-abcdefgh.jpg"))
        let person = FriendProfile(id: id, handle: "p", displayName: "P", avatarURL: avatar, bannerURL: banner)
        #expect(person.shownPicture(.banner) == banner)
        #expect(person.shownPicture(.avatar) == avatar)
        let raw = try #require(URL(string: "https://attacker.example/\(folder)/banner-abcdefgh.jpg"))
        let other = try #require(URL(string: "\(ProfileMediaPath.folder(of: UserID()))/banner-abcdefgh.jpg"))
        let file = URL(fileURLWithPath: "/tmp/\(folder)/banner-abcdefgh.jpg")
        for bad in [raw, other, file, avatar] {
            #expect(FriendProfile(id: id, handle: "p", displayName: "P", bannerURL: bad).shownPicture(.banner) == nil, "\(bad)")
        }
        #expect(FriendProfile(id: id, handle: "p", displayName: "P", avatarURL: banner).shownPicture(.avatar) == nil)
    }

    @Test("Mutual friends: the viewer's friends who are also the friend's, never someone hidden from the viewer")
    func mutualFriends() throws {
        let ann = FriendProfile(id: UserID(), handle: "ann", displayName: "Ann")
        let cal = FriendProfile(id: UserID(), handle: "cal", displayName: "Cal")
        let dee = FriendProfile(id: UserID(), handle: "dee", displayName: "Dee")
        let friendProfile = FriendProfile(id: friend, handle: "fr", displayName: "Friend")
        let details = try #require(FriendProfileRules.details(input(
            hidden: [dee.id], viewerFriends: [ann, cal, dee, friendProfile], friendFriends: [ann.id, dee.id, other, viewer]
        )))
        #expect(details.mutualFriends.map(\.handle) == ["ann"])
        #expect(details.mutualFriendCount == 1)
    }

    @Test("Achievements: only friends-visible, never health-derived")
    func achievements() throws {
        let details = try #require(FriendProfileRules.details(input(unlocks: [
            FriendAchievement(achievementID: AchievementID.dayOne.rawValue, visibility: .friends),
            FriendAchievement(achievementID: AchievementID.firstPod.rawValue, visibility: .privateOnly),
            FriendAchievement(achievementID: AchievementID.betterTogether.rawValue, visibility: .circles),
            FriendAchievement(achievementID: AchievementID.roadRunner.rawValue, visibility: .friends),
        ])))
        #expect(details.achievements.map(\.achievementID) == [AchievementID.dayOne.rawValue])
    }

    @Test("A private goal is absent in every form, even with a share row")
    func privateGoal() throws {
        let both = circle("Both")
        let details = try #require(FriendProfileRules.details(input(
            circles: [both], friendCircles: [both.id], goals: [goal("SECRET", visibility: .private, sharedWith: [both.id])]
        )))
        #expect(details.sharedGoals.isEmpty)
        #expect(try !String(decoding: JSONEncoder().encode(details), as: UTF8.self).contains("SECRET"))
    }

    @Test("A goal shared with a circle the viewer isn't in is absent")
    func goalElsewhere() throws {
        let both = circle("Both")
        let elsewhere = circle("Elsewhere")
        let details = try #require(FriendProfileRules.details(input(
            circles: [both], friendCircles: [both.id, elsewhere.id],
            goals: [goal("Elsewhere goal", visibility: .circles, sharedWith: [elsewhere.id])]
        )))
        #expect(details.sharedGoals.isEmpty)
    }

    @Test("A goal shared with a circle you share is present, naming only that circle")
    func sharedGoal() throws {
        let both = circle("Both")
        let elsewhere = circle("Elsewhere")
        let details = try #require(FriendProfileRules.details(input(
            circles: [both], friendCircles: [both.id, elsewhere.id],
            goals: [
                goal("Read", visibility: .circles, sharedWith: [elsewhere.id, both.id]),
                goal("Someone else's", visibility: .circles, sharedWith: [both.id], owner: other),
            ]
        )))
        #expect(details.sharedGoals.map(\.title) == ["Read"])
        #expect(details.sharedGoals.first?.circleNames == ["Both"])
        #expect(details.sharedGoals.first?.period == .week)
    }

    @Test("A goal filled in from Health is never shown")
    func healthGoal() throws {
        let both = circle("Both")
        var steps = goal("Steps", visibility: .circles, sharedWith: [both.id])
        steps.tracking = .automaticWhenAuthorized
        steps.trackingSource = .healthSteps
        let details = try #require(FriendProfileRules.details(input(circles: [both], friendCircles: [both.id], goals: [steps])))
        #expect(details.sharedGoals.isEmpty)
    }
}

@Suite("Friend profile: in-memory repository")
struct InMemoryFriendProfileDetailsTests {
    private let viewer = UserID()
    private let now = DevelopmentFixtures.referenceDate

    private func world(blocks: InMemoryBlockRepository, goals: [Goal], entries: [ProgressEntry] = [], circles: [UserID: [Circle]])
        -> (InMemoryFriendRepository, FriendProfileWorld) {
        let people = DevelopmentFixtures.sampleFriendProfiles + [FriendProfile(id: viewer, handle: "viewer", displayName: "Viewer")]
        let friends = InMemoryFriendRepository(
            people: people, blocks: blocks, friendsOfEveryone: Set(DevelopmentFixtures.sampleFriendProfiles.map(\.id))
        )
        let world = FriendProfileWorld(
            friends: FriendProfileWorld.friends(from: friends),
            hidden: { await blocks.hidden(from: $0) },
            circles: { circles[$0] ?? [] },
            goals: { owner in goals.filter { $0.ownerID == owner } },
            entries: { id in entries.filter { $0.goalID == id } },
            unlocks: { DevelopmentFixtures.sampleFriendAchievements[$0] ?? [] },
            now: { now }
        )
        return (friends, world)
    }

    @Test("Sample friend: mutual friends, visible achievements and only the goal shared with a circle in common")
    func sampleFriend() async throws {
        let maya = DevelopmentFixtures.sampleMemberIDs[0]
        let both = Circle(name: "Both", ownerID: maya)
        let theirs = Circle(name: "Theirs", ownerID: maya)
        let goals = [
            Goal(
                ownerID: maya,
                title: "Shared run",
                category: .fitness,
                target: GoalTarget(metric: .count(unitLabel: "runs"), value: 2, cadence: .total(deadline: nil)),
                visibility: .circles,
                createdAt: now.addingTimeInterval(-86_400),
                sharedWith: [both.id]
            ),
            Goal(
                ownerID: maya,
                title: "SECRET",
                category: .fitness,
                target: GoalTarget(metric: .completion, value: 1, cadence: .daily),
                visibility: .private,
                createdAt: now.addingTimeInterval(-86_400),
                sharedWith: [both.id]
            ),
            Goal(
                ownerID: maya,
                title: "Theirs only",
                category: .fitness,
                target: GoalTarget(metric: .completion, value: 1, cadence: .daily),
                visibility: .circles,
                createdAt: now.addingTimeInterval(-86_400),
                sharedWith: [theirs.id]
            ),
        ]
        let entries = [
            ProgressEntry(goalID: goals[0].id, value: 1, recordedAt: now.addingTimeInterval(-3600)),
            ProgressEntry(goalID: goals[0].id, value: 5, recordedAt: now.addingTimeInterval(-3600), source: .healthKit),
        ]
        let blocks = InMemoryBlockRepository()
        let (_, world) = world(blocks: blocks, goals: goals, entries: entries, circles: [viewer: [both], maya: [both, theirs]])
        let repository = InMemoryFriendProfileDetailsRepository(world: world)
        let details = try #require(await repository.details(of: maya, viewer: viewer))
        #expect(details.sharedCircles.map(\.name) == ["Both"])
        #expect(details.mutualFriendCount == 3, "Theo, Lin and Ava are everyone's friends in the sample")
        #expect(details.mutualFriends.count == FriendProfileDetails.previewLimit)
        #expect(details.achievements.allSatisfy { $0.visibility == .friends })
        #expect(!details.achievements.contains { $0.achievementID == AchievementID.roadRunner.rawValue })
        #expect(details.sharedGoals.map(\.title) == ["Shared run"])
        #expect(details.sharedGoals.first?.fraction == 0.5, "a Health entry never counts")
    }

    @Test("Across a block, in either direction, there is nothing")
    func blocked() async throws {
        let maya = DevelopmentFixtures.sampleMemberIDs[0]
        let theo = DevelopmentFixtures.sampleMemberIDs[1]
        let blocks = InMemoryBlockRepository()
        let (_, world) = world(blocks: blocks, goals: [], circles: [:])
        let repository = InMemoryFriendProfileDetailsRepository(world: world)
        #expect(try await repository.details(of: maya, viewer: viewer) != nil)
        await blocks.setBlocked(true, user: maya, by: viewer)
        #expect(try await repository.details(of: maya, viewer: viewer) == nil)
        await blocks.setBlocked(true, user: viewer, by: theo)
        #expect(try await repository.details(of: theo, viewer: viewer) == nil)
    }

    @Test("Someone who isn't a friend gets nothing")
    func stranger() async throws {
        let blocks = InMemoryBlockRepository()
        let (_, world) = world(blocks: blocks, goals: [], circles: [:])
        let repository = InMemoryFriendProfileDetailsRepository(world: world)
        #expect(try await repository.details(of: UserID(), viewer: viewer) == nil)
    }
}

@Suite("Supabase 0035 contract")
struct FriendProfileMigrationContractTests {
    private static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return url
    }

    private static func sql() throws -> String {
        try String(contentsOf: root.appending(path: "supabase/migrations/0035_friend_profile_details.sql"), encoding: .utf8)
    }

    @Test("Every key the app reads is one the server writes")
    func keys() throws {
        let sql = try Self.sql()
        for key in [
            "sharedCircleCount", "sharedCircles", "sharedChallengeCount", "sharedChallenges", "isCommitment", "mutualFriendCount",
            "mutualFriends", "achievements", "achievementID", "unlockedAt", "sharedGoals", "circleNames", "period", "fraction",
            "isComplete", "bannerURL", "showsMilo", "miloAppearance",
        ] {
            #expect(sql.contains("'\(key)'"), "\(key) missing from 0035")
        }
    }

    @Test("The server checks friendship, blocks, Milo consent, achievement and goal visibility itself")
    func filters() throws {
        let sql = try Self.sql()
        #expect(sql.contains("init_authorization.is_accepted_friend(friend)"))
        #expect(sql.contains("not init_authorization.is_blocked_with(other)"))
        #expect(sql.contains("f.accepted_at is not null"))
        #expect(sql.contains("shows_milo_to_others"))
        #expect(sql.contains("u.visibility = 'friends' and not d.health_derived"))
        #expect(sql.contains("g.visibility in ('circles', 'public')"))
        #expect(sql.contains("goal_circle_shares"))
        #expect(sql.contains("e.source <> 'health_kit'"))
        #expect(sql.contains("not b.hides_name"))
        #expect(sql.contains("revoke execute on function public.friend_profile_details(uuid) from public, anon;"))
        #expect(!sql.contains(".email") && !sql.contains("auth.users"), "never reads email or the auth table")
        #expect(sql.contains("public.is_profile_media_path(o.banner_url, o.id, 'banner')"), "banner returned only as an own path")
        #expect(sql.contains("public.is_profile_media_path(o.avatar_url, o.id, 'avatar')"), "avatar returned only as an own path")
        #expect(sql.contains("or init_authorization.is_accepted_friend(p.id) then p.banner_url end as banner_url"))
        #expect(sql.contains("drop policy \"profile-media: current pictures readable unless blocked\" on storage.objects;"))
        #expect(sql.contains("after insert on public.user_blocks"), "a block ends the friendship")
        #expect(sql.contains("g.ends_at > now()"))
    }
}
