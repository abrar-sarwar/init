import Foundation
import InItCore

/// The active focus session, kept in UserDefaults under the account's id so a different account never sees it.
public final class UserDefaultsActiveFocusSessionStore: ActiveFocusSessionStoring, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ owner: UserID) -> String {
        "init.focus.active.\(owner.rawValue.uuidString)"
    }

    public func load(for owner: UserID) -> ActiveFocusSession? {
        guard let data = defaults.data(forKey: key(owner)) else { return nil }
        return try? JSONDecoder().decode(ActiveFocusSession.self, from: data)
    }

    public func save(_ session: ActiveFocusSession?, for owner: UserID) {
        if let session, let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: key(owner))
        } else {
            defaults.removeObject(forKey: key(owner))
        }
    }
}

/// Finished sessions, kept on the device per account. Capped so it can't grow without bound.
public actor UserDefaultsFocusHistory: FocusHistoryStoring {
    private let defaults: UserDefaults
    private static let limit = 3000

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ owner: UserID) -> String {
        "init.focus.history.\(owner.rawValue.uuidString)"
    }

    private func load(_ owner: UserID) -> [FocusSessionRecord] {
        guard let data = defaults.data(forKey: key(owner)) else { return [] }
        return (try? JSONDecoder().decode([FocusSessionRecord].self, from: data)) ?? []
    }

    public func records(for owner: UserID) -> [FocusSessionRecord] {
        load(owner).sorted { $0.startedAt < $1.startedAt }
    }

    public func save(_ record: FocusSessionRecord) {
        var all = load(record.ownerID).filter { $0.id != record.id }
        all.append(record)
        all = Array(all.sorted { $0.startedAt < $1.startedAt }.suffix(Self.limit))
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: key(record.ownerID))
        }
    }

    public func removeAll(for owner: UserID) {
        defaults.removeObject(forKey: key(owner))
    }
}
