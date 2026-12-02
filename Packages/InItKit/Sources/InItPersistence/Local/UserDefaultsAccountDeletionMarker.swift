import Foundation
import InItCore

/// "A deletion was started for this account" marks, kept in UserDefaults (account ids only, no personal data). They are
/// written before the server is asked and cleared once the device has been wiped for that account, so a deletion whose
/// answer was lost still ends with a clean device at the next launch.
public final class UserDefaultsAccountDeletionMarker: AccountDeletionMarking, @unchecked Sendable {
    public static let key = "account.deletion.pending"
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func read() -> [String] {
        defaults.stringArray(forKey: Self.key) ?? []
    }

    public func markPending(_ user: UserID) async {
        lock.withLock {
            var all = read()
            if !all.contains(user.description) {
                all.append(user.description)
            }
            defaults.set(all, forKey: Self.key)
        }
    }

    public func pending() async -> [UserID] {
        lock.withLock { read().compactMap { UUID(uuidString: $0).map(UserID.init) } }
    }

    public func clear(_ user: UserID) async {
        lock.withLock {
            let remaining = read().filter { $0 != user.description }
            if remaining.isEmpty {
                defaults.removeObject(forKey: Self.key)
            } else {
                defaults.set(remaining, forKey: Self.key)
            }
        }
    }
}
