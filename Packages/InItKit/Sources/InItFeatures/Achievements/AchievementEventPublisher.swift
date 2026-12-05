import Foundation
import InItCore
import os

/// Celebration decisions, for investigating a missing or repeated celebration (1.2) from a device log. Ids only.
let celebrationLog = Logger(subsystem: "com.initapp.ios", category: "celebrations")

public extension Notification.Name {
    /// Posted (on any thread) after the ledger gained an unlock that should be celebrated.
    static let achievementsUnlocked = Notification.Name("InIt.achievementsUnlocked")
}

/// Serializes the paths that write unlocks and rewards (publishing and a refresh's reward reconcile).
enum AchievementPipeline {
    static let gate = SerialGate()
}

/// The one door every achievement-relevant fact goes through (ADR 0016).
///
/// Code paths that already exist (creating a goal, completing a period, finishing a focus session,
/// joining or creating a circle, finishing a challenge) hand it normalized events. It folds them
/// into the ledger, records what unlocked, hands out the free cosmetics that go with it, and queues
/// the unlock for the server. No screen decides anything: views only show what the ledger says.
public struct AchievementEventPublisher: Sendable {
    let dependencies: AppDependencies
    /// An unlock older than this when it is noticed (history replayed on a new install) is recorded
    /// quietly instead of being queued as a celebration.
    static let celebrationWindow: TimeInterval = 2 * 86_400

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var calendar: Calendar {
        dependencies.engine.calendar
    }

    // MARK: Publishing

    /// Folds `events` in. Returns the unlocks that are new. Safe to call with events already seen.
    ///
    /// Runs through `AchievementPipeline.gate`, so a refresh's quiet reward reconcile can never
    /// interleave with this call's loud grant.
    @discardableResult
    public func publish(_ events: [AchievementEvent], celebrate: Bool = true) async -> [AchievementUnlock] {
        let copy = self
        return await AchievementPipeline.gate.run { await copy.publishSerialized(events, celebrate: celebrate) }
    }

    private func publishSerialized(_ events: [AchievementEvent], celebrate: Bool) async -> [AchievementUnlock] {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let definitions = AchievementCatalog.definitions
        let window = Self.celebrationWindow
        let fresh = await dependencies.achievementLedger.update(for: userID) { ledger in
            ledger.apply(events, definitions: definitions, now: now) { unlock in
                celebrate && now.timeIntervalSince(unlock.unlockedAt) <= window
            }
        }
        await shareSocial(events)
        guard !fresh.isEmpty else { return [] }
        await dependencies.achievements.record(fresh.map(\.earned), for: userID)
        await grantRewards(for: fresh, celebrate: celebrate, now: now)
        NotificationCenter.default.post(name: .achievementsUnlocked, object: nil)
        if dependencies.achievementSync != nil {
            let copy = self
            Task.detached { await copy.syncPending() }
        }
        return fresh
    }

    /// Hands out what the new unlocks earn, through the one grant service (idempotent, quiet for old
    /// history), and lets Milo react to what is genuinely new. Reactions come from here, never from a view.
    private func grantRewards(for fresh: [AchievementUnlock], celebrate: Bool, now: Date) async {
        let userID = dependencies.currentUserID
        let grants = dependencies.rewardGrants
        let recent = fresh.filter { celebrate && now.timeIntervalSince($0.unlockedAt) <= Self.celebrationWindow }
        let recentIDs = Set(recent.map(\.achievementID))
        let old = fresh.filter { !recentIDs.contains($0.achievementID) }
        await grants.grant(old.map { .achievementUnlocked($0.achievementID) }, for: userID, now: now, quiet: true)
        let granted = await grants.grant(recent.map { .achievementUnlocked($0.achievementID) }, for: userID, now: now)
        for unlock in recent {
            guard let definition = AchievementCatalog.definition(unlock.achievementID) else { continue }
            await dependencies.miloReactions.post(
                .achievementEarned(title: definition.title), key: "achievement:\(unlock.achievementID.rawValue)", at: now
            )
        }
        for grant in granted {
            if let name = dependencies.rewardCatalog.definition(grant.rewardID)?.name {
                await dependencies.miloReactions.post(.cosmeticUnlocked(name: name), key: "reward:\(grant.rewardID)", at: now)
            }
        }
    }

