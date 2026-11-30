import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
@Observable
public final class GoalDetailViewModel {
    public private(set) var goal: Goal
    public private(set) var entries: [ProgressEntry] = []
    public private(set) var snapshot: ProgressSnapshot?
    public private(set) var isLoading = false
    public private(set) var healthAccess: TrackingAccess = .unavailable
    private let dependencies: AppDependencies

    public init(goal: Goal, dependencies: AppDependencies) {
        self.goal = goal
        self.dependencies = dependencies
    }

    public var totalValue: Double {
        entries.reduce(0) { $0 + $1.value }
    }

    public var bestStreakHint: String? {
        ProgressFormatter.streak(snapshot?.currentStreak)
    }

    public func load() async {
        isLoading = entries.isEmpty
        defer { isLoading = false }
        if let fresh = try? await dependencies.goals.goal(id: goal.id) {
            goal = fresh
        }
        entries = await ((try? dependencies.goals.entries(for: goal.id)) ?? []).sorted { $0.recordedAt > $1.recordedAt }
        snapshot = dependencies.engine.snapshot(for: goal, entries: entries, asOf: dependencies.dateProvider.now())
        healthAccess = await dependencies.activity?.access ?? .unavailable
    }

    public var canUseHealth: Bool {
        StepGoal.isTrackable(goal) && dependencies.activity != nil && healthAccess != .unavailable
    }

    public func connectHealth() async {
        guard let activity = dependencies.activity else { return }
        try? await activity.requestAccess()
        await StepSync(tracking: activity, goals: dependencies.goals).sync(
            userID: dependencies.currentUserID,
            now: dependencies.dateProvider.now()
        )
        await load()
    }

    public func update(_ goal: Goal) async {
        self.goal = goal
        await load()
    }

    public func deleteEntry(_ entry: ProgressEntry) async {
        if let local = dependencies.goalMaintenance {
            await local.deleteEntry(id: entry.id)
        }
        await load()
    }

    public func setArchived(_ archived: Bool) async {
        var updated = goal
        updated.isArchived = archived
        try? await dependencies.goals.save(updated)
        goal = updated
    }
}

