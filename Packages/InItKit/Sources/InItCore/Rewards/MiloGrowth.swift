import Foundation

// Milo's growth: a companion stage derived from what the person really did (ADR 0018).
//
// Growth is a pure fold over the same idempotent facts the achievement engine already holds, so the
// same history always gives the same stage on any device and in any delivery order. There is no
// clock input: nothing here can decay, drain or go backwards. Growth only ever adds. There is no
// hunger, no sadness and no "Milo misses you" state; a person who comes back after months finds
// Milo exactly as grown as they left him.
//
// Anti-farming: everything counts as a *distinct* thing (a goal's period, a calendar day, a circle,
// a challenge, a person on a day), so repeated taps and replays add nothing, and each source has a
// cap. Screen time is never a source: no sessions opened, no minutes in the app, no focus minutes.

public struct MiloGrowthStage: Sendable, Hashable, Identifiable {
    /// 1...6.
    public let number: Int
    public let name: String
    /// Growth points needed to reach it.
    public let threshold: Int
    public let blurb: String
    public let symbolName: String

    public var id: Int {
        number
    }

    public static let all: [MiloGrowthStage] = [
        MiloGrowthStage(number: 1, name: "Seed", threshold: 0, blurb: "Everything starts small.", symbolName: "circle.fill"),
        MiloGrowthStage(number: 2, name: "Sprout", threshold: 40, blurb: "First green showing.", symbolName: "leaf"),
        MiloGrowthStage(number: 3, name: "Seedling", threshold: 120, blurb: "Reaching for the light.", symbolName: "leaf.fill"),
        MiloGrowthStage(number: 4, name: "Sapling", threshold: 300, blurb: "Rooted and growing.", symbolName: "tree"),
        MiloGrowthStage(number: 5, name: "Blooming", threshold: 650, blurb: "In flower.", symbolName: "camera.macro"),
        MiloGrowthStage(number: 6, name: "Grove", threshold: 1200, blurb: "A whole garden of its own.", symbolName: "tree.fill"),
    ]

    public static func stage(number: Int) -> MiloGrowthStage? {
        all.first { $0.number == number }
    }

    /// The stage "Milo's Best Friend" is wired to.
    public static let bestFriend = 4
}

public struct MiloGrowth: Sendable, Hashable {
    public let points: Int
    public let stage: MiloGrowthStage
    /// When each stage above the first was reached, by stage number.
    public let reachedAt: [Int: Date]

    public var next: MiloGrowthStage? {
        MiloGrowthStage.all.first { $0.number == stage.number + 1 }
    }

    /// Points still needed for the next stage (0 at the last stage).
    public var pointsToNext: Int {
        next.map { max(0, $0.threshold - points) } ?? 0
    }

    /// Progress inside the current stage, 0...1 (1 at the last stage).
    public var fraction: Double {
        guard let next else { return 1 }
        let span = Double(next.threshold - stage.threshold)
        return span > 0 ? min(1, max(0, Double(points - stage.threshold) / span)) : 1
    }

    // MARK: Rules (each is a cap that makes farming pointless)

    public static let pointsPerCompletedPeriod = 2
    /// At most this many distinct completed periods count on one calendar day.
    public static let completedPeriodsPerDay = 3
    public static let pointsPerActiveDay = 1
    public static let pointsPerChallenge = 15
    public static let challengeCap = 20
    public static let pointsPerCircle = 10
    public static let circleCap = 5
    /// One point per (person, day), at most this many people a day, at most `encouragementCap` in all.
    public static let encouragedPeoplePerDay = 3
    public static let encouragementCap = 60

    static func points(for rarity: AchievementRarity) -> Int {
        switch rarity {
        case .common: 4
        case .uncommon: 6
        case .rare: 10
        case .epic: 16
        case .legendary: 24
        }
    }

    private struct Increment {
        let date: Date
        let key: String
        let points: Int
    }

