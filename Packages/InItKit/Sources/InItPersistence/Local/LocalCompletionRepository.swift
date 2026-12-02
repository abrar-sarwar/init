import Foundation
import InItCore

/// Completion records in the local development store (`completions.json`).
///
/// One record per goal and period, added once and never rewritten (`CompletionBook`). With a
/// backend the same rule is the primary key of `goal_period_completions`, so the server decides
/// when two devices complete the same period at once.
public actor LocalCompletionRepository: CompletionRepository {
    private static let key = "completions"
    private let store: LocalStore
    private var book: CompletionBook?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = nil
    }

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> CompletionBook {
        if let book {
            return book
        }
        let value = await store.load(CompletionBook.self, key: Self.key) ?? CompletionBook()
        if let book {
            return book
        }
        book = value
        return value
    }

    public func completions(for goalID: GoalID) async -> [PeriodCompletion] {
        await loaded().completions(for: goalID)
    }

    @discardableResult
    public func record(_ completions: [PeriodCompletion]) async -> [PeriodCompletion] {
        guard !completions.isEmpty else { return [] }
        // Read and decide in one step, without an await in between: two calls arriving together
        // cannot both find the period unrecorded.
        var value = await loaded()
        if let current = book {
            value = current
        }
        let added = value.record(completions)
        guard !added.isEmpty else { return [] }
        book = value
        await store.save(value, key: Self.key)
        return added
    }
}