@MainActor
public struct GoalDetailView: View {
    @State private var viewModel: GoalDetailViewModel
    private let dependencies: AppDependencies
    private let onChanged: () -> Void
    @State private var showCheckIn = false
    @State private var showTimer = false
    @State private var showEditor = false
    @State private var confirmArchive = false
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(goal: Goal, dependencies: AppDependencies, onChanged: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: GoalDetailViewModel(goal: goal, dependencies: dependencies))
        self.dependencies = dependencies
        self.onChanged = onChanged
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                hero
                stats
                actions
                GoalTrackingCard(goal: viewModel.goal, dependencies: dependencies) {
                    Task { await viewModel.load()
                        onChanged()
                    }
                }
                if viewModel.canUseHealth {
                    healthCard
                }
                history
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle(viewModel.goal.title)
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showEditor = true } label: { Label("Edit goal", systemImage: "pencil") }
                    Button(role: viewModel.goal.isArchived ? nil : .destructive) { confirmArchive = true } label: {
                        Label(
                            viewModel.goal.isArchived ? "Restore goal" : "Archive goal",
                            systemImage: viewModel.goal.isArchived ? "arrow.uturn.backward" : "archivebox"
                        )
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityIdentifier("goal.menu")
            }
        }
        .sheet(isPresented: $showCheckIn) {
            CheckInSheet(viewModel: CheckInViewModel(goal: viewModel.goal, dependencies: dependencies)) { _ in
                Task { await viewModel.load()
                    onChanged()
                }
            }
        }
        .sheet(isPresented: $showTimer) {
            FocusTimerView(viewModel: FocusTimerViewModel(goal: viewModel.goal, dependencies: dependencies)) {
                Task { await viewModel.load()
                    onChanged()
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            GoalEditorView(viewModel: GoalEditorViewModel(dependencies: dependencies, goal: viewModel.goal)) { updated in
                Task { await viewModel.update(updated)
                    onChanged()
                }
            }
        }
        .confirmationDialog(
            viewModel.goal.isArchived ? "Restore this goal?" : "Archive this goal?",
            isPresented: $confirmArchive,
            titleVisibility: .visible
        ) {
            Button(viewModel.goal.isArchived ? "Restore" : "Archive", role: viewModel.goal.isArchived ? nil : .destructive) {
                Task { await viewModel.setArchived(!viewModel.goal.isArchived)
                    onChanged()
                    dismiss()
                }
            }
        } message: {
            Text(viewModel.goal.isArchived ? "It comes back to Today." : "Your history is kept. You can restore it any time from Profile.")
        }
        .task { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.goalDetail")
    }

    private var hero: some View {
        Card(tinted: true) {
            HStack(spacing: Spacing.lg) {
                ProgressRing(progress: viewModel.snapshot?.completionFraction ?? 0, size: 84, lineWidth: 10)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let s = viewModel.snapshot {
                        Text(ProgressFormatter.summary(s, metric: viewModel.goal.target.metric)).font(Typography.title2)
                            .foregroundStyle(colors.textPrimary)
                        Text(ProgressFormatter.cadence(viewModel.goal.target.cadence)).font(Typography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                        if s.isComplete {
                            Chip("Done for this period", systemImage: "checkmark", tone: .success)
                        }
                    }
                    HStack(spacing: Spacing.xs) {
                        Chip(viewModel.goal.category.displayName, systemImage: viewModel.goal.category.symbolName)
                        VisibilityChip(viewModel.goal.visibility)
                    }
                }
            }
        }
    }

    private var stats: some View {
        HStack(spacing: Spacing.md) {
            statTile(value: "\(viewModel.entries.count)", label: "Check-ins")
            statTile(value: viewModel.bestStreakHint ?? "—", label: "Streak")
            statTile(value: totalText, label: "All time")
        }
    }

    private var totalText: String {
        switch viewModel.goal.target.metric {
        case .duration: "\(Int((viewModel.totalValue / 60).rounded())) min"
        case .completion: "\(Int(viewModel.totalValue))×"
        case let .count(unit), let .quantity(unit): "\(viewModel.totalValue.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit)"
        }
    }

    private func statTile(value: String, label: String) -> some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(value).font(Typography.numeral).foregroundStyle(colors.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
                Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: Spacing.sm) {
            Button { showCheckIn = true } label: { Label("Check in", systemImage: "plus.circle.fill") }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("goal.checkIn")
            if case .duration = viewModel.goal.target.metric {
                Button { showTimer = true } label: { Label("Timer", systemImage: "timer") }
                    .buttonStyle(.inItSecondary)
                    .accessibilityIdentifier("goal.timer")
            } else {
                Button { showEditor = true } label: { Label("Edit", systemImage: "pencil") }
                    .buttonStyle(.inItSecondary)
            }
        }
    }

    private var healthCard: some View {
        Card(padding: Spacing.md, tinted: true) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "heart.text.square.fill").font(.title2).foregroundStyle(colors.danger)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(viewModel.healthAccess == .requested ? "Apple Health connected" : "Count steps automatically")
                        .font(Typography.bodyEmphasis)
                    Text(viewModel
                        .healthAccess == .requested ? "Today's steps update when you open InIt. Manual check-ins still work." :
                        "InIt reads only your step count, only for this goal. Never used for ads or shared with sponsors.")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                Spacer(minLength: 0)
                if viewModel.healthAccess != .requested {
                    Button("Connect") { Task { await viewModel.connectHealth()
                        onChanged()
                    } }
                    .buttonStyle(.inItTertiary)
                    .accessibilityIdentifier("goal.connectHealth")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goal.healthCard")
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("History")
            if viewModel.entries.isEmpty {
                EmptyState(systemImage: "sparkles", title: "No check-ins yet", message: "Your first one starts the story.")
            } else {
                ForEach(viewModel.entries) { entry in
                    Card(padding: Spacing.md) {
                        HStack(spacing: Spacing.md) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(entryValue(entry)).font(Typography.bodyEmphasis)
                                Text(entry.recordedAt.formatted(date: .abbreviated, time: .shortened)).font(Typography.caption)
                                    .foregroundStyle(colors.textSecondary)
                                if let note = entry.note {
                                    Text(note).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                                }
                            }
                            Spacer()
                            EvidenceBadge(entry.evidence)
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) { Task { await viewModel.deleteEntry(entry)
                            onChanged()
                        } } label: { Label("Delete check-in", systemImage: "trash") }
                    }
                }
            }
        }
    }

    private func entryValue(_ entry: ProgressEntry) -> String {
        switch viewModel.goal.target.metric {
        case .duration: "\(Int((entry.value / 60).rounded())) min"
        case .completion: "Done"
        case let .count(unit), let .quantity(unit): "\(entry.value.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit)"
        }
    }
}
