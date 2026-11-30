import Foundation
import InItCore

/// Development challenge store. Completion is verified here from the goal repository's entries,
/// never trusted from the caller, and rewards are issued once per participant.
public actor LocalChallengeRepository: ChallengeRepository {
    struct Persisted: Codable, Sendable {
        var challenges: [Challenge] = []
        var participations: [ChallengeParticipation] = []
    }

    private let store: LocalStore
    private let goals: any GoalRepository
    private let engine = ProgressionEngine()
    private let seed: [Challenge]
    private var data: Persisted?

    public init(store: LocalStore, goals: any GoalRepository, seed: [Challenge] = []) {
        self.store = store
        self.goals = goals
        self.seed = seed.filter(\.isValid)
    }

    private func loaded() async -> Persisted {
        if let data {
            return data
        }
        var value = await store.load(Persisted.self, key: "challenges") ?? Persisted()
        if let data {
            return data
        }
        if value.challenges.isEmpty, !seed.isEmpty {
            value.challenges = seed
            await store.save(value, key: "challenges")
        }
        data = value
        return value
    }

    private func persist(_ value: Persisted) async {
        data = value
        await store.save(value, key: "challenges")
    }

    public func challenges() async throws -> [Challenge] {
        await loaded().challenges.sorted { $0.endsAt < $1.endsAt }
    }

    public func participation(in challengeID: ChallengeID, userID: UserID) async -> ChallengeParticipation? {
        await loaded().participations.first { $0.challengeID == challengeID && $0.userID == userID }
    }

    public func participantCount(for challengeID: ChallengeID) async -> Int {
        await loaded().participations.filter { $0.challengeID == challengeID }.count
    }

    public func join(challengeID: ChallengeID, userID: UserID, now: Date) async throws -> ChallengeParticipation {
        var value = await loaded()
        if let existing = value.participations.first(where: { $0.challengeID == challengeID && $0.userID == userID }) {
            return existing
        }
        guard let challenge = value.challenges.first(where: { $0.id == challengeID }) else { throw RepositoryError.notFound }
        guard challenge.isOpen(at: now) else { throw ChallengeError.closed }
        let goal = challenge.makeGoal(ownerID: userID, now: now)
        try await goals.save(goal)
        let participation = ChallengeParticipation(
            challengeID: challengeID,
            userID: userID,
            goalID: goal.id,
            joinedAt: now,
            redeemedAt: nil,
            rewardCode: nil
        )
        value = await loaded()
        value.participations.append(participation)
        await persist(value)
        return participation
    }

    public func leave(challengeID: ChallengeID, userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.participations.firstIndex(where: { $0.challengeID == challengeID && $0.userID == userID }) else { return }
        let participation = value.participations.remove(at: index)
        await persist(value)
        if var goal = try? await goals.goal(id: participation.goalID) {
            goal.isArchived = true
            try? await goals.save(goal)
        }
    }

    public func redeem(challengeID: ChallengeID, userID: UserID, now: Date) async throws -> ChallengeParticipation {
        let value = await loaded()
        guard let challenge = value.challenges.first(where: { $0.id == challengeID }) else { throw RepositoryError.notFound }
        guard challenge.reward != nil else { throw ChallengeError.noReward }
        guard let current = value.participations.first(where: { $0.challengeID == challengeID && $0.userID == userID })
        else { throw ChallengeError.notJoined }
        guard current.redeemedAt == nil else { throw ChallengeError.alreadyRedeemed }
        // Verify completion from stored entries, not from anything the caller says.
        let goal = try await goals.goal(id: current.goalID)
        guard goal.ownerID == userID else { throw RepositoryError.unauthorized }
        let entries = try await goals.entries(for: goal.id)
        guard engine.snapshot(for: goal, entries: entries, asOf: now).isComplete else { throw ChallengeError.notComplete }
        var fresh = await loaded()
        guard let index = fresh.participations.firstIndex(where: { $0.challengeID == challengeID && $0.userID == userID }),
              fresh.participations[index].redeemedAt == nil else {
            throw ChallengeError.alreadyRedeemed
        }
        fresh.participations[index].redeemedAt = now
        fresh.participations[index].rewardCode = "INIT-" + String(UUID().uuidString.prefix(8))
        await persist(fresh)
        return fresh.participations[index]
    }
}
