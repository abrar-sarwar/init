import Foundation
import InItCore

/// Wrapped preferences kept on this device, one entry per account. Device-local by design: they are
/// a convenience, and the preview before every share is what decides what leaves the app.
public actor LocalWrappedPreferencesStore: WrappedPreferencesStoring, LocalDataWiping {
    private static let key = "wrapped-preferences"
    private let store: LocalStore
    private var all: [String: WrappedPreferences]?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> [String: WrappedPreferences] {
        if let all {
            return all
        }
        let value = await store.load([String: WrappedPreferences].self, key: Self.key) ?? [:]
        if let all {
            return all
        }
        all = value
        return value
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        guard value[userID.description] != nil else { return }
        value[userID.description] = nil
        all = value
        await store.save(value, key: Self.key)
    }

    public func preferences(for user: UserID) async -> WrappedPreferences {
        await loaded()[user.description] ?? .standard
    }

    public func save(_ preferences: WrappedPreferences, for user: UserID) async {
        var value = await loaded()
        value[user.description] = preferences
        all = value
        await store.save(value, key: Self.key)
    }
}
