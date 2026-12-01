import Foundation
import InItCore

/// In-memory completion records for previews and tests. Nothing survives the process.
public actor InMemoryCompletionRepository: CompletionRepository {
    private var book: CompletionBook

    public init(book: CompletionBook = CompletionBook()) {
        self.book = book
    }

    public func completions(for goalID: GoalID) async -> [PeriodCompletion] {
        book.completions(for: goalID)
    }

    @discardableResult
    public func record(_ completions: [PeriodCompletion]) async -> [PeriodCompletion] {
        book.record(completions)
    }
}
