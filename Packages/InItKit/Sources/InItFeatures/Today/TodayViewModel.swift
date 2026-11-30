import Foundation
import InItCore
import Observation

@MainActor
@Observable
public final class TodayViewModel {
    public private(set) var state: LoadState<[GoalProgressItem]> = .idle
    public let greeting: String
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        greeting = Self.greeting(for: dependencies.dateProvider.now())
    }

    public var completedCount: Int {
        state.value?.filter(\.snapshot.isComplete).count ?? 0
    }

    public func load() async {
        if case .loading = state {
            return
        }
        state = .loading
        do {
            let now = dependencies.dateProvider.now()
            let goals = try await dependencies.goals.goals(ownedBy: dependencies.currentUserID)
            var items: [GoalProgressItem] = []
            for goal in goals {
                let entries = try await dependencies.goals.entries(for: goal.id)
                items.append(GoalProgressItem(goal: goal, snapshot: dependencies.engine.snapshot(for: goal, entries: entries, asOf: now)))
            }
            // Unfinished goals first, then by title so the list is stable.
            items.sort { lhs, rhs in
                if lhs.snapshot.isComplete != rhs.snapshot.isComplete {
                    return !lhs.snapshot.isComplete
                }
                return lhs.goal.title < rhs.goal.title
            }
            state = .loaded(items)
        } catch {
            state = .failed(message: String(describing: error))
        }
    }

    static func greeting(for date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        switch calendar.component(.hour, from: date) {
        case 5 ..< 12: "Good morning"
        case 12 ..< 17: "Good afternoon"
        case 17 ..< 22: "Good evening"
        default: "Hello"
        }
    }
}
