import Foundation

// Personal goals and their check-ins kept on the server for their owner only, so a reinstall or a second phone
// gets them back (ADR 0039). The device stays the working copy: everything works offline, changes wait in an
// outbox and are sent when the network is back. HealthKit readings are never sent; a new device reads them from
// Health again.

/// One change to the device's goals, reported by the local repository after it is saved.
public enum GoalChange: Sendable, Hashable {
    case goalSaved(GoalID)
    case goalDeleted(GoalID)
    case entrySaved(ProgressEntryID)
    case entryDeleted(ProgressEntryID, goal: GoalID)
}

/// What the server holds for one owner, deletions included (so a delete on one phone reaches the others).
public struct GoalBackupSnapshot: Sendable, Equatable {
    public var goals: [Goal]
    public var deletedGoalIDs: Set<GoalID>
    public var entries: [ProgressEntry]
    public var deletedEntryIDs: Set<ProgressEntryID>

    public init(
        goals: [Goal] = [],
        deletedGoalIDs: Set<GoalID> = [],
        entries: [ProgressEntry] = [],
        deletedEntryIDs: Set<ProgressEntryID> = []
    ) {
        self.goals = goals
        self.deletedGoalIDs = deletedGoalIDs
        self.entries = entries
        self.deletedEntryIDs = deletedEntryIDs
    }
}

/// The owner-only server copy. Implementations must send only what they are given; the engine decides what that is.
public protocol GoalRemoteBackup: Sendable {
    func fetch(owner: UserID) async throws -> GoalBackupSnapshot
    /// Idempotent: upserts by id, so a retry after a lost response changes nothing.
    func push(
        owner: UserID,
        goals: [Goal],
        deletedGoalIDs: [GoalID],
        entries: [ProgressEntry],
        deletedEntries: [ProgressEntryID: GoalID]
    ) async throws
}

/// The device's working copy, as the engine needs it.
public protocol GoalSyncLocal: Sendable {
    func syncableGoals(ownedBy owner: UserID) async -> [Goal]
    func syncableEntries(ownedBy owner: UserID) async -> [ProgressEntry]
    /// Applies the server copy without reporting changes back. Anything in `pending` is the device's newer
    /// version and is left as it is.
    func mergeRemote(_ snapshot: GoalBackupSnapshot, owner: UserID, pendingGoals: Set<GoalID>, pendingEntries: Set<ProgressEntryID>) async
}

/// Changes not yet confirmed by the server, per account. Survives relaunches.
public struct GoalSyncOutbox: Codable, Sendable, Equatable {
    public var goals: Set<GoalID> = []
    public var deletedGoals: Set<GoalID> = []
    public var entries: Set<ProgressEntryID> = []
    public var deletedEntries: [ProgressEntryID: GoalID] = [:]

    public init() {}

    public var isEmpty: Bool {
        goals.isEmpty && deletedGoals.isEmpty && entries.isEmpty && deletedEntries.isEmpty
    }

    public var count: Int {
        goals.count + deletedGoals.count + entries.count + deletedEntries.count
    }

    var pendingGoals: Set<GoalID> {
        goals.union(deletedGoals)
    }

    var pendingEntries: Set<ProgressEntryID> {
        entries.union(deletedEntries.keys)
    }

    /// Removes what was sent, unless it changed again while it was on its way.
    mutating func confirm(_ sent: GoalSyncOutbox, changedSince: Set<GoalChange>) {
        for id in sent.goals where !changedSince.contains(.goalSaved(id)) {
            goals.remove(id)
        }
        for id in sent.deletedGoals where !changedSince.contains(.goalDeleted(id)) {
            deletedGoals.remove(id)
        }
        for id in sent.entries where !changedSince.contains(.entrySaved(id)) {
            entries.remove(id)
        }
        for (id, goal) in sent.deletedEntries where !changedSince.contains(.entryDeleted(id, goal: goal)) {
            deletedEntries.removeValue(forKey: id)
        }
    }
}

