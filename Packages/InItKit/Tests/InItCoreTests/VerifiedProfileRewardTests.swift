import Foundation
import InItCore
import InItFixtures
import Testing

/// Frames and banners other people see must be backed by something the server verifies (migration 0027, ADR 0024).
@Suite("Verified profile rewards: catalog")
struct VerifiedProfileRewardCatalogTests {
    private let catalog = RewardCatalog.standard

    @Test("Every profile reward has requirement and preview copy, a kind-matching id and an item id")
    func integrity() {
        for reward in catalog.profileRewards {
            #expect(!reward.requirement.isEmpty && !reward.previewCopy.isEmpty, "\(reward.id) has words")
            let prefix = reward.kind == .profileFrame ? "profileframe:" : "profilebanner:"
            #expect(reward.id == prefix + reward.itemID, "\(reward.id)")
            #expect(reward.grantKey() == "grant:\(reward.id):\(reward.source.key)")
        }
        #expect(Set(catalog.profileRewards.map(\.id)).count == catalog.profileRewards.count, "no duplicate ids")
    }

    @Test("Verified rewards name an achievement that exists, and say what it takes")
    func sourcesExist() throws {
        let verified = catalog.profileRewards.filter(\.isShownToOthers)
        #expect(verified.count == 4)
        for reward in verified {
            switch reward.source {
            case let .achievement(id):
                let definition = try #require(AchievementCatalog.definition(id), "\(reward.id)")
                #expect(definition.serverEligible && !definition.healthDerived, "\(reward.id) needs a server-checked, non-health source")
                #expect(reward.requirement.hasPrefix(definition.title), "\(reward.id) says which achievement")
            case let .circleAchievement(id):
                let definition = try #require(CircleAchievementCatalog.definition(id), "\(reward.id)")
                #expect(reward.requirement.contains("three"), "\(reward.id) states the participation threshold")
                #expect(definition.minimumMembers >= 2)
            default:
                Issue.record("\(reward.id) cannot be shown to others without a server-verifiable source")
            }
        }
    }

    @Test("First Pod and Day One Crew, which one person can earn alone, back nothing others see")
    func nothingCheap() {
        for id in [AchievementID.firstPod, .dayOneCrew, .firstCircle] {
            #expect(catalog.rewards(forAchievement: id).allSatisfy { !$0.isShownToOthers })
        }
        #expect(catalog.profileRewards.filter(\.isShownToOthers).allSatisfy { reward in
            if case let .achievement(id) = reward.source {
                return id == .podPower || id == .challengeFinisher
            }
            return true
        })
    }

    @Test("Growth frames and banners are labelled private to the owner; verified ones say others can see them")
    func labels() {
        for reward in catalog.profileRewards {
            if case .milestone = reward.source {
                #expect(!reward.isShownToOthers && reward.audienceLabel == "Only you see this one", "\(reward.id)")
            } else {
                #expect(reward.isShownToOthers && reward.audienceLabel == "Others can see this one", "\(reward.id)")
            }
        }
        #expect(catalog.definition("hat:crown")?.audienceLabel == nil, "wardrobe items have no profile audience")
    }

    @Test("A circle reward's key is the one the server derives, and personal rewards of a circle id never match claim_reward")
    func circleKey() throws {
        let banner = try #require(catalog.definition("profilebanner:steadyweek"))
        #expect(banner.grantKey() == "grant:profilebanner:steadyweek:achievement:circle-steady-week")
        #expect(banner.source.kind == "achievement" && banner.source.reference == "circle-steady-week")
        #expect(catalog.rewards(forCircleAchievement: AchievementID("circle-steady-week")).map(\.id) == ["profilebanner:steadyweek"])
        #expect(catalog.rewards(forAchievement: AchievementID("circle-steady-week")).isEmpty, "not reachable as a personal unlock")
    }
}

@Suite("Verified profile rewards: grant paths")
struct VerifiedProfileRewardGrantTests {
    let user = UserID()
    let circle = CircleID()
    let otherCircle = CircleID()
    let now = Date(timeIntervalSince1970: 1_796_288_400)
    let week = AchievementID("circle-steady-week")

    private func service(remote: (any RewardRemoteSyncing)?) -> (RewardGrantService, InMemoryRewardInventoryStore) {
        let store = InMemoryRewardInventoryStore()
        return (RewardGrantService(achievements: InMemoryAchievementRepository(), inventory: store, remote: remote), store)
    }