    /// Sends the facts the server checks for itself (circle membership, challenge results). Health never.
    /// A fact is sent until the server has accepted it once; the ledger remembers which were, so a
    /// refresh that replays history does not send them again, and a failed send is retried next time.
    private func shareSocial(_ events: [AchievementEvent]) async {
        guard let remote = dependencies.achievementSync else { return }
        let social = events.filter(\.isServerShareable)
        guard !social.isEmpty else { return }
        let userID = dependencies.currentUserID
        let shared = await dependencies.achievementLedger.ledger(for: userID).sharedEventKeys
        let pending = social.filter { !shared.contains($0.idempotencyKey) }
        guard !pending.isEmpty else { return }
        do {
            try await remote.submitSocialEvents(pending)
        } catch {
            return
        }
        let keys = pending.map(\.idempotencyKey)
        await dependencies.achievementLedger.update(for: userID) { ledger in
            ledger.markShared(keys)
            return []
        }
    }

    // MARK: Server sync

    /// Submits due unlocks with their idempotency keys. A failure backs off and tries again later;
    /// a refusal (the server could not confirm the fact) is dropped from the queue and the local
    /// unlock stays. Returns how many reached the server.
    @discardableResult
    public func syncPending() async -> Int {
        guard let remote = dependencies.achievementSync else { return 0 }
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let ledger = await dependencies.achievementLedger.ledger(for: userID)
        var sent = 0
        for pending in ledger.dueSyncs(now: now) {
            guard let unlock = ledger.unlock(pending.achievementID) else { continue }
            let key = pending.idempotencyKey
            do {
                try await remote.submit(unlock)
                sent += 1
                await dependencies.achievementLedger.update(for: userID) { $0.markSynced(key)
                    return []
                }
            } catch AchievementSyncError.rejected {
                await dependencies.achievementLedger.update(for: userID) { $0.dropPending(key)
                    return []
                }
            } catch {
                await dependencies.achievementLedger.update(for: userID) { $0.markSyncFailed(key, now: now)
                    return []
                }
            }
        }
        return sent
    }

    /// Pulls the server's unlocks and merges them: the union, earliest time wins. Then pushes what the
    /// server lacks. Offline or without a backend this does nothing.
    public func reconcile() async {
        guard let remote = dependencies.achievementSync, let theirs = try? await remote.fetchUnlocks() else { return }
        let userID = dependencies.currentUserID
        let added = await dependencies.achievementLedger.update(for: userID) { ledger in ledger.merge(remote: theirs) }
        if !added.isEmpty {
            await dependencies.achievements.record(added.map(\.earned), for: userID)
        }
        await syncPending()
    }

    // MARK: Events from the paths that exist

    public func goalCreated(_ goal: Goal) async {
        await publish([.commitmentCreated(goalID: goal.id, at: goal.createdAt)])
    }

    /// A progress entry was written. Covers the day's activity, focus sessions and device-confirmed workouts.
    public func progressRecorded(_ entry: ProgressEntry, for goal: Goal) async {
        let own = CommitmentCalendar(calendar: calendar).ownCalendar(for: goal)
        var events: [AchievementEvent] = [.progressUpdated(
            goalID: goal.id,
            at: entry.recordedAt,
            dayKey: DayKey(entry.recordedAt, calendar: own)
        )]
        if entry.source == .timer, entry.value >= 60 {
            events.append(AchievementBackfill.focusEvent(for: entry, calendar: own))
        }
        if AchievementBackfill.isVerifiedWorkout(entry, in: goal) {
            events.append(.workoutCompleted(dayKey: DayKey(entry.recordedAt, calendar: own), verified: true, at: entry.recordedAt))
        }
        await publish(events)
    }

