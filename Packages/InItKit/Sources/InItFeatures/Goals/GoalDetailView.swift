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
    /// Where the current commitment stands on the goal's own calendar.
    public private(set) var commitment: CommitmentStatus?
    /// The broader goal this one works toward, when it was added as part of one (ADR 0035).
    public private(set) var objective: Goal?
    /// Commitments added to work toward this goal.
    public private(set) var supporting: [Goal] = []
    /// How many of those commitments are done for their current period.
    public private(set) var supportingDone = 0

    /// An outcome measured by its commitments: it has no check-in, calendar or streak of its own (ADR 0035).
    public var isObjective: Bool {
        !supporting.isEmpty
    }

    private let dependencies: AppDependencies

    /// The moment the screen was last read at.
    public var now: Date {
        dependencies.dateProvider.now()
    }

    public var commitments: CommitmentCalendar {
        dependencies.engine.commitments
    }

    /// A yes/no commitment that can't be answered right now, and why: already done for the
    /// period, a rest day, or outside the goal's dates. `nil` when checking in is possible.
    public var lockedLine: String? {
        let policy = TrackingPolicy(for: goal)
        // A measured reading (steps, distance, sleep) is never typed in: say who fills it in (ADR 0031).
        if !policy.allowsManualCheckIn {
            let source = policy.source.flatMap(TrackingSource.source)
            return "Tracked by \(source?.permission == .health ? "Apple Health" : source?.title ?? "your device")"
        }
        guard let commitment, commitment.isBinary, !commitment.acceptsCompletion else { return nil }
        return CommitmentFormatter.headline(commitment)
    }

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
        commitment = commitments.status(for: goal, entries: entries, asOf: dependencies.dateProvider.now())
        // Whatever brought the entries here, a period that reached its target is recorded once.
        await CommitmentService(dependencies: dependencies).settle(goal, entries: entries)
        healthAccess = await dependencies.activity?.access ?? .unavailable
        let active = await ((try? dependencies.goals.goals(ownedBy: goal.ownerID)) ?? []).filter { !$0.isArchived }
        objective = goal.objectiveID.flatMap { id in active.first { $0.id == id } }
        supporting = active.filter { $0.objectiveID == goal.id }
        var done = 0
        for commitment in supporting {
            let entries = await (try? dependencies.goals.entries(for: commitment.id)) ?? []
            if dependencies.engine.snapshot(for: commitment, entries: entries, asOf: dependencies.dateProvider.now()).isComplete {
                done += 1
            }
        }
        supportingDone = done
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
        // An archived goal stops reminding; a restored one picks its reminders up again.
        await GoalReminderService(dependencies: dependencies).refresh(updated)
    }
}