    @Test("The server confirms a participating member: granted once, verified, New, and never twice from another circle")
    func grantsOnce() async {
        let remote = FakeRewardRemote()
        await remote.takePart(circleID: circle, achievementID: week.rawValue)
        await remote.takePart(circleID: otherCircle, achievementID: week.rawValue)
        let (grants, store) = service(remote: remote)
        let first = await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now)
        #expect(first.map(\.rewardID) == ["profilebanner:steadyweek"] && first.first?.verified == true && first.first?.isNew == true)
        #expect(await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now).isEmpty)
        #expect(await grants.grantCircleMemberRewards(achievement: week, circleID: otherCircle, for: user, now: now).isEmpty)
        #expect(await store.inventory(for: user).all.count == 1, "one row per reward")
        #expect(await remote.circleClaims.count == 1, "an owned reward is not asked for again")
    }

    @Test("The celebration can name a banner that an earlier pass already granted, and only for someone who owns it")
    func ownedCircleMemberRewardsAreNamedEvenWhenGrantedEarlier() async {
        let remote = FakeRewardRemote()
        await remote.takePart(circleID: circle, achievementID: week.rawValue)
        let (grants, _) = service(remote: remote)
        #expect(await grants.ownedCircleMemberRewards(achievement: week, for: user).isEmpty, "nothing owned before the grant")
        _ = await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now)
        // A later pass grants nothing new (the app was closed before the celebration), yet the banner is still owned.
        #expect(await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now).isEmpty)
        #expect(await grants.ownedCircleMemberRewards(achievement: week, for: user).map(\.id) == ["profilebanner:steadyweek"])
        #expect(await grants.ownedCircleMemberRewards(achievement: week, for: UserID(UUID())).isEmpty, "someone who took no part owns none")
    }

    @Test("Never granted on the device's word: a refusal grants nothing, and neither does an unknown achievement")
    func serverMustAgree() async throws {
        let remote = FakeRewardRemote()
        let (grants, store) = service(remote: remote)
        #expect(await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now).isEmpty)
        #expect(await grants.grantCircleMemberRewards(achievement: AchievementID("circle-days-25"), circleID: circle, for: user, now: now)
            .isEmpty)
        #expect(await store.inventory(for: user).all.isEmpty)
        // The personal door never confirms a circle reward either.
        let held = FakeRewardRemote(holding: ["circle-steady-week"])
        let answer = try await held.claim(
            rewardID: "profilebanner:steadyweek", grantKey: "grant:profilebanner:steadyweek:achievement:circle-steady-week"
        )
        #expect(answer == .rejected)
    }

    @Test("Offline: nothing is granted, then the retry grants it")
    func offlineRetry() async {
        let remote = FakeRewardRemote(failFirst: 1)
        await remote.takePart(circleID: circle, achievementID: week.rawValue)
        let (grants, store) = service(remote: remote)
        #expect(await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now).isEmpty)
        #expect(await store.inventory(for: user).all.isEmpty, "not owned while the claim could not reach the server")
        let retry = await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now)
        #expect(retry.map(\.rewardID) == ["profilebanner:steadyweek"])
    }

    @Test("Quiet replays are recorded as seen; without a backend the on-device store decides and the grant is unverified")
    func quietAndDevelopment() async {
        let (grants, store) = service(remote: nil)
        let quiet = await grants.grantCircleMemberRewards(
            achievement: AchievementID("circle-steady-month"), circleID: circle, for: user, now: now, quiet: true
        )
        #expect(quiet.map(\.rewardID) == ["profileframe:steadymonth"] && quiet.first?.isNew == false && quiet.first?.verified == false)
        #expect(await store.inventory(for: user).newRewardIDs.isEmpty)
    }

    @Test("A verified personal unlock grants its frame or banner next to its wardrobe reward, only when the server confirms")
    func personalVerified() async {
        let confirming = FakeRewardRemote(holding: ["challenge-finisher", "pod-power"])
        let (grants, _) = service(remote: confirming)
        let fresh = await grants.grant([.achievementUnlocked(.challengeFinisher), .achievementUnlocked(.podPower)], for: user, now: now)
        #expect(Set(fresh.map(\.rewardID)) == [
            "background:night", "profileframe:finisher", "accessory:podpin", "profilebanner:podpower",
        ])
        #expect(fresh.allSatisfy { $0.verified })
        let (refused, store) = service(remote: FakeRewardRemote())
        #expect(await refused.grant([.achievementUnlocked(.podPower)], for: user, now: now).isEmpty)
        #expect(await store.inventory(for: user).all.isEmpty)
    }

    @Test("Without the circle claim door a remote never confirms a circle reward")
    func defaultRemoteRejects() async {
        struct PersonalOnly: RewardRemoteSyncing {
            func claim(rewardID _: String, grantKey _: String) async throws -> RewardClaimResult {
                .granted
            }

            func fetchOwned() async throws -> Set<String> {
                []
            }
        }
        let (grants, _) = service(remote: PersonalOnly())
        #expect(await grants.grantCircleMemberRewards(achievement: week, circleID: circle, for: user, now: now).isEmpty)
    }
}
