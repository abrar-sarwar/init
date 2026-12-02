import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@Suite("Verified profile rewards in the app: claim, labels, retry")
@MainActor
struct VerifiedProfileRewardFeatureTests {
    private let now = DevelopmentFixtures.referenceDate
    private let circle = DevelopmentFixtures.memberCircles[0]
    private let banner = "profilebanner:steadyweek"

    private func unlock(_ id: AchievementID, ago: TimeInterval = 60) -> CircleAchievementUnlock {
        CircleAchievementUnlock(
            circleID: circle.id, achievementID: id, unlockedAt: now.addingTimeInterval(-ago), version: 1,
            evidence: CircleAchievementEvidence(memberCount: 3, daySpan: 7, version: 1)
        )
    }

    private func makeDependencies(
        unlocks: [CircleAchievementUnlock], remote: FakeRewardRemote, takingPart: Bool = true
    ) async -> AppDependencies {
        var deps = AppDependencies.preview
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        deps.circleCelebrations = InMemoryCircleCelebrationStore()
        deps.rewardInventory = InMemoryRewardInventoryStore()
        deps.rewardRemote = remote
        deps.circleAchievements = CachedCircleAchievementRepository(
            live: FakeCircleAchievementRemote(states: [CircleAchievementState(circleID: circle.id, unlocks: unlocks, fetchedAt: now)]),
            cache: InMemoryCircleAchievementCache()
        )
        if takingPart {
            for unlock in unlocks {
                await remote.takePart(circleID: circle.id, achievementID: unlock.achievementID.rawValue)
            }
        }
        return deps
    }

    @Test("A circle unlock the member took part in grants the banner through the server, it shows as owned and New, and is announced once")
    func grantedAndAnnounced() async throws {
        let remote = FakeRewardRemote()
        let deps = await makeDependencies(unlocks: [unlock(.circleSteadyWeek)], remote: remote)
        let celebrations = await CircleAchievementCenter(dependencies: deps).pending()
        let shown = try #require(celebrations.first)
        #expect(shown.memberRewardNames == ["Steady week banner"])
        #expect(await deps.rewardGrants.owned(for: deps.currentUserID).contains(banner))
        #expect(await deps.rewardGrants.newRewardIDs(for: deps.currentUserID).contains(banner))

        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        let entry = try #require(model.entries.first { $0.id == banner })
        #expect(entry.isOwned && entry.isNew && entry.audienceLabel == "Others can see this one")
        model.preview(entry)
        #expect(model.canWear)
        await model.wear()
        #expect(model.worn.bannerID == banner)

        // Asking again grants nothing a second time. A celebration that has not been seen yet (the app was closed before
        // it was shown) still names the banner the person owns; once it has been seen, nothing is announced again.
        let again = await CircleAchievementCenter(dependencies: deps).pending()
        #expect(again.first?.memberRewardNames == ["Steady week banner"])
        await deps.circleCelebrations.markSeen([shown.id], viewer: deps.currentUserID)
        #expect(await CircleAchievementCenter(dependencies: deps).pending().isEmpty)
        #expect(await deps.rewardInventory.inventory(for: deps.currentUserID).all.filter { $0.rewardID == banner }.count == 1)
        #expect(await remote.circleClaims.count == 1)
    }

    @Test("A member whose days the server does not count gets nothing, and the app does not grant it on its own")
    func serverRefuses() async {
        let remote = FakeRewardRemote()
        let deps = await makeDependencies(unlocks: [unlock(.circleSteadyWeek)], remote: remote, takingPart: false)
        let celebrations = await CircleAchievementCenter(dependencies: deps).pending()
        #expect(celebrations.first?.memberRewardNames.isEmpty == true)
        #expect(await deps.rewardGrants.owned(for: deps.currentUserID).isEmpty)
    }

    @Test("Offline the claim is retried on the next refresh, even after the celebration was seen")
    func offlineRetry() async {
        let remote = FakeRewardRemote(failFirst: 1)
        let deps = await makeDependencies(unlocks: [unlock(.circleSteadyWeek)], remote: remote)
        _ = await CircleAchievementCenter(dependencies: deps).pending()
        #expect(await deps.rewardGrants.owned(for: deps.currentUserID).isEmpty, "not owned while the server could not be reached")
        _ = await CircleAchievementCenter(dependencies: deps).pending()
        #expect(await deps.rewardGrants.owned(for: deps.currentUserID).contains(banner), "the retry granted it")
    }

    @Test("An old unlock noticed late is granted quietly: owned, not New")
    func oldIsQuiet() async {
        let remote = FakeRewardRemote()
        let deps = await makeDependencies(unlocks: [unlock(.circleSteadyWeek, ago: 10 * 86_400)], remote: remote)
        let celebrations = await CircleAchievementCenter(dependencies: deps).pending()
        #expect(celebrations.isEmpty)
        #expect(await deps.rewardGrants.owned(for: deps.currentUserID).contains(banner))
        #expect(await deps.rewardGrants.newRewardIDs(for: deps.currentUserID).isEmpty)
    }

    @Test("The sheet and the wardrobe's Profile section share one list with the same labels")
    func labelsAreConsistent() async throws {
        let deps = await makeDependencies(unlocks: [], remote: FakeRewardRemote())
        _ = await deps.rewardGrants.grant([.growthStage(4)], for: deps.currentUserID, now: now)
        let sheet = ProfileRewardsViewModel(dependencies: deps)
        await sheet.load()
        let wardrobe = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        await wardrobe.load()
        #expect(wardrobe.profileEntries.map(\.id) == sheet.entries.map(\.id))
        #expect(wardrobe.profileEntries.map(\.audienceLabel) == sheet.entries.map(\.audienceLabel))
        for entry in sheet.entries {
            let expected = entry.reward.source.kind == "growth" ? "Only you see this one" : "Others can see this one"
            #expect(entry.audienceLabel == expected, "\(entry.id)")
        }

        // Owned growth item: private; keeps rendering for the owner.
        let leaf = try #require(sheet.entries.first { $0.id == "profileframe:leaf" })
        sheet.preview(leaf)
        #expect(sheet.notice?.contains("Only you see this one") == true)
        await sheet.wear()
        #expect(sheet.worn.frameID == "profileframe:leaf", "the owner keeps wearing it")
        // The server never receives it.
        let stored = try await deps.profiles.profile(for: deps.currentUserID)
        #expect(stored.cosmetics.frameID == "profileframe:leaf", "the in-memory repository keeps the owner's copy")

        // Locked verified item: says what it takes and that others can see it.
        let locked = try #require(sheet.entries.first { $0.id == "profileframe:finisher" })
        sheet.preview(locked)
        #expect(sheet.notice?.contains("Others can see this one") == true && sheet.notice?.contains("locked") == true)
        #expect(!sheet.canWear)
    }

    @Test("A verified personal unlock grants its frame through the personal claim and shows up owned")
    func personalFrame() async throws {
        let remote = FakeRewardRemote(holding: ["challenge-finisher"])
        let deps = await makeDependencies(unlocks: [], remote: remote)
        let fresh = await deps.rewardGrants.grant([.achievementUnlocked(.challengeFinisher)], for: deps.currentUserID, now: now)
        #expect(fresh.map(\.rewardID).contains("profileframe:finisher"))
        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        let entry = try #require(model.entries.first { $0.id == "profileframe:finisher" })
        #expect(entry.isOwned && entry.isNew)
        // No double grant on a replay.
        let replay = await deps.rewardGrants.grant([.achievementUnlocked(.challengeFinisher)], for: deps.currentUserID, now: now)
        #expect(replay.isEmpty)
    }
}
