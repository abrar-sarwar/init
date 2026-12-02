import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@Suite("The First Leaf, claimed")
@MainActor
struct FirstLeafSessionTests {
    @MainActor
    private struct World {
        let userID = UserID()
        let achievements = InMemoryAchievementRepository()
        let profiles: InMemoryProfileRepository

        init(appearance: MiloAppearance?) {
            let id = userID
            var profile = UserProfile(id: id, handle: "leafy", displayName: "Leafy", onboardingCompletedAt: Date())
            profile.miloAppearance = appearance
            profiles = InMemoryProfileRepository(profiles: [profile])
        }

        func session() async -> SessionController {
            var deps = AppDependencies.preview
            deps.currentUserID = userID
            deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: userID, email: "leafy@example.com", expiresAt: nil))
            deps.profiles = profiles
            deps.achievements = achievements
            let session = SessionController(dependencies: deps)
            await session.refresh()
            return session
        }
    }

    @Test("Someone who had Milo's leaf before it was a reward keeps it, and owns it in the wardrobe")
    func existingUserKeepsLeaf() async throws {
        // A saved look from an older build decodes with the leaf; one that never chose a look is nil.
        for appearance in [nil, MiloAppearance(colorID: "peach", headLeafID: "firstLeaf")] as [MiloAppearance?] {
            let world = World(appearance: appearance)
            let session = await world.session()
            #expect(!session.firstLeafPending, "no reveal for someone who already had it")
            #expect(await world.achievements.ownedCosmetics(for: world.userID).contains(FirstLeaf.reward))
            let stored = try await world.profiles.profile(for: world.userID)
            #expect(stored.miloAppearance?.headLeafID == "firstLeaf", "equipped, as it always was")
            if let appearance {
                #expect(stored.miloAppearance?.colorID == appearance.colorID, "nothing else about their look changed")
            }
        }
    }

    @Test("A new account has eligibility but no leaf until it is claimed, then owns and wears it, once")
    func newUserClaimsOnce() async throws {
        let world = World(appearance: MiloAppearance())
        await world.achievements.record(
            [EarnedAchievement(achievementID: .firstLeaf, earnedAt: Date(timeIntervalSince1970: 500))],
            for: world.userID
        )
        let session = await world.session()
        #expect(session.firstLeafPending, "the reveal is waiting")
        #expect(await !world.achievements.ownedCosmetics(for: world.userID).contains(FirstLeaf.reward))
        #expect(try await world.profiles.profile(for: world.userID).miloAppearance?.headLeafID == "none", "Milo starts bare")

        await session.claimFirstLeaf()
        #expect(!session.firstLeafPending)
        #expect(session.firstLeafRevision == 1)
        #expect(await world.achievements.ownedCosmetics(for: world.userID).contains(FirstLeaf.reward))
        #expect(try await world.profiles.profile(for: world.userID).miloAppearance?.headLeafID == "firstLeaf")

        // Claiming again, or replaying the reveal, changes nothing.
        await session.claimFirstLeaf()
        let earned = await world.achievements.earned(for: world.userID).filter { $0.achievementID == .firstLeaf }
        #expect(earned.count == 1, "unlocked exactly once")
        #expect(earned.first?.earnedAt == Date(timeIntervalSince1970: 500), "and keeps its first date")
        #expect(await world.achievements.ownedCosmetics(for: world.userID).filter { $0 == FirstLeaf.reward }.count == 1)
    }

    @Test("It survives relaunch: owned, equipped and no second reveal")
    func survivesRelaunch() async {
        let world = World(appearance: MiloAppearance())
        await world.achievements.record([EarnedAchievement(achievementID: .firstLeaf, earnedAt: Date())], for: world.userID)
        await world.session().claimFirstLeaf()
        // A fresh session over the same stores is a relaunched app.
        let relaunched = await world.session()
        #expect(!relaunched.firstLeafPending)
        #expect(relaunched.profile?.miloAppearance?.headLeafID == "firstLeaf")
        #expect(await world.achievements.ownedCosmetics(for: world.userID).contains(FirstLeaf.reward))
    }

    @Test("An interrupted reveal comes back: eligible, not claimed, after a relaunch")
    func interruptedRevealReturns() async {
        let world = World(appearance: MiloAppearance())
        await world.achievements.record([EarnedAchievement(achievementID: .firstLeaf, earnedAt: Date())], for: world.userID)
        _ = await world.session()
        let relaunched = await world.session()
        #expect(relaunched.firstLeafPending, "skipping or abandoning the tour doesn't lose the reward")
    }
}
