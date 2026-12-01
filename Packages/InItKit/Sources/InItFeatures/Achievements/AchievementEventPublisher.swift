import Foundation
import InItCore

public extension Notification.Name {
    /// Posted (on any thread) after the ledger gained an unlock that should be celebrated.
    static let achievementsUnlocked = Notification.Name("InIt.achievementsUnlocked")
}

/// The one door every achievement-relevant fact goes through (ADR 0016).
///
/// Code paths that already exist (creating a goal, completing a period, finishing a focus session,
/// joining or creating a circle, finishing a challenge) hand it normalized events. It folds them
/// into the ledger, records what unlocked, hands out the free cosmetics that go with it, and queues
/// the unlock for the server. No screen decides anything: views only show what the ledger says.
public struct AchievementEventPublisher: Sendable {
    private let dependencies: AppDependencies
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
    @discardableResult
    public func publish(_ events: [AchievementEvent], celebrate: Bool = true) async -> [AchievementUnlock] {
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
        let rewards = fresh.reduce(into: Set<CosmeticRef>()) { $0.formUnion(dependencies.cosmetics.rewards(for: $1.achievementID)) }
        if !rewards.isEmpty {
            await dependencies.achievements.grant(rewards, to: userID)
        }
        NotificationCenter.default.post(name: .achievementsUnlocked, object: nil)
        if dependencies.achievementSync != nil {
            let copy = self
            Task.detached { await copy.syncPending() }
        }
        return fresh
    }

    /// Sends the facts the server checks for itself (circle membership, challenge results). Health never.
    private func shareSocial(_ events: [AchievementEvent]) async {
        guard let remote = dependencies.achievementSync else { return }
        let social = events.filter(\.isServerShareable)
        guard !social.isEmpty else { return }
        try? await remote.submitSocialEvents(social)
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
                await dependencies.achievementLedger.update(for: userID) { $0.markSynced(key)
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