    /// Periods that were recorded as complete just now, with the consistency run each one extends.
    public func periodsCompleted(_ completions: [PeriodCompletion], for goal: Goal, entries: [ProgressEntry]) async {
        guard !completions.isEmpty, goal.healthKind?.isWeightManagement != true else { return }
        let now = dependencies.dateProvider.now()
        let own = CommitmentCalendar(calendar: calendar).ownCalendar(for: goal)
        var events = completions.map { AchievementBackfill.completionEvent($0, goal: goal, calendar: calendar) }
        let days = Set(completions.map { DayKey($0.completedAt, calendar: own) })
        events += ConsistencyStreak.milestones(for: goal, entries: entries, calendar: calendar, now: now)
            .filter { days.contains($0.day) }
            .map { .consistencyMilestone(goalID: goal.id, streakDays: $0.streak, at: $0.completedAt, dayKey: $0.day) }
        await publish(events)
        // Sensitive goals (money, health, recovery...) are never named in a line Milo speaks.
        let title = goal.category.isSensitiveByDefault ? "" : goal.title
        // Several periods of one goal found at once (a restore from goal sync, a late Health sync covering yesterday and
        // today): one celebration, for the latest. One per period used to queue up and replay on later opens.
        let fresh = completions.filter { now.timeIntervalSince($0.completedAt) <= Self.celebrationWindow }
        celebrationLog.info(
            "periods completed goal=\(goal.id.description, privacy: .private(mask: .hash)) new=\(completions.count) fresh=\(fresh.count)"
        )
        if let latest = fresh.max(by: { $0.completedAt < $1.completedAt }) {
            await dependencies.miloReactions.post(
                .commitmentCompleted(title: title), key: "complete:\(goal.id):\(latest.periodKey)", at: now
            )
        }
    }

    /// A progress entry moved the current period across 25, 50, 75 or 100 percent. Milo reacts once per
    /// goal, period and step; recording more of the same step, or the same entry twice, adds nothing.
    public func progressMilestone(for goal: Goal, periodKey: String, from before: Double, to after: Double) async {
        guard let percent = MiloMoments.milestoneCrossed(from: before, to: after), percent < 100 else { return }
        await dependencies.miloReactions.post(
            .progressMilestone(percent: percent), key: "progress:\(goal.id):\(periodKey):\(percent)",
            at: dependencies.dateProvider.now()
        )
    }

    public func circleCreated(_ circle: Circle) async {
        await publish([
            .circleCreated(circleID: circle.id, at: circle.createdAt),
            .circleJoined(circleID: circle.id, at: circle.createdAt, atCreation: true),
        ])
    }

    public func circleJoined(_ circleID: CircleID, circleCreatedAt: Date?) async {
        let now = dependencies.dateProvider.now()
        // "At creation": joined within the first minutes of the circle's life.
        let atCreation = circleCreatedAt.map { now.timeIntervalSince($0) <= 300 } ?? false
        await publish([.circleJoined(circleID: circleID, at: now, atCreation: atCreation)])
    }

    public func challengeJoined(_ challengeID: ChallengeID) async {
        await publish([.challengeJoined(challengeID: challengeID.description, at: dependencies.dateProvider.now())])
    }

    /// Anyone cheering someone on. `tapID` is unique per tap; the engine counts a person once a day and
    /// stops at the daily cap, so repeated taps can't farm it.
    public func encouragementSent(to userID: UserID, tapID: String = UUID().uuidString) async {
        let now = dependencies.dateProvider.now()
        await publish([.encouragementSent(to: userID.description, tapID: tapID, at: now, dayKey: DayKey(now, calendar: calendar))])
    }
}
