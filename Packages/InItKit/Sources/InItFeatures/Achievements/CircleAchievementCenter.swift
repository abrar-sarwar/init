import Foundation
import InItCore

/// One circle unlock, ready to be celebrated by this member.
public struct CircleAchievementCelebration: Identifiable, Sendable, Hashable {
    public let circle: Circle
    public let unlock: CircleAchievementUnlock
    public let definition: CircleAchievementDefinition
    /// The decoration the circle received, by name ("Fireflies"), when this unlock gave one.
    public let rewardName: String?
    /// The pod decoration id ("fireflies") for a preview on the circle's picture.
    public let rewardDecorationID: String?
    /// The frame or banner this member just earned for taking part ("Steady week banner"), confirmed by the server.
    public var memberRewardNames: [String] = []

    public var id: String {
        unlock.id
    }
}

/// Reads what the circles the person is in have earned and decides what still needs celebrating. The server (or the
/// on-device store without a backend) is the only thing that decides an unlock; this only asks and reads.
public struct CircleAchievementCenter: Sendable {
    /// An unlock older than this when it is first noticed (a new install, a long absence) is recorded quietly.
    static let celebrationWindow: TimeInterval = 2 * 86_400

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    /// What each circle has earned, from the live answer or, offline, the last one that was cached.
    public func states() async -> [CircleAchievementState] {
        await (try? dependencies.circleAchievements.states(viewer: dependencies.currentUserID, circleID: nil)) ?? []
    }

    /// Asks for a fresh evaluation of each circle (the repository rate limits and a refusal is not an error here).
    public func evaluateAll() async {
        let viewer = dependencies.currentUserID
        for circle in await ((try? dependencies.circles.circles(containing: viewer)) ?? []) {
            _ = try? await dependencies.circleAchievements.evaluate(circleID: circle.id, viewer: viewer)
        }
    }

    /// Evaluates, then returns the unlocks this person has not been shown yet. Anything old is marked seen quietly. The
    /// personal recognition ("Growing Together", "Pod Power") for the unlocks they were part of goes through the one event door.
    public func pending() async -> [CircleAchievementCelebration] {
        let viewer = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        await evaluateAll()
        let circles = await Dictionary(
            ((try? dependencies.circles.circles(containing: viewer)) ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let seen = await dependencies.circleCelebrations.seenKeys(viewer: viewer)
        var celebrate: [CircleAchievementCelebration] = []
        var quiet: [String] = []
        for state in await states() {
            guard let circle = circles[state.circleID] else { continue }
            // The frame or banner for taking part, for every unlock the circle holds (so a claim that could not reach the
            // server, or was refused before the days were in, is retried on the next refresh). Recent and unseen is
            // announced; everything else is recorded quietly. The server decides; nothing is granted from this call alone.
            var earnedNames: [String: [String]] = [:]
            for unlock in state.unlocks {
                let announce = !seen.contains(unlock.id) && now.timeIntervalSince(unlock.unlockedAt) <= Self.celebrationWindow
                let granted = await dependencies.rewardGrants.grantCircleMemberRewards(
                    achievement: unlock.achievementID, circleID: state.circleID, for: viewer, now: now, quiet: !announce
                )
                let freshNames = granted.compactMap { dependencies.rewardCatalog.definition($0.rewardID)?.name }
                // Also what an earlier pass already granted but never got to announce.
                let ownedNames = await dependencies.rewardGrants.ownedCircleMemberRewards(achievement: unlock.achievementID, for: viewer)
                    .map(\.name)
                earnedNames[unlock.id] = freshNames + ownedNames.filter { !freshNames.contains($0) }
            }
            for unlock in state.unlocks where !seen.contains(unlock.id) {
                guard let definition = CircleAchievementCatalog.definition(unlock.achievementID) else { continue }
                await AchievementEventPublisher(dependencies: dependencies).circleAchievementUnlocked(unlock)
                if now.timeIntervalSince(unlock.unlockedAt) > Self.celebrationWindow {
                    quiet.append(unlock.id)
                    continue
                }
                let reward = definition.rewardID
                celebrate.append(CircleAchievementCelebration(
                    circle: circle, unlock: unlock, definition: definition,
                    rewardName: reward.flatMap { dependencies.rewardCatalog.definition($0)?.name },
                    rewardDecorationID: reward.map { String($0.drop(while: { $0 != ":" }).dropFirst()) },
                    memberRewardNames: earnedNames[unlock.id] ?? []
                ))
            }
        }
        if !quiet.isEmpty {
            await dependencies.circleCelebrations.markSeen(quiet, viewer: viewer)
        }
        return celebrate.sorted { ($0.unlock.unlockedAt, $0.id) < ($1.unlock.unlockedAt, $1.id) }
    }
}
