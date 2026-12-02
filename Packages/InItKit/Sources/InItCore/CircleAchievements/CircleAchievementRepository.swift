import Foundation

/// A circle's unlock, as the server (or the on-device store) holds it. Identifies a circle and an achievement, never
/// a person. `evidence` is counts only.
public struct CircleAchievementUnlock: Sendable, Codable, Hashable, Identifiable {
    public let circleID: CircleID
    public let achievementID: AchievementID
    public let unlockedAt: Date
    public let version: Int
    public let evidence: CircleAchievementEvidence
    /// "First one together" only: the commitment it was about (a commitment id is not personal data).
    public let commitmentID: GroupCommitmentID?

    public var id: String {
        "\(circleID)|\(achievementID.rawValue)"
    }

    public init(
        circleID: CircleID,
        achievementID: AchievementID,
        unlockedAt: Date,
        version: Int,
        evidence: CircleAchievementEvidence,
        commitmentID: GroupCommitmentID? = nil
    ) {
        self.circleID = circleID
        self.achievementID = achievementID
        self.unlockedAt = unlockedAt
        self.version = version
        self.evidence = evidence
        self.commitmentID = commitmentID
    }
}

public struct CircleAchievementProgress: Sendable, Codable, Hashable {
    public let achievementID: AchievementID
    public let progress: Int
    public let target: Int

    public init(achievementID: AchievementID, progress: Int, target: Int) {
        self.achievementID = achievementID
        self.progress = progress
        self.target = target
    }

    public var fraction: Double {
        min(1, Double(max(progress, 0)) / Double(max(target, 1)))
    }
}

/// Everything known about one circle's achievements.
public struct CircleAchievementState: Sendable, Codable, Hashable {
    public var circleID: CircleID
    public var unlocks: [CircleAchievementUnlock]
    public var progress: [CircleAchievementProgress]
    /// Decorations the circle owns (`decoration:fireflies`), granted once per circle.
    public var ownedRewardIDs: Set<String>
    /// When this was read from its source. A cached copy shows its age.
    public var fetchedAt: Date

    public init(
        circleID: CircleID,
        unlocks: [CircleAchievementUnlock] = [],
        progress: [CircleAchievementProgress] = [],
        ownedRewardIDs: Set<String> = [],
        fetchedAt: Date
    ) {
        self.circleID = circleID
        self.unlocks = unlocks
        self.progress = progress
        self.ownedRewardIDs = ownedRewardIDs
        self.fetchedAt = fetchedAt
    }

    public var unlockedIDs: Set<AchievementID> {
        Set(unlocks.map(\.achievementID))
    }

    public func unlock(_ id: AchievementID) -> CircleAchievementUnlock? {
        unlocks.first { $0.achievementID == id }
    }

    public func progress(for id: AchievementID) -> CircleAchievementProgress? {
        progress.first { $0.achievementID == id }
    }

    /// The nearest thing still to earn: the locked definition with the most progress (ties: catalog order).
    public var next: (definition: CircleAchievementDefinition, progress: CircleAchievementProgress)? {
        let locked = CircleAchievementCatalog.definitions.filter { !unlockedIDs.contains($0.id) }
        let scored = locked.map { definition in
            (
                definition,
                progress(for: definition.id) ?? CircleAchievementProgress(
                    achievementID: definition.id,
                    progress: 0,
                    target: definition.target
                )
            )
        }
        let best = scored.max { lhs, rhs in lhs.1.fraction < rhs.1.fraction }
        return best.map { (definition: $0.0, progress: $0.1) }
    }
}

public enum CircleAchievementError: Error, Sendable, Equatable {
    case notAMember
    case rateLimited
    case rewardNotOwned
    case unavailable
}

/// A circle's achievements. Every operation acts as `viewer`; a circle the viewer isn't in is never answered.
/// There is no way to write an unlock: only the evaluation, which decides from the circle's own commitments.
public protocol CircleAchievementRepository: Sendable {
    /// Unlocks, progress and owned decorations for each circle the viewer is in (or just `circleID`).
    func states(viewer: UserID, circleID: CircleID?) async throws -> [CircleAchievementState]
    /// Asks for a fresh evaluation, then answers like `states`. Idempotent. Throws `.rateLimited` when asked too often.
    func evaluate(circleID: CircleID, viewer: UserID) async throws -> CircleAchievementState
    /// Owner or admin only, and only to a decoration the circle owns (or `nil` for none).
    func applyDecoration(_ rewardID: String?, to circleID: CircleID, viewer: UserID) async throws
}

/// Where the last answer is kept so the gallery works offline.
public protocol CircleAchievementCaching: Sendable {
    func load(viewer: UserID) async -> [CircleAchievementState]
    func save(_ states: [CircleAchievementState], viewer: UserID) async
}

/// Serves the live repository and remembers its answers. When the live one fails (offline, unavailable) the last
/// known state is served instead, so the gallery is never empty just because there is no signal.
public struct CachedCircleAchievementRepository: CircleAchievementRepository {
    private let live: any CircleAchievementRepository
    private let cache: any CircleAchievementCaching

    public init(live: any CircleAchievementRepository, cache: any CircleAchievementCaching) {
        self.live = live
        self.cache = cache
    }

    public func states(viewer: UserID, circleID: CircleID?) async throws -> [CircleAchievementState] {
        do {
            let fresh = try await live.states(viewer: viewer, circleID: circleID)
            await remember(fresh, viewer: viewer, replacingAll: circleID == nil)
            return fresh
        } catch {
            let stored = await cache.load(viewer: viewer)
            if stored.isEmpty {
                throw error
            }
            return circleID.map { id in stored.filter { $0.circleID == id } } ?? stored
        }
    }

    public func evaluate(circleID: CircleID, viewer: UserID) async throws -> CircleAchievementState {
        let fresh = try await live.evaluate(circleID: circleID, viewer: viewer)
        await remember([fresh], viewer: viewer, replacingAll: false)
        return fresh
    }

    public func applyDecoration(_ rewardID: String?, to circleID: CircleID, viewer: UserID) async throws {
        try await live.applyDecoration(rewardID, to: circleID, viewer: viewer)
    }

    private func remember(_ fresh: [CircleAchievementState], viewer: UserID, replacingAll: Bool) async {
        var merged = replacingAll ? [] : await cache.load(viewer: viewer)
        for state in fresh {
            merged.removeAll { $0.circleID == state.circleID }
            merged.append(state)
        }
        await cache.save(merged, viewer: viewer)
    }
}
