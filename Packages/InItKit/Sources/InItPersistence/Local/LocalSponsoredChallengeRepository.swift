import Foundation
import InItCore

/// Development challenge store. Completion is verified here from the goal repository's entries,
/// never trusted from the caller, and rewards are issued once per participant.
public actor LocalSponsoredChallengeRepository: SponsoredChallengeRepository {
    struct Persisted: Codable, Sendable {
        var challenges: [SponsoredChallenge] = []
        var participations: [SponsoredParticipation] = []
    }

    private let store: LocalStore
    private let goals: any GoalRepository
    private let engine = ProgressionEngine()
    private let seed: [SponsoredChallenge]
    private var data: Persisted?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        data = nil
    }

    public init(store: LocalStore, goals: any GoalRepository, seed: [SponsoredChallenge] = []) {
        self.store = store
        self.goals = goals
        self.seed = seed.filter(\.isValid)
    }

    private static let key = "sponsored-challenges"
    /// Where this data lived before circle challenges took over the `challenges` file.
    private static let legacyKey = "challenges"

    private func loaded() async -> Persisted {
        if let data {
            return data
        }
        var value: Persisted
        if let stored = await store.load(Persisted.self, key: Self.key) {
            value = stored
        } else if let legacy = await store.load(Persisted.self, key: Self.legacyKey), !legacy.challenges.isEmpty {
            // Carry earlier participations and issued reward codes across; the old file is left alone.
            value = legacy
            await store.save(value, key: Self.key)
        } else {
            value = Persisted()
        }
        if let data {
            return data
        }
        if value.challenges.isEmpty, !seed.isEmpty {
            value.challenges = seed
            await store.save(value, key: Self.key)
        }
        data = value
        return value
    }

    private func persist(_ value: Persisted) async {
        data = value
        await store.save(value, key: Self.key)
    }

    /// Reads any earlier data before another repository reuses the old file name.
    public func prepare() async {
        _ = await loaded()
    }

    public func challenges() async throws -> [SponsoredChallenge] {
        await loaded().challenges.sorted { $0.endsAt < $1.endsAt }
    }

    public func participation(in challengeID: SponsoredChallengeID, userID: UserID) async -> SponsoredParticipation? {
        await loaded().participations.first { $0.challengeID == challengeID && $0.userID == userID }
    }

    public func participantCount(for challengeID: SponsoredChallengeID) async -> Int {
        await loaded().participations.filter { $0.challengeID == challengeID }.count
    }

    public func join(challengeID: SponsoredChallengeID, userID: UserID, now: Date) async throws -> SponsoredParticipation {
        var value = await loaded()
        if let existing = value.participations.first(where: { $0.challengeID == challengeID && $0.userID == userID }) {
            return existing
        }
        guard let challenge = value.challenges.first(where: { $0.id == challengeID }) else { throw RepositoryError.notFound }
        guard challenge.isOpen(at: now) else { throw SponsoredChallengeError.closed }
        let goal = challenge.makeGoal(ownerID: userID, now: now)
        try await goals.save(goal)
        let participation = SponsoredParticipation(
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

    public func leave(challengeID: SponsoredChallengeID, userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.participations.firstIndex(where: { $0.challengeID == challengeID && $0.userID == userID }) else { return }
        let participation = value.participations.remove(at: index)
        await persist(value)
        if var goal = try? await goals.goal(id: participation.goalID) {
            goal.isArchived = true
            try? await goals.save(goal)
        }
    }

    public func redeem(challengeID: SponsoredChallengeID, userID: UserID, now: Date) async throws -> SponsoredParticipation {
        let value = await loaded()
        guard let challenge = value.challenges.first(where: { $0.id == challengeID }) else { throw RepositoryError.notFound }
        guard challenge.reward != nil else { throw SponsoredChallengeError.noReward }
        guard let current = value.participations.first(where: { $0.challengeID == challengeID && $0.userID == userID })
        else { throw SponsoredChallengeError.notJoined }
        guard current.redeemedAt == nil else { throw SponsoredChallengeError.alreadyRedeemed }
        // Verify completion from stored entries, not from anything the caller says.
        let goal = try await goals.goal(id: current.goalID)
        guard goal.ownerID == userID else { throw RepositoryError.unauthorized }
        let entries = try await goals.entries(for: goal.id).filter(\.isShareable)
        guard engine.snapshot(for: goal, entries: entries, asOf: now).isComplete else { throw SponsoredChallengeError.notComplete }
        var fresh = await loaded()
        guard let index = fresh.participations.firstIndex(where: { $0.challengeID == challengeID && $0.userID == userID }),
              fresh.participations[index].redeemedAt == nil else {
            throw SponsoredChallengeError.alreadyRedeemed
        }
        fresh.participations[index].redeemedAt = now
        fresh.participations[index].rewardCode = "INIT-" + String(UUID().uuidString.prefix(8))
        await persist(fresh)
        return fresh.participations[index]
    }
}
