import Foundation
import InItCore

/// Milo's explicit preferences, kept on the device under the account's id so another account never sees them.
/// Removed when the account is deleted (`LocalDataWipers`) and from Milo's AI settings.
public actor UserDefaultsMiloPreferenceStore: MiloPreferenceStore, LocalDataWiping {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ user: UserID) -> String {
        "init.milo.preferences.\(user.rawValue.uuidString)"
    }

    public func preferences(for user: UserID) -> MiloPreferences {
        defaults.data(forKey: key(user)).flatMap { try? JSONDecoder().decode(MiloPreferences.self, from: $0) } ?? .none
    }

    public func save(_ preferences: MiloPreferences, for user: UserID) {
        if preferences.isEmpty {
            defaults.removeObject(forKey: key(user))
        } else if let data = try? JSONEncoder().encode(preferences) {
            defaults.set(data, forKey: key(user))
        }
    }

    public func remove(for user: UserID) {
        defaults.removeObject(forKey: key(user))
    }

    public func wipeLocalData(for userID: UserID) {
        remove(for: userID)
    }
}
