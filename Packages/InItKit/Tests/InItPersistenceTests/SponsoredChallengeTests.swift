import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing

@Suite("Sponsored challenges")
struct SponsoredChallengeTests {
    private func make() -> (LocalSponsoredChallengeRepository, LocalGoalRepository, SponsoredChallenge, Date) {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ch-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        let now = Date()
        let seed = DevelopmentFixtures.sampleSponsoredChallenges(now: now)
        return (LocalSponsoredChallengeRepository(store: store, goals: goals, seed: seed), goals, seed[1], now)
    }

    @Test("Joining is opt-in, idempotent, and creates a private personal goal")
    func join() async throws {
        let (repo, goals, challenge, now) = make()
        let user = UserID()
        let first = try await repo.join(challengeID: challenge.id, userID: user, now: now)
        let second = try await repo.join(challengeID: challenge.id, userID: user, now: now)
        #expect(first == second)
        #expect(await repo.participantCount(for: challenge.id) == 1)
        let goal = try await goals.goal(id: first.goalID)
        #expect(goal.visibility == .private)
        #expect(try await goals.goals(ownedBy: user).count == 1)
    }

    @Test("Rewards unlock only on verified completion and are issued exactly once")
    func redemption() async throws {
        let (repo, goals, challenge, now) = make()
        let user = UserID()
        await #expect(throws: SponsoredChallengeError.notJoined) { _ = try await repo.redeem(
            challengeID: challenge.id,
            userID: user,
            now: now
        ) }
        let participation = try await repo.join(challengeID: challenge.id, userID: user, now: now)
        await #expect(throws: SponsoredChallengeError.notComplete) { _ = try await repo.redeem(
            challengeID: challenge.id,
            userID: user,
            now: now
        ) }
        try await goals.record(ProgressEntry(goalID: participation.goalID, value: 10, recordedAt: now))
        let later = now.addingTimeInterval(60)
        let redeemed = try await repo.redeem(challengeID: challenge.id, userID: user, now: later)
        #expect(redeemed.rewardCode?.hasPrefix("INIT-") == true)
        await #expect(throws: SponsoredChallengeError.alreadyRedeemed) { _ = try await repo.redeem(
            challengeID: challenge.id,
            userID: user,
            now: later
        ) }
        // Another user's completion can't be borrowed.
        let other = UserID()
        _ = try await repo.join(challengeID: challenge.id, userID: other, now: now)
        await #expect(throws: SponsoredChallengeError.notComplete) { _ = try await repo.redeem(
            challengeID: challenge.id,
            userID: other,
            now: later
        )
        }
    }

    @Test("Sponsorship is never valid on sensitive categories, and sample sponsors are flagged fictional")
    func policy() async throws {
        let now = Date()
        for category in GoalCategory.allCases where category.isSensitiveByDefault {
            let bad = SponsoredChallenge(
                title: "x",
                summary: "",
                category: category,
                metric: .completion,
                targetValue: 1,
                startsAt: now,
                endsAt: now.addingTimeInterval(86_400),
                sponsor: Sponsor(name: "s", blurb: "")
            )
            #expect(!bad.isValid)
        }
        let samples = DevelopmentFixtures.sampleSponsoredChallenges(now: now)
        let allValid = samples.allSatisfy { $0.isValid }
        #expect(allValid)
        let allFictional = samples.compactMap { $0.sponsor }.allSatisfy { $0.isFictional }
        #expect(allFictional)
        let (repo, goals, challenge, _) = make()
        let user = UserID()
        let p = try await repo.join(challengeID: challenge.id, userID: user, now: now)
        try await repo.leave(challengeID: challenge.id, userID: user)
        #expect(await repo.participation(in: challenge.id, userID: user) == nil)
        #expect(try await goals.goal(id: p.goalID).isArchived, "history kept, goal archived")
    }
}
