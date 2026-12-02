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
    /// The least time between two evaluations of one circle from this device.
    static let evaluationInterval: TimeInterval = 600

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    /// What each circle has earned, from the live answer or, offline, the last one that was cached.
    public func states() async -> [CircleAchievementState] {
        await (try? dependencies.circleAchievements.states(viewer: dependencies.currentUserID, circleID: nil)) ?? []
    }

    /// Call after the person's own contribution lands (a check-in, a sent day): their circles are evaluated again next time.
    public static func noteContribution(by viewer: UserID, in dependencies: AppDependencies) async {
        await dependencies.circleEvaluations.forget(viewer: viewer)
    }

    /// Which circles are worth asking the server about right now: ones with something new (unseen activity), and each
    /// circle once per launch so the first answer isn't missing. Never more than once per `evaluationInterval` per circle,
    /// so a foreground or a notification doesn't spend the server's budget on circles where nothing happened.
    func circlesWorthEvaluating(now: Date, force: Bool) async -> [Circle] {
        let viewer = dependencies.currentUserID
        let circles = await ((try? dependencies.circles.circles(containing: viewer)) ?? [])
        let unread = await (try? dependencies.circleActivity.unreadCounts(viewer: viewer)) ?? [:]
        var chosen: [Circle] = []
        for circle in circles {
            let last = await dependencies.circleEvaluations.lastEvaluation(viewer: viewer, circleID: circle.id)
            let hasNews = (unread[circle.id] ?? 0) > 0
            let neverThisLaunch = last == nil
            let waited = last.map { now.timeIntervalSince($0) >= Self.evaluationInterval } ?? true
            if force ? waited : (neverThisLaunch || (hasNews && waited)) {
                chosen.append(circle)
            }
        }
        return chosen
    }

    /// Asks for a fresh evaluation of the circles that have something new. The server's throttle is part of normal life, not
    /// an error: a refusal is skipped quietly and the circle is tried again later.
    /// - Parameter force: the person opened the achievements gallery: any circle not asked about in the last few minutes.
    public func evaluateAll(force: Bool = false) async {
        let viewer = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        for circle in await circlesWorthEvaluating(now: now, force: force) {
            await dependencies.circleEvaluations.record(viewer: viewer, circleID: circle.id, at: now)
            do {
                _ = try await dependencies.circleAchievements.evaluate(circleID: circle.id, viewer: viewer)
            } catch CircleAchievementError.rateLimited {
                // The server's own throttle: normal, not an error. The state it already holds is read below.
            } catch {
                // Offline or unavailable: the last cached answer is shown instead.
            }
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

/// When each circle was last evaluated from this device in this run of the app (memory only: a new launch asks again once).
public actor CircleEvaluationLedger {
    private var last: [String: Date] = [:]

    public init() {}

    func lastEvaluation(viewer: UserID, circleID: CircleID) -> Date? {
        last["\(viewer)|\(circleID)"]
    }

    /// The person just contributed to something: their circles are worth asking about once more.
    public func forget(viewer: UserID) {
        last = last.filter { !$0.key.hasPrefix("\(viewer)|") }
    }

    func record(viewer: UserID, circleID: CircleID, at date: Date) {
        last["\(viewer)|\(circleID)"] = date
    }
}
