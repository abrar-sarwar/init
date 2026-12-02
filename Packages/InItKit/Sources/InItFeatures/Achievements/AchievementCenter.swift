import Foundation
import InItCore

/// Gathers everything already on the device as achievement events: goals and entries, circles,
/// challenges, and Health observations (local only). Every event uses the key the live
/// publisher uses for the same fact, so replaying this next to live events never counts twice.
struct AchievementHistory: Sendable {
    let dependencies: AppDependencies

    func events(now: Date) async -> [AchievementEvent] {
        let userID = dependencies.currentUserID
        let calendar = dependencies.engine.calendar
        var goals = await (try? dependencies.goals.goals(ownedBy: userID)) ?? []
        if let maintenance = dependencies.goalMaintenance {
            goals += await maintenance.archivedGoals(ownedBy: userID)
        }
        var entries: [GoalID: [ProgressEntry]] = [:]
        for goal in goals {
            entries[goal.id] = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        var events = AchievementBackfill.events(goals: goals, entries: entries, calendar: calendar, now: now)

        // Circles. The time someone joined is not kept on this device, so a membership is dated when it
        // is first seen; the founder's circle is dated by its creation.
        for circle in await ((try? dependencies.circles.circles(containing: userID)) ?? []) {
            if circle.ownerID == userID {
                events.append(.circleCreated(circleID: circle.id, at: circle.createdAt))
                events.append(.circleJoined(circleID: circle.id, at: circle.createdAt, atCreation: true))
            } else {
                events.append(.circleJoined(circleID: circle.id, at: now, atCreation: false))
            }
        }

        events += await ChallengeService(dependencies: dependencies).achievementEvents()

        // Health observations stay on this phone: they become events here and never leave the ledger.
        let sources: [TrackingSourceID] = [.healthSteps, .healthDistance, .healthFlightsClimbed, .healthMindfulMinutes, .healthWorkouts]
        var observations: [TrackingEvent] = []
        for source in sources {
            observations += await dependencies.tracking.store.events(source: source)
                .filter { $0.healthOwnerID == nil || $0.healthOwnerID == userID }
        }
        events += AchievementBackfill.trackingEvents(from: observations, calendar: calendar, now: now)

        // Milo's growth stages are published by `MiloGrowthCenter` from the ledger itself.
        return events
    }
}

/// Works out what the signed-in user has earned, records it, and hands out the free cosmetics that go
/// with it. Safe to call often: publishing is idempotent.
///
/// The rules live in `AchievementEvaluator`; this replays the person's own history through the same
/// `AchievementEventPublisher` the live code paths use, then keeps the original stats-based rules for
/// the achievements they covered, so nothing earned before is lost.
///
/// ⚠️ In development the device decides. Server-eligible unlocks are checked again by the backend.
public struct AchievementCenter: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func stats() async -> AchievementStats {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        var goals = await (try? dependencies.goals.goals(ownedBy: userID)) ?? []
        if let maintenance = dependencies.goalMaintenance {
            goals += await maintenance.archivedGoals(ownedBy: userID)
        }
        var entries: [ProgressEntry] = []
        for goal in goals {
            entries += await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        var stats = AchievementStats.progressStats(goals: goals, entries: entries, calendar: dependencies.engine.calendar, now: now)
        stats.circlesJoined = await ((try? dependencies.circles.circles(containing: userID)) ?? []).count
        let challenges = await ChallengeService(dependencies: dependencies).achievementCounts()
        stats.challengesJoined = challenges.joined
        stats.challengesCompleted = challenges.completed
        stats.communityContributions = challenges.contributions
        return stats
    }

    public struct Summary: Sendable {
        public let stats: AchievementStats
        public let earned: [EarnedAchievement]
        public let newlyEarned: [Achievement]
    }

