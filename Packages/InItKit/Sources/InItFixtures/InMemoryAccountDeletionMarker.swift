import Foundation
import InItCore

/// In-memory stand-in for the "deletion pending" marks (previews and tests).
public actor InMemoryAccountDeletionMarker: AccountDeletionMarking {
    private var marked: [UserID] = []

    public init(pending: [UserID] = []) {
        marked = pending
    }

    public func markPending(_ user: UserID) {
        if !marked.contains(user) {
            marked.append(user)
        }
    }

    public func pending() -> [UserID] {
        marked
    }

    public func clear(_ user: UserID) {
        marked.removeAll { $0 == user }
    }
}
