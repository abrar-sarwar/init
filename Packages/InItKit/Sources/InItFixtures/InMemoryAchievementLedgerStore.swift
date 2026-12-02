import Foundation
import InItCore

/// Achievement ledgers held in memory, for previews and tests.
public actor InMemoryAchievementLedgerStore: AchievementLedgerStore {
    private var ledgers: [UserID: AchievementLedger] = [:]

    public init() {}

    public func ledger(for userID: UserID) async -> AchievementLedger {
        ledgers[userID] ?? AchievementLedger()
    }

    @discardableResult
    public func update(
        for userID: UserID,
        _ change: @Sendable (inout AchievementLedger) -> [AchievementUnlock]
    ) async -> [AchievementUnlock] {
        var ledger = ledgers[userID] ?? AchievementLedger()
        let result = change(&ledger)
        ledgers[userID] = ledger
        return result
    }
}

/// A stand-in server for tests and previews: keeps unlocks by idempotency key, can be told to fail.
public actor FakeAchievementRemote: AchievementRemoteSyncing {
    public private(set) var submissions: [AchievementUnlock] = []
    public private(set) var submitCalls = 0
    public private(set) var socialEvents: [AchievementEvent] = []
    /// How many times `submitSocialEvents` was called, and how many events it was handed in total.
    public private(set) var socialSubmitCalls = 0
    public private(set) var socialEventsSent = 0
    private var stored: [String: AchievementUnlock] = [:]
    private var failuresRemaining: Int

    public init(failFirst failures: Int = 0, seeded: [AchievementUnlock] = []) {
        failuresRemaining = failures
        for unlock in seeded {
            stored[unlock.idempotencyKey] = unlock
        }
    }

    public func submit(_ unlock: AchievementUnlock) async throws {
        submitCalls += 1
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw URLError(.notConnectedToInternet)
        }
        // Same key twice is one unlock; the earliest time wins, as on the server.
        if let existing = stored[unlock.idempotencyKey], existing.unlockedAt <= unlock.unlockedAt {
            return
        }
        stored[unlock.idempotencyKey] = unlock
        submissions.append(unlock)
    }

    public func fetchUnlocks() async throws -> [AchievementUnlock] {
        Array(stored.values)
    }

    public func submitSocialEvents(_ events: [AchievementEvent]) async throws {
        socialSubmitCalls += 1
        socialEventsSent += events.count
        socialEvents.append(contentsOf: events.filter { event in !socialEvents.contains { $0.idempotencyKey == event.idempotencyKey } })
    }

    public var storedUnlocks: [AchievementUnlock] {
        Array(stored.values)
    }
}