    /// Records anything newly earned and returns it.
    @discardableResult
    public func refresh() async -> Summary {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let publisher = AchievementEventPublisher(dependencies: dependencies)
        let history = await AchievementHistory(dependencies: dependencies).events(now: now)
        let published = await publisher.publish(history)

        let stats = await stats()
        let already = await dependencies.achievements.earned(for: userID)
        let legacy = AchievementEngine.newlyEarned(
            stats: stats,
            alreadyEarned: Set(already.map(\.achievementID)).union(published.map(\.achievementID)),
            now: now
        )
        if !legacy.isEmpty {
            await dependencies.achievements.record(legacy, for: userID)
        }
        // Reconcile rewards for everything earned, not only what is new: if an earlier run recorded the
        // achievement but stopped before the grant (or the server could not confirm it then), this run
        // completes it. Granting is idempotent and quiet: it announces nothing that was already announced.
        let earnedNow = await dependencies.achievements.earned(for: userID)
        let rewardAccount = await dependencies.rewards.account(for: userID)
        await dependencies.rewardGrants.reconcile(
            for: userID,
            unlocks: earnedNow.map(\.achievementID),
            tracks: rewardAccount.entitlements.map(\.track),
            growthStage: 1,
            now: now
        )
        // Milo's growth: derived from the ledger, never counted from taps. Publishes the stages reached
        // (what "Milo's Best Friend" waits for) and grants the growth rewards.
        await MiloGrowthCenter(dependencies: dependencies).refresh()
        await welcomeBackIfReturning(now: now)
        await upcomingCommitmentIfNear(now: now)
        let earned = await dependencies.achievements.earned(for: userID)
        let freshIDs = published.map(\.achievementID) + legacy.map(\.achievementID)
        return Summary(
            stats: stats,
            earned: earned,
            newlyEarned: freshIDs.compactMap { AchievementCatalog.achievement($0) }
        )
    }

    /// Days without activity after which Milo greets a returning person.
    static let welcomeBackGapDays = 4

    /// Posts a welcome when the last recorded activity was several days ago and nothing has happened
    /// today. It carries no information about the break: no count of days, nothing about what was left
    /// undone. A brand-new person (no history) is never "welcomed back".
    private func welcomeBackIfReturning(now: Date) async {
        let calendar = dependencies.engine.calendar
        let ledger = await dependencies.achievementLedger.ledger(for: dependencies.currentUserID)
        let activity = ledger.events.filter {
            switch $0.payload {
            case .commitmentCompleted, .commitmentProgressUpdated, .focusSessionCompleted: true
            default: false
            }
        }
        guard let last = activity.map(\.occurredAt).max(), last <= now else { return }
        let today = DayKey(now, calendar: calendar)
        guard DayKey(last, calendar: calendar) != today,
              let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day,
              gap >= Self.welcomeBackGapDays else { return }
        await dependencies.miloReactions.post(.welcomeBack, key: "welcome:\(today.rawValue)", at: now)
    }

    /// Minutes ahead of a reminder time at which Milo mentions an open commitment.
    static let upcomingWindowMinutes = 60

    /// Mentions a commitment whose reminder time is within the hour and that is still open today, once per
    /// goal, day and reminder. Calm by design: no buzz, and nothing about anything already past.
    private func upcomingCommitmentIfNear(now: Date) async {
        let userID = dependencies.currentUserID
        let goals = await (try? dependencies.goals.goals(ownedBy: userID)) ?? []
        let commitments = CommitmentCalendar(calendar: dependencies.engine.calendar)
        for goal in goals where !goal.isArchived {
            guard let reminders = goal.schedule?.reminders, !reminders.isEmpty else { continue }
            let own = commitments.ownCalendar(for: goal)
            let entries = await (try? dependencies.goals.entries(for: goal.id)) ?? []
            let status = commitments.status(for: goal, entries: entries, asOf: now)
            guard status.state == .open || status.state == .partial else { continue }
            let today = DayKey(now, calendar: own)
            for reminder in reminders {
                guard let start = own.date(bySettingHour: reminder.hour, minute: reminder.minute, second: 0, of: now) else { continue }
                let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
                guard (1 ... Self.upcomingWindowMinutes).contains(minutes) else { continue }
                // Sensitive goals (money, health, recovery...) are never named in a line Milo speaks.
                let title = goal.category.isSensitiveByDefault ? "" : goal.title
                await dependencies.miloReactions.post(
                    .upcomingCommitment(title: title, minutes: minutes), key: "upcoming:\(goal.id):\(today.rawValue):\(reminder.id)",
                    at: now
                )
            }
        }
    }
}
