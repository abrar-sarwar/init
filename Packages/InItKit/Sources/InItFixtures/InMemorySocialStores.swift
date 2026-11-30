import Foundation
import InItCore

/// In-memory onboarding drafts for previews and tests. Nothing survives the process.
public actor InMemoryOnboardingDraftStore: OnboardingDraftStoring {
    private var drafts: [UserID: OnboardingDraft]

    public init(drafts: [UserID: OnboardingDraft] = [:]) {
        self.drafts = drafts
    }

    public func draft(for userID: UserID) async -> OnboardingDraft? {
        drafts[userID]
    }

    public func save(_ draft: OnboardingDraft, for userID: UserID) async {
        drafts[userID] = draft
    }

    public func clear(for userID: UserID) async {
        drafts[userID] = nil
    }
}

/// In-memory block list for previews and tests.
public actor InMemoryBlockRepository: BlockRepository {
    private var book: BlockBook

    public init(book: BlockBook = BlockBook()) {
        self.book = book
    }

    public func hidden(from userID: UserID) async -> Set<UserID> {
        book.hidden(from: userID)
    }

    public func isBlocked(_ user: UserID, by blocker: UserID) async -> Bool {
        book.blocked(by: blocker).contains(user)
    }

    public func setBlocked(_ isBlocked: Bool, user: UserID, by blocker: UserID) async {
        book.setBlocked(isBlocked, user: user, by: blocker)
    }
}
