import InItCore
import InItDesignSystem
import SwiftUI

/// What changing a commitment's tracking does to the goal. Pure, so the rule is testable.
public enum GoalTrackingChange {
    /// - Turning tracking on with a source that differs from the goal's starts counting from `now`,
    ///   so what the old source already counted stays counted once and nothing is counted twice.
    /// - Turning it off returns the goal to check-ins by hand. Entries already recorded are untouched.
    public static func apply(isTracking: Bool, source: TrackingSourceID?, to goal: Goal, now: Date) -> Goal {
        var goal = goal
        if isTracking, let source {
            goal.tracking = .automaticWhenAuthorized
            if goal.trackingSource != source {
                goal.trackingSource = source
                goal.trackingSince = now
            }
        } else {
            goal.tracking = .manual
            goal.trackingSource = nil
            goal.trackingSince = nil
        }
        return goal
    }

    /// Sources the registry offers for this goal as it stands, best first.
    public static func suitableSources(for goal: Goal) -> [TrackingSource] {
        TrackingImporter.suitableSources(metric: goal.target.metric, category: goal.category, hint: goal.title)
            .compactMap(TrackingSource.source)
    }
}

/// The "Automatically tracked" card on a goal's detail screen, where tracking can still be changed
/// after the goal was made. Shown whenever the registry offers a source for the commitment.
@MainActor
struct GoalTrackingCard: View {
    let goal: Goal
    let dependencies: AppDependencies
    let onChanged: () -> Void
    @State private var model: AutomaticTrackingCardModel
    /// Set when visits to a saved gym count toward this goal as well.
    @State private var gymLine: String?
    @State private var showSettings = false
    @Environment(\.colors) private var colors

    init(goal: Goal, dependencies: AppDependencies, onChanged: @escaping () -> Void) {
        self.goal = goal
        self.dependencies = dependencies
        self.onChanged = onChanged
        let goalID = goal.id
        let suitable = AutomaticTrackingCardModel.choices(
            from: GoalTrackingChange.suitableSources(for: goal),
            keeping: goal.trackingSource
        )
        _model = State(initialValue: AutomaticTrackingCardModel(
            dependencies: dependencies,
            suitable: suitable,
            source: goal.tracking == .automaticWhenAuthorized ? goal.trackingSource : nil,
            isTracking: goal.tracking == .automaticWhenAuthorized && goal.trackingSource != nil,
            onChange: { isTracking, source in
                // Read the goal again: it may have been edited while the system sheet was up.
                guard var fresh = try? await dependencies.goals.goal(id: goalID) else { return }
                fresh = GoalTrackingChange.apply(isTracking: isTracking, source: source, to: fresh, now: dependencies.dateProvider.now())
                try? await dependencies.goals.save(fresh)
                onChanged()
            }
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            AutomaticallyTrackedCard(model: model)
            if model.isOffered {
                if let gymLine {
                    Text(gymLine).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .accessibilityIdentifier("goal.tracking.gym")
                }
                Button("All tracking settings") { showSettings = true }
                    .buttonStyle(.inIt(.tertiary))
                    .accessibilityIdentifier("goal.tracking.settings")
            }
        }
        .task(id: goal.trackingSource) { await refreshGym() }
        .sheet(isPresented: $showSettings, onDismiss: { Task { await model.refresh() } }) {
            TrackingSettingsView(viewModel: TrackingSettingsViewModel(dependencies: dependencies))
        }
    }

    private func refreshGym() async {
        guard goal.tracking == .automaticWhenAuthorized else {
            gymLine = nil
            return
        }
        let gym = await dependencies.tracking.store.gymSettings()
        let names = gym.locations.map(\.name)
        gymLine = GymPickup.applies(to: goal) && gym.countsVisits(for: goal.id) && !names.isEmpty
            ? "Visits to \(names.count == 1 ? names[0] : "your saved places") count too."
            : nil
    }
}

#if os(iOS)
    #Preview("Goal tracking card") {
        let dependencies = AppDependencies.preview
        let goal = Goal(
            ownerID: dependencies.currentUserID,
            title: "10,000 steps",
            category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 10_000, cadence: .daily)
        )
        ScrollView {
            GoalTrackingCard(goal: goal, dependencies: dependencies) {}.padding(Spacing.md)
        }
        .theme(.matcha)
    }
#endif
