import Foundation
import InItCore
import InItDesignSystem
import Observation

@MainActor
@Observable
public final class MiloViewModel {
    public private(set) var suggestions: LoadState<[MiloSuggestion]> = .idle
    public private(set) var expression: MiloExpression = .thinking
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func load() async {
        if case .loading = suggestions {
            return
        }
        suggestions = .loading
        do {
            let now = dependencies.dateProvider.now()
            let goals = try await dependencies.goals.goals(ownedBy: dependencies.currentUserID)
            var snapshots: [ProgressSnapshot] = []
            for goal in goals {
                let entries = try await dependencies.goals.entries(for: goal.id)
                snapshots.append(dependencies.engine.snapshot(for: goal, entries: entries, asOf: now))
            }
            let result = try await dependencies.milo.suggestions(for: goals, snapshots: snapshots)
            expression = MiloExpression(rawValue: dependencies.milo.mood(for: snapshots).rawValue) ?? .happy
            suggestions = .loaded(result)
        } catch {
            suggestions = .failed(message: String(describing: error))
        }
    }
}