public protocol GoalSyncOutboxStoring: Sendable {
    func outbox(for owner: UserID) async -> GoalSyncOutbox
    func save(_ outbox: GoalSyncOutbox, for owner: UserID) async
}

/// Connects the local repository to an engine created after it, without a window where changes go unreported.
public final class GoalChangeRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: GoalSyncEngine?

    public init() {}

    public func connect(_ engine: GoalSyncEngine?) {
        lock.withLock { self.engine = engine }
    }

    public func forward(_ change: GoalChange) async {
        let engine = lock.withLock { self.engine }
        await engine?.record(change)
    }
}

public enum GoalSyncStatus: Sendable, Equatable {
    /// No account, or sync isn't configured.
    case inactive
    case syncing
    /// Everything on this device is on the server.
    case upToDate(Date)
    /// Changes are waiting; the last attempt failed and will be retried.
    case waiting(changes: Int, retryAt: Date)
}

public actor GoalSyncEngine {
    public static let firstRetry: TimeInterval = 30
    public static let longestRetry: TimeInterval = 60 * 60
    /// Coming back to the app reads the server again (changes from another phone) at most this often.
    public static let pullInterval: TimeInterval = 10 * 60

    private let remote: any GoalRemoteBackup
    private let local: any GoalSyncLocal
    private let outboxStore: any GoalSyncOutboxStoring
    private let now: @Sendable () -> Date
    /// Told about failures (a short label, never data), for beta diagnostics.
    private let reportFailure: (@Sendable (String) async -> Void)?

    private var owner: UserID?
    private var outbox = GoalSyncOutbox()
    private var hasPulled = false
    private var lastPull: Date?
    private var isFlushing = false
    private var changedDuringFlush: Set<GoalChange> = []
    private var retryDelay: TimeInterval = GoalSyncEngine.firstRetry
    private var retryAt: Date?
    public private(set) var status: GoalSyncStatus = .inactive

    public init(
        remote: any GoalRemoteBackup,
        local: any GoalSyncLocal,
        outboxStore: any GoalSyncOutboxStoring,
        now: @escaping @Sendable () -> Date = { Date() },
        reportFailure: (@Sendable (String) async -> Void)? = nil
    ) {
        self.remote = remote
        self.local = local
        self.outboxStore = outboxStore
        self.now = now
        self.reportFailure = reportFailure
    }

    /// The account on this device. Pulls the server copy (restoring goals on a new phone), queues anything
    /// the server is missing, then sends the outbox. `nil` stops syncing.
    public func activate(for owner: UserID?) async {
        guard owner != self.owner || !hasPulled else {
            await sync()
            return
        }
        self.owner = owner
        hasPulled = false
        retryAt = nil
        retryDelay = Self.firstRetry
        guard let owner else {
            outbox = GoalSyncOutbox()
            status = .inactive
            return
        }
        outbox = await outboxStore.outbox(for: owner)
        await sync()
    }

    /// Called by the local repository after every saved change.
    public func record(_ change: GoalChange) async {
        guard let owner else { return }
        switch change {
        case let .goalSaved(id):
            outbox.goals.insert(id)
            outbox.deletedGoals.remove(id)
        case let .goalDeleted(id):
            outbox.goals.remove(id)
            outbox.deletedGoals.insert(id)
        case let .entrySaved(id):
            outbox.entries.insert(id)
            outbox.deletedEntries.removeValue(forKey: id)
        case let .entryDeleted(id, goal):
            outbox.entries.remove(id)
            outbox.deletedEntries[id] = goal
        }
        if isFlushing {
            changedDuringFlush.insert(change)
        }
        await outboxStore.save(outbox, for: owner)
        await flush()
    }

    /// Pulls once per activation, then sends what is waiting. Safe to call often (foreground, pull to refresh).
    public func sync(force: Bool = false) async {
        guard let owner else { return }
        if !force, let retryAt, retryAt > now() {
            return
        }
        if !hasPulled {
            status = .syncing
            do {
                let snapshot = try await remote.fetch(owner: owner)
                guard owner == self.owner else { return }
                await local.mergeRemote(
                    snapshot, owner: owner,
                    pendingGoals: outbox.pendingGoals,
                    pendingEntries: outbox.pendingEntries
                )
                await queueMissing(from: snapshot, owner: owner)
                hasPulled = true
                lastPull = now()
            } catch {
                failed()
                await reportFailure?("pull: \(type(of: error)) \((error as NSError).code)")
                return
            }
        }
        await flush(force: force)
    }

    /// The app came to the front: read the server again if it's been a while, then send what is waiting.
    public func refresh() async {
        if let lastPull, now().timeIntervalSince(lastPull) >= Self.pullInterval {
            hasPulled = false
        }
        await sync()
    }

    public var pendingChanges: Int {
        outbox.count
    }

    // MARK: - Private

    /// Anything on the device the server doesn't have yet (goals made before sync was on, or on a build
    /// without it) is queued, so the server copy heals itself.
    private func queueMissing(from snapshot: GoalBackupSnapshot, owner: UserID) async {
        let known = Set(snapshot.goals.map(\.id)).union(snapshot.deletedGoalIDs)
        let knownEntries = Set(snapshot.entries.map(\.id)).union(snapshot.deletedEntryIDs)
        var changed = false
        for goal in await local.syncableGoals(ownedBy: owner) where !known.contains(goal.id) {
            outbox.goals.insert(goal.id)
            changed = true
        }
        for entry in await local.syncableEntries(ownedBy: owner) where !knownEntries.contains(entry.id) {
            outbox.entries.insert(entry.id)
            changed = true
        }
        if changed {
            await outboxStore.save(outbox, for: owner)
        }
    }

    private func flush(force: Bool = false) async {
        guard let owner, hasPulled, !isFlushing else { return }
        if !force, let retryAt, retryAt > now() {
            return
        }
        guard !outbox.isEmpty else {
            status = .upToDate(now())
            return
        }
        isFlushing = true
        changedDuringFlush = []
        status = .syncing
        let sending = outbox
        let goals = await local.syncableGoals(ownedBy: owner).filter { sending.goals.contains($0.id) }
        let ownedGoals = await Set(local.syncableGoals(ownedBy: owner).map(\.id))
        let entries = await local.syncableEntries(ownedBy: owner).filter { sending.entries.contains($0.id) }
        do {
            try await remote.push(
                owner: owner,
                goals: goals,
                deletedGoalIDs: Array(sending.deletedGoals),
                entries: entries,
                deletedEntries: sending.deletedEntries
            )
            isFlushing = false
            guard owner == self.owner else { return }
            var confirmed = outbox
            confirmed.confirm(sending, changedSince: changedDuringFlush)
            // Ids that no longer exist on the device (or aren't this account's) have nothing left to send.
            let entryIDs = Set(entries.map(\.id))
            for id in confirmed.goals where !ownedGoals.contains(id) && !changedDuringFlush.contains(.goalSaved(id)) {
                confirmed.goals.remove(id)
            }
            for id in confirmed.entries where !entryIDs.contains(id) && sending.entries.contains(id)
                && !changedDuringFlush.contains(.entrySaved(id)) {
                confirmed.entries.remove(id)
            }
            outbox = confirmed
            await outboxStore.save(outbox, for: owner)
            retryAt = nil
            retryDelay = Self.firstRetry
            status = outbox.isEmpty ? .upToDate(now()) : .waiting(changes: outbox.count, retryAt: now())
            if !outbox.isEmpty, !changedDuringFlush.isEmpty {
                await flush()
            }
        } catch {
            isFlushing = false
            failed()
            await reportFailure?("push: \(type(of: error)) \((error as NSError).code)")
        }
    }

    private func failed() {
        let at = now().addingTimeInterval(retryDelay)
        retryAt = at
        retryDelay = min(retryDelay * 2, Self.longestRetry)
        status = .waiting(changes: max(outbox.count, hasPulled ? outbox.count : 1), retryAt: at)
    }
}
