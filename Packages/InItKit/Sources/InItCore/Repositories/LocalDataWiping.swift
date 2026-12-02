import Foundation

/// A store that keeps one account's data on this device and can remove it.
public protocol LocalDataWiping: Sendable {
    /// Removes everything this store holds for `userID`, and nothing for any other account.
    func wipeLocalData(for userID: UserID) async
}

/// A wipe written as a closure, for data that is a single file or lives outside a store type.
public struct ClosureDataWiper: LocalDataWiping {
    private let action: @Sendable (UserID) async -> Void

    public init(_ action: @escaping @Sendable (UserID) async -> Void) {
        self.action = action
    }

    public func wipeLocalData(for userID: UserID) async {
        await action(userID)
    }
}

/// The device-local stores to clear when an account goes away.
///
/// - Signing out removes the Health-derived and location data (activity readings, anchors, saved gyms,
///   visits, body measurements, nutrition): it belongs to the person, not to whoever opens the app next.
/// - Deleting the account removes all of that and the account's goals, check-ins, achievements, rewards,
///   Wrapped choices and reminders as well.
///
/// What the server holds for an account is removed by the server's own account deletion, not here.
public struct LocalDataWipers: Sendable {
    public var health: [any LocalDataWiping]
    public var account: [any LocalDataWiping]

    public init(health: [any LocalDataWiping] = [], account: [any LocalDataWiping] = []) {
        self.health = health
        self.account = account
    }

    public func wipeAfterSignOut(for userID: UserID) async {
        for store in health {
            await store.wipeLocalData(for: userID)
        }
    }

    public func wipeAfterDeletion(for userID: UserID) async {
        await wipeAfterSignOut(for: userID)
        for store in account {
            await store.wipeLocalData(for: userID)
        }
    }
}

public extension HealthRecordsBook {
    /// Drops one account's readings, profile, plans and import bookkeeping.
    mutating func removeAll(for user: UserID) {
        measurements.removeAll { $0.ownerID == user }
        plans.removeAll { $0.ownerID == user }
        profiles[user.description] = nil
        hiddenSamples[user.description] = nil
        lastHealthImport[user.description] = nil
    }
}

public extension NutritionBook {
    /// Drops one account's meals, targets, settings and saved meals.
    mutating func removeAll(for user: UserID) {
        entries.removeAll { $0.ownerID == user }
        targets[user.description] = nil
        settings?[user.description] = nil
        savedMeals?.removeAll { $0.ownerID == user }
    }
}
