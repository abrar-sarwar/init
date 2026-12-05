import Foundation
import InItCore

/// Every file key the app writes into `LocalStore`, and every UserDefaults key that holds something about a person, with
/// what happens to it when the person signs out and when the account is deleted.
///
/// Policy (documented in `docs/SECURITY.md`, "What is wiped on this device"):
/// - Sign out removes only what must not survive to the next account on this device: Health, location and other
///   personal tracking data (`wipedOnSignOut`). Everything else is kept for the person's next sign-in.
/// - Deleting the account removes everything above and everything else the account touched (`wipedOnDeletion`).
///   Stores that are a per-account partition are cleaned for that account only. Stores that are one shared local
///   "world" (circles, messages, blocks, challenges, commitments and the like: there is no server copy on this device
///   to keep them consistent) are removed as a whole, because they cannot be split per account here.
/// - `notPersonal` is for keys that hold nothing about a person, with the reason.
///
/// A test scans the sources for key literals and fails when one is missing here, so a new store cannot ship without
/// a decision. See `LocalDataRegistryTests`.
public enum LocalDataRegistry {
    public enum Policy: Sendable, Hashable {
        case wipedOnSignOut
        case wipedOnDeletion
        case notPersonal(String)
    }

    public enum Medium: Sendable, Hashable {
        /// A JSON file in `LocalStore`.
        case file
        /// A UserDefaults key.
        case defaults
    }

    public struct Entry: Sendable, Hashable {
        /// The exact key, or the fixed start of a key that continues with an id (`isPrefix`).
        public let key: String
        public let isPrefix: Bool
        public let medium: Medium
        public let policy: Policy
        /// `true`: the whole file/key disappears on deletion (so a test can check it). `false`: cleaned per account inside it.
        public let removedWholesale: Bool

        init(_ key: String, prefix: Bool = false, _ policy: Policy, medium: Medium = .file, wholesale: Bool = false) {
            self.key = key
            isPrefix = prefix
            self.medium = medium
            self.policy = policy
            removedWholesale = wholesale
        }

        func matches(_ literal: String) -> Bool {
            isPrefix ? literal.hasPrefix(key) : literal == key
        }
    }

    public static let entries: [Entry] = [
        // Health, location, tracking: gone at sign-out.
        Entry("tracking", .wipedOnSignOut),
        Entry("group-commitment-tracking-links", .wipedOnSignOut),
        Entry("group-contribution-outbox", .wipedOnSignOut),
        Entry("health-records", .wipedOnSignOut),
        Entry("nutrition", .wipedOnSignOut),
        Entry("goal-health-entries", .wipedOnSignOut),
        // Per-account partitions, cleaned for the account on deletion.
        Entry("goals", .wipedOnDeletion),
        Entry("goal-sync-outbox-", prefix: true, .wipedOnDeletion),
        Entry("diagnostics-queue", .wipedOnDeletion),
        Entry("achievements", .wipedOnDeletion),
        Entry("achievement-ledger", .wipedOnDeletion),
        Entry("reward-inventory", .wipedOnDeletion),
        Entry("rewards", .wipedOnDeletion),
        Entry("wrapped-preferences", .wipedOnDeletion),
        Entry("dashboards", .wipedOnDeletion),
        Entry("circle-achievement-cache", .wipedOnDeletion),
        Entry("circle-celebrations", .wipedOnDeletion),
        Entry("profiles", .wipedOnDeletion),
        Entry("onboarding-drafts", .wipedOnDeletion),
        Entry("milo-look-", prefix: true, .wipedOnDeletion, wholesale: true),
        Entry("profile-cosmetics-", prefix: true, .wipedOnDeletion, wholesale: true),
        Entry("profile-pictures-", prefix: true, .wipedOnDeletion, wholesale: true),
        Entry("profile-media-copies", .wipedOnDeletion, wholesale: true),
        Entry("inbox-", prefix: true, .wipedOnDeletion, wholesale: true),
        // One file per account: notification history, delivery log, preferences (LocalNotificationBookStore).
        Entry("notifications-", prefix: true, .wipedOnDeletion, wholesale: true),
        Entry("circle-sync-", prefix: true, .wipedOnDeletion, wholesale: true),
        Entry("media", .wipedOnDeletion),
        // The device's accounts: the local auth repository removes the account itself on deletion.
        Entry("auth", .notPersonal("local development accounts; removed by LocalAuthRepository.deleteAccount")),
        // Shared local worlds: removed as a whole on deletion (they cannot be split per account on this device).
        Entry("completions", .wipedOnDeletion, wholesale: true),
        Entry("circles", .wipedOnDeletion, wholesale: true),
        Entry("messages", .wipedOnDeletion, wholesale: true),
        Entry("blocks", .wipedOnDeletion, wholesale: true),
        Entry("challenges", .wipedOnDeletion, wholesale: true),
        Entry("sponsored-challenges", .wipedOnDeletion, wholesale: true),
        Entry("collective", .wipedOnDeletion, wholesale: true),
        Entry("focus-rooms", .wipedOnDeletion, wholesale: true),
        Entry("group-commitments", .wipedOnDeletion, wholesale: true),
        Entry("circle-activity", .wipedOnDeletion, wholesale: true),
        Entry("circle-achievements", .wipedOnDeletion, wholesale: true),
        Entry("videos", .wipedOnDeletion, wholesale: true),
        // UserDefaults.
        Entry("init.milo.savedChallengeIdeas", .wipedOnDeletion, medium: .defaults),
        Entry("tutorial.progress.", prefix: true, .wipedOnDeletion, medium: .defaults),
        Entry("focusTimer.", prefix: true, .wipedOnDeletion, medium: .defaults),
        Entry("init.presence.device", .wipedOnDeletion, medium: .defaults),
        Entry("account.deletion.pending", .notPersonal("account ids only, cleared once the device is wiped for them"), medium: .defaults),
    ]

    /// The entry that decides a key literal found in the sources, if any.
    public static func entry(for literal: String, medium: Medium) -> Entry? {
        entries.first { $0.medium == medium && $0.matches(literal) }
    }
}

/// Removes whole files from the local store (shared local worlds and per-account files) and forgets the in-memory copy a
/// repository may be holding, so a cached book is not written back.
public struct LocalStoreKeyWiper: LocalDataWiping {
    private let store: LocalStore
    private let keys: @Sendable (UserID) -> [String]
    private let prefixes: @Sendable (UserID) -> [String]
    private let discard: @Sendable () async -> Void

    public init(
        store: LocalStore,
        keys: @escaping @Sendable (UserID) -> [String] = { _ in [] },
        prefixes: @escaping @Sendable (UserID) -> [String] = { _ in [] },
        discard: @escaping @Sendable () async -> Void = {}
    ) {
        self.store = store
        self.keys = keys
        self.prefixes = prefixes
        self.discard = discard
    }

    public func wipeLocalData(for userID: UserID) async {
        for key in keys(userID) {
            await store.remove(key: key)
        }
        for prefix in prefixes(userID) {
            await store.remove(keysWithPrefix: prefix)
        }
        await discard()
    }
}