    /// Growth from the facts held in the ledger. `unlocks` add a few points by rarity so real
    /// achievements are also felt in Milo; the milestone achievement tied to growth itself is excluded
    /// so it can't feed back into the stage it is waiting for.
    public static func compute(events: [AchievementEvent], unlocks: [AchievementUnlock]) -> MiloGrowth {
        var increments: [Increment] = []
        var seenPeriods: Set<String> = []
        var completedPerDay: [String: Int] = [:]
        var seenDays: Set<String> = []
        var seenChallenges: Set<String> = []
        var seenCircles: Set<String> = []
        var seenEncouragements: Set<String> = []
        var encouragedPerDay: [String: Int] = [:]
        var encouragementPoints = 0

        func activeDay(_ day: String, _ date: Date) {
            if seenDays.insert(day).inserted {
                increments.append(Increment(date: date, key: "day|\(day)", points: pointsPerActiveDay))
            }
        }

        for event in AchievementEvaluator.unique(events) {
            switch event.payload {
            case let .commitmentCompleted(goal, period, day, _, _, _):
                guard seenPeriods.insert("\(goal)|\(period)").inserted else { continue }
                activeDay(day, event.occurredAt)
                guard completedPerDay[day, default: 0] < completedPeriodsPerDay else { continue }
                completedPerDay[day, default: 0] += 1
                increments.append(Increment(date: event.occurredAt, key: event.idempotencyKey, points: pointsPerCompletedPeriod))
            case let .commitmentProgressUpdated(_, day):
                activeDay(day, event.occurredAt)
            case let .challengeCompleted(challenge, _):
                guard seenChallenges.count < challengeCap, seenChallenges.insert(challenge).inserted else { continue }
                increments.append(Increment(date: event.occurredAt, key: event.idempotencyKey, points: pointsPerChallenge))
            case let .circleJoined(circle, _), let .circleCreated(circle):
                guard seenCircles.count < circleCap, seenCircles.insert(circle).inserted else { continue }
                increments.append(Increment(date: event.occurredAt, key: "circle|\(circle)", points: pointsPerCircle))
            case let .encouragementSent(target, day):
                guard encouragementPoints < encouragementCap, encouragedPerDay[day, default: 0] < encouragedPeoplePerDay,
                      seenEncouragements.insert("\(target)|\(day)").inserted else { continue }
                encouragedPerDay[day, default: 0] += 1
                encouragementPoints += 1
                increments.append(Increment(date: event.occurredAt, key: event.idempotencyKey, points: 1))
            case .commitmentCreated, .challengeJoined, .challengeContributed, .journeyShared, .focusSessionCompleted, .focusSessionDetail,
                 .consistencyMilestoneReached, .workoutCompleted, .healthDayTotal, .miloMilestone, .achievementUnlocked:
                // Creating a goal, joining, or logging time is not a result. Focus minutes and health
                // totals never count: growth rewards finished things, not hours spent.
                continue
            }
        }
        for unlock in unlocks where unlock.achievementID != .milosBestFriend {
            guard let definition = AchievementCatalog.definition(unlock.achievementID) else { continue }
            increments.append(Increment(
                date: unlock.unlockedAt, key: "unlock|\(unlock.achievementID.rawValue)", points: points(for: definition.rarity)
            ))
        }
        increments.sort { ($0.date, $0.key) < ($1.date, $1.key) }

        var total = 0
        var reached: [Int: Date] = [:]
        for increment in increments {
            total += increment.points
            for stage in MiloGrowthStage.all where stage.threshold > 0 && total >= stage.threshold && reached[stage.number] == nil {
                reached[stage.number] = increment.date
            }
        }
        let current = MiloGrowthStage.all.last { total >= $0.threshold } ?? MiloGrowthStage.all[0]
        return MiloGrowth(points: total, stage: current, reachedAt: reached)
    }

    public static let seed = MiloGrowth(points: 0, stage: MiloGrowthStage.all[0], reachedAt: [:])
}