@MainActor
public struct GoalDetailView: View {
    @State private var viewModel: GoalDetailViewModel
    private let dependencies: AppDependencies
    private let onChanged: () -> Void
    @State private var showCheckIn = false
    /// The day a check-in is for, when it isn't today (picked on the calendar).
    @State private var checkInDate: Date?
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
                if viewModel.isObjective {
                    // An outcome is measured by its commitments: no check-in, calendar or streak of its own.
                    objectiveHero
                    relatedGoals
                } else {
                    hero
                    actions
                    miloLine
                    relatedGoals
                    GoalCalendarCard(
                        goal: viewModel.goal, entries: viewModel.entries, now: viewModel.now, commitments: viewModel.commitments
                    ) { day in
                        // Past days of a measured goal come from the source, not from a sheet.
                        guard TrackingPolicy(for: viewModel.goal).allowsManualCheckIn else { return }
                        checkInDate = day
                        showCheckIn = true
                    }
                    stats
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
        .sheet(isPresented: $showCheckIn, onDismiss: { checkInDate = nil }, content: {
            CheckInSheet(viewModel: CheckInViewModel(goal: viewModel.goal, dependencies: dependencies, date: checkInDate)) { _ in
                Task { await viewModel.load()
                    onChanged()
                }
            }
        })
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { @MainActor in await viewModel.load() }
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

    /// An outcome's hero: how many of its commitments are done, never a check-in of its own.
    private var objectiveHero: some View {
        let total = viewModel.supporting.count, done = viewModel.supportingDone
        return Card(tinted: true) {
            HStack(spacing: Spacing.lg) {
                ProgressRing(progress: total == 0 ? 0 : Double(done) / Double(total), size: 84, lineWidth: 10)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("\(done) of \(total) done").font(Typography.title2).foregroundStyle(colors.textPrimary)
                    Text("Your commitments for this goal, each in its own period.").font(Typography.subheadline)
                        .foregroundStyle(colors.textSecondary)
                    FlowLayout(spacing: Spacing.xs) {
                        Chip(viewModel.goal.category.displayName, systemImage: viewModel.goal.category.symbolName)
                        VisibilityChip(viewModel.goal.visibility)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("goal.objectiveProgress")
    }

    private var hero: some View {
        Card(tinted: true) {
            HStack(spacing: Spacing.lg) {
                // A yes/no goal has nothing to chart: it is done or it isn't.
                if viewModel.goal.target.metric == .completion {
                    IconBadge(
                        systemImage: (viewModel.snapshot?.isComplete ?? false) ? "checkmark" : viewModel.goal.category.symbolName,
                        tint: viewModel.goal.category.badgeTint,
                        size: 76,
                        isSelected: viewModel.snapshot?.isComplete ?? false
                    )
                } else {
                    ProgressRing(progress: viewModel.snapshot?.completionFraction ?? 0, size: 84, lineWidth: 10)
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let s = viewModel.snapshot {
                        Text(ProgressFormatter.summary(s, metric: viewModel.goal.target.metric)).font(Typography.title2)
                            .foregroundStyle(colors.textPrimary)
                        Text(ProgressFormatter.cadence(viewModel.goal.target.cadence)).font(Typography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                    }
                    // Beside the ring there is little room: the chips wrap onto further lines instead of
                    // running past the card.
                    FlowLayout(spacing: Spacing.xs) {
                        if viewModel.snapshot?.isComplete == true {
                            Chip("Done for this period", systemImage: "checkmark", tone: .success)
                        }
                        Chip(viewModel.goal.category.displayName, systemImage: viewModel.goal.category.symbolName)
                        VisibilityChip(viewModel.goal.visibility)
                    }
                }
            }
        }
    }

    /// The objective this goal works toward, or the commitments that work toward it, one tap from either side.
    @ViewBuilder private var relatedGoals: some View {
        if viewModel.objective != nil || !viewModel.supporting.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader(viewModel.objective == nil ? "Working toward this" : "Part of")
                VStack(spacing: 0) {
                    ForEach(viewModel.objective.map { [$0] } ?? viewModel.supporting) { related in
                        NavigationLink(value: related) {
                            HStack(spacing: Spacing.md) {
                                Image(systemName: related.category.symbolName).foregroundStyle(colors.accentStrong).frame(width: 22)
                                Text(related.title).font(Typography.body).foregroundStyle(colors.textPrimary)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: Spacing.sm)
                                Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold))
                                    .foregroundStyle(colors.textTertiary)
                            }
                            .padding(.horizontal, Spacing.md)
                            .frame(minHeight: Size.minimumTouchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("goal.related.\(related.title)")
                    }
                }
                .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .accessibilityIdentifier("goal.related")
        }
    }

    private var stats: some View {
        HStack(alignment: .top, spacing: 0) {
            statTile(value: "\(viewModel.entries.count)", label: "Check-ins")
            statTile(value: viewModel.bestStreakHint ?? "—", label: "Streak")
            statTile(value: totalText, label: "All time")
        }
        .padding(.vertical, Spacing.md)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    /// Milo has something to say once the period is finished; before that the page is the progress and the button.
    @ViewBuilder private var miloLine: some View {
        if let snapshot = viewModel.snapshot, snapshot.isComplete {
            let reaction = MiloMoments.goal(snapshot)
            MiloSays(reaction.line ?? "", state: MiloAnimationState(cue: reaction.cue.rawValue), size: Size.miloRow + Spacing.xl)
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
        VStack(spacing: Spacing.xxs) {
            Text(value).font(Typography.title3).foregroundStyle(colors.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        HStack(spacing: Spacing.sm) {
            // A yes/no commitment already answered for the period says so here instead of offering
            // a button that would do nothing.
            Button { showCheckIn = true } label: {
                Label(
                    viewModel.lockedLine ?? "Check in",
                    systemImage: viewModel.lockedLine == nil ? "plus.circle.fill"
                        : TrackingPolicy(for: viewModel.goal).allowsManualCheckIn ? "checkmark.circle.fill" : "heart.text.square"
                )
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(viewModel.lockedLine != nil)
            .accessibilityIdentifier("goal.checkIn")
            // Editing lives in the ••• menu at the top, once; only a timed goal gets a second button here.
            if case .duration = viewModel.goal.target.metric {
                Button { showTimer = true } label: { Label("Timer", systemImage: "timer") }
                    .buttonStyle(.inItSecondary)
                    .accessibilityIdentifier("goal.timer")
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
            SectionHeader("Journey", subtitle: "Every check-in, newest first")
            if viewModel.entries.isEmpty {
                EmptyState(.garden, title: "No check-ins yet", message: "Your first one starts the story.")
            } else {
                // A journey, newest first: one pea per check-in on a single thread. Lazy: a year of check-ins is
                // hundreds of rows, and only the ones scrolled to are built.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(viewModel.entries.enumerated()), id: \.element.id) { index, entry in
                        HStack(alignment: .top, spacing: Spacing.md) {
                            VStack(spacing: 0) {
                                PeaBodyShape().fill(colors.highlight).frame(width: 14, height: 13).padding(.top, Spacing.xs)
                                if index < viewModel.entries.count - 1 {
                                    Rectangle().fill(colors.progressTrack).frame(width: 2).frame(maxHeight: .infinity)
                                }
                            }
                            .frame(width: 14)
                            .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(entryValue(entry)).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                    Spacer()
                                    EvidenceBadge(entry.evidence)
                                }
                                Text(entry.recordedAt.formatted(date: .abbreviated, time: .shortened)).font(Typography.caption)
                                    .foregroundStyle(colors.textSecondary)
                                if let note = entry.note {
                                    Text(note).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                                }
                            }
                            .padding(.bottom, Spacing.lg)
                        }
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button(role: .destructive) { Task { await viewModel.deleteEntry(entry)
                                onChanged()
                            } } label: { Label("Delete check-in", systemImage: "trash") }
                        }
                        .accessibilityElement(children: .combine)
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
