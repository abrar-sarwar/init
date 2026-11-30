import Foundation
import InItCore
import Observation

/// The daily dashboard: today's commitments, what's done, and what Milo has to say.
@MainActor
@Observable
public final class TodayViewModel {
    public private(set) var state: LoadState<[GoalProgressItem]> = .idle
    public private(set) var encouragement: String?
    public private(set) var lastQuickCheckIn: GoalID?
    /// Achievements earned since the last look, waiting to be celebrated.
    public private(set) var celebration: [Achievement] = []
    /// Bumped after every load so dependent sections (challenges) refresh with the goals.
    public private(set) var loadCount = 0
    public let greeting: String
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        greeting = Self.greeting(for: dependencies.dateProvider.now())
    }

    public var items: [GoalProgressItem] {
        state.value ?? []
    }

    /// Commitments still open in their current period, most urgent (daily) first.
    public var open: [GoalProgressItem] {
        items.filter { !$0.snapshot.isComplete }
    }

    public var done: [GoalProgressItem] {
        items.filter(\.snapshot.isComplete)
    }

    public var completedCount: Int {
        done.count
    }

    public var dateLine: String {
        dependencies.dateProvider.now().formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    public func load() async {
        if case .loading = state {
            return
        }
        if case .idle = state {
            state = .loading
        }
        do {
            let now = dependencies.dateProvider.now()
            // Pull in anything automatic sources have seen since last time. Idempotent and quiet:
            // sources that aren't connected are simply skipped.
            await TrackingCoordinator(dependencies: dependencies).sync()
            // Step goals made before a source could be chosen keep the original Health step sync.
            if let activity = dependencies.activity {
                await StepSync(tracking: activity, goals: dependencies.goals).sync(userID: dependencies.currentUserID, now: now)
            }
            let goals = try await dependencies.goals.goals(ownedBy: dependencies.currentUserID)
            var items: [GoalProgressItem] = []
            var snapshots: [ProgressSnapshot] = []
            for goal in goals {
                let entries = try await dependencies.goals.entries(for: goal.id)
                let snapshot = dependencies.engine.snapshot(for: goal, entries: entries, asOf: now)
                snapshots.append(snapshot)
                items.append(GoalProgressItem(goal: goal, snapshot: snapshot))
            }
            items.sort { lhs, rhs in
                if lhs.snapshot.isComplete != rhs.snapshot.isComplete {
                    return !lhs.snapshot.isComplete
                }
                if lhs.goal.target.cadence.isRecurring != rhs.goal.target.cadence.isRecurring {
                    return lhs.goal.target.cadence.isRecurring
                }
                return lhs.goal.createdAt < rhs.goal.createdAt
            }
            state = .loaded(items)
            loadCount += 1
            let suggestions = await (try? dependencies.milo.suggestions(for: goals, snapshots: snapshots)) ?? []
            encouragement = suggestions.first.map { "\($0.headline). \($0.body)" }
            let summary = await AchievementCenter(dependencies: dependencies).refresh()
            for achievement in summary.newlyEarned where !celebration.contains(achievement) {
                celebration.append(achievement)
            }
        } catch {
            state = .failed(message: String(describing: error))
        }
    }

    public func dismissCelebration() {
        celebration = []
    }

    /// Names of the free cosmetics the pending achievements unlocked.
    public var celebrationRewards: [String] {
        celebration.flatMap { achievement in
            dependencies.cosmetics.items.filter { $0.unlock == .achievement(achievement.id) }.map(\.name)
        }
    }

    /// +1 / done for count and completion goals, straight from the card.
    public func quickCheckIn(_ goal: Goal) async -> Bool {
        guard let entry = CheckInViewModel.quickEntry(for: goal) else { return false }
        do {
            try await dependencies.goals.record(entry)
            lastQuickCheckIn = goal.id
            await load()
            return true
        } catch {
            return false
        }
    }

    public static func canQuickCheckIn(_ goal: Goal) -> Bool {
        CheckInViewModel.quickEntry(for: goal) != nil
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
