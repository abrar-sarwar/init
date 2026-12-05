import Foundation
import InItCore

/// Onboarding drafts on the device, one per account, so an interrupted onboarding resumes where
/// it stopped. Removed when onboarding finishes.
public actor LocalOnboardingDraftStore: OnboardingDraftStoring {
    private let store: LocalStore
    private var drafts: [String: OnboardingDraft]?
    private static let key = "onboarding-drafts"

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> [String: OnboardingDraft] {
        if let drafts {
            return drafts
        }
        let value = await store.load([String: OnboardingDraft].self, key: Self.key) ?? [:]
        if let drafts {
            return drafts
        }
        drafts = value
        return value
    }

    private func persist(_ value: [String: OnboardingDraft]) async {
        drafts = value
        await store.save(value, key: Self.key)
    }

    public func draft(for userID: UserID) async -> OnboardingDraft? {
        await loaded()[userID.description]
    }

    public func save(_ draft: OnboardingDraft, for userID: UserID) async {
        var value = await loaded()
        value[userID.description] = draft
        await persist(value)
    }

    public func clear(for userID: UserID) async {
        var value = await loaded()
        guard value.removeValue(forKey: userID.description) != nil else { return }
        await persist(value)
    }
}

/// The block list on the device. Applied wherever one person's data is shown to another.
public actor LocalBlockRepository: BlockRepository {
    private let store: LocalStore
    private var book: BlockBook?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = nil
    }

    private static let key = "blocks"

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> BlockBook {
        if let book {
            return book
        }
        let value = await store.load(BlockBook.self, key: Self.key) ?? BlockBook()
        if let book {
            return book
        }
        book = value
        return value
    }

    public func hidden(from userID: UserID) async -> Set<UserID> {
        await loaded().hidden(from: userID)
    }

    public func isBlocked(_ user: UserID, by blocker: UserID) async -> Bool {
        await loaded().blocked(by: blocker).contains(user)
    }

    /// The people blocked on this device, without names: the block list holds only ids. The screen names them from
    /// the profiles the app already has (on a device without sync, every profile is local and still readable).
    public func blockedPeople(by blocker: UserID) async -> [BlockedPerson] {
        await loaded().blocked(by: blocker).map { BlockedPerson(id: $0) }
    }

    public func setBlocked(_ isBlocked: Bool, user: UserID, by blocker: UserID) async {
        var value = await loaded()
        value.setBlocked(isBlocked, user: user, by: blocker)
        book = value
        await store.save(value, key: Self.key)
    }
}
