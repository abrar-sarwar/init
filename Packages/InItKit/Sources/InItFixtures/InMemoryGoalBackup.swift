import Foundation
import InItCore

/// In-memory stand-in for the owner-only server copy of goals (`SupabaseGoalBackup`). Can be told to fail like
/// a dropped connection. For tests and offline development.
public actor InMemoryGoalRemoteBackup: GoalRemoteBackup {
    public private(set) var goals: [UserID: [GoalID: Goal]] = [:]
    public private(set) var deletedGoals: [UserID: Set<GoalID>] = [:]
    public private(set) var entries: [UserID: [ProgressEntryID: ProgressEntry]] = [:]
    public private(set) var deletedEntries: [UserID: Set<ProgressEntryID>] = [:]
    public private(set) var pushCount = 0
    public private(set) var fetchCount = 0
    private var failing = false

    public init() {}

    public func setFailing(_ value: Bool) {
        failing = value
    }

    public func fetch(owner: UserID) async throws -> GoalBackupSnapshot {
        fetchCount += 1
        if failing {
            throw URLError(.notConnectedToInternet)
        }
        return GoalBackupSnapshot(
            goals: Array((goals[owner] ?? [:]).values),
            deletedGoalIDs: deletedGoals[owner] ?? [],
            entries: Array((entries[owner] ?? [:]).values),
            deletedEntryIDs: deletedEntries[owner] ?? []
        )
    }

    public func push(
        owner: UserID,
        goals newGoals: [Goal],
        deletedGoalIDs: [GoalID],
        entries newEntries: [ProgressEntry],
        deletedEntries removed: [ProgressEntryID: GoalID]
    ) async throws {
        if failing {
            throw URLError(.notConnectedToInternet)
        }
        pushCount += 1
        for goal in newGoals {
            goals[owner, default: [:]][goal.id] = goal
            deletedGoals[owner]?.remove(goal.id)
        }
        for id in deletedGoalIDs {
            goals[owner]?[id] = nil
            deletedGoals[owner, default: []].insert(id)
        }
        for entry in newEntries {
            entries[owner, default: [:]][entry.id] = entry
            deletedEntries[owner]?.remove(entry.id)
        }
        for id in removed.keys {
            entries[owner]?[id] = nil
            deletedEntries[owner, default: []].insert(id)
        }
    }
}

public actor InMemoryGoalSyncOutboxStore: GoalSyncOutboxStoring {
    private var outboxes: [UserID: GoalSyncOutbox] = [:]

    public init() {}

    public func outbox(for owner: UserID) async -> GoalSyncOutbox {
        outboxes[owner] ?? GoalSyncOutbox()
    }

    public func save(_ outbox: GoalSyncOutbox, for owner: UserID) async {
        outboxes[owner] = outbox
    }
}
