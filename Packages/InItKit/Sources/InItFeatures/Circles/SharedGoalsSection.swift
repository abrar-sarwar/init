import InItCore
import InItDesignSystem
import SwiftUI

/// One shared goal at a glance: its name, how far the circle is this week, and how many of those
/// taking part have finished. With nobody taking part it shows no figure, not a zero.
struct SharedGoalProgressRow: View {
    private let shared: CollectiveService.SharedGoal
    @Environment(\.colors) private var colors

    init(_ shared: CollectiveService.SharedGoal) {
        self.shared = shared
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                if let category = shared.goal.category {
                    Image(systemName: category.symbolName).font(Typography.footnote).foregroundStyle(colors.accentStrong)
                        .accessibilityHidden(true)
                }
                Text(shared.goal.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Spacing.sm)
                if let fraction = shared.progress.fraction {
                    Text(CircleOverviewText.percent(fraction)).font(Typography.numeralSmall).foregroundStyle(colors.textPrimary)
                }
            }
            if let fraction = shared.progress.fraction {
                ProgressBar(progress: fraction).accessibilityHidden(true)
            }
            Text(CircleOverviewText.finished(shared.progress)).font(Typography.caption).foregroundStyle(colors.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The third section: what the circle works toward together, how the figure is made, and the
/// viewer's own choice of what counts toward each goal.
struct SharedGoalsSection: View {
    let viewModel: CircleDetailViewModel
    let onLink: (CircleGoal) -> Void
    let onNew: () -> Void
    @State private var archiveTarget: CircleGoal?
    @Environment(\.colors) private var colors

    private var goals: [CollectiveService.SharedGoal] {
        viewModel.collectiveState?.sharedGoals ?? []
    }

    private var canManage: Bool {
        viewModel.collectiveState?.canManage ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if let error = viewModel.sharedGoalError {
                NoticeBanner(error, kind: .error)
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                CircleOverviewTitle("Shared goals")
                explanation
            }
            if goals.isEmpty {
                Text(canManage
                    ? "No shared goals yet. Name something the circle works toward, and each member can bring their own commitment to it."
                    : "No shared goals yet. The circle's owner or an admin can set one.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            ForEach(goals) { goalCard($0) }
            if canManage {
                Button(action: onNew) { Label("New shared goal", systemImage: "plus") }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .accessibilityIdentifier("circle.goals.new")
            }
        }
        .confirmationDialog(
            "Archive \"\(archiveTarget?.title ?? "")\"?",
            isPresented: Binding(get: { archiveTarget != nil }, set: {
                if !$0 {
                    archiveTarget = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Archive", role: .destructive) {
                if let goal = archiveTarget {
                    Task { await viewModel.archive(goal) }
                }
            }
            .accessibilityIdentifier("circle.goal.archive.confirm")
        } message: {
            Text("Commitments linked to it stop counting toward the circle. Everything the garden has already grown stays.")
        }
    }

    /// How the number is made, once, in plain words.
    private var explanation: some View {
        Card(padding: Spacing.md, style: .soft) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                Image(systemName: "info.circle").foregroundStyle(colors.accentStrong).accessibilityHidden(true)
                Text(
                    "Each person's progress is their share of their own target for the week. The circle's figure is the average of everyone taking part, so a small target kept counts as much as a big one. Readings from Apple Health never count."
                )
                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("circle.goals.explanation")
    }

    private func goalCard(_ shared: CollectiveService.SharedGoal) -> some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .top, spacing: Spacing.md) {
                    IconBadge(
                        systemImage: shared.goal.category?.symbolName ?? "leaf",
                        tint: shared.goal.category?.badgeTint ?? .green,
                        size: Size.miloRow,
                        isSelected: shared.progress.everyoneFinished
                    )
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(shared.goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = shared.goal.detail {
                            Text(detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if canManage {
                        manageMenu(shared.goal)
                    }
                }
                if let fraction = shared.progress.fraction {
                    HStack(alignment: .center, spacing: Spacing.sm) {
                        ProgressBar(progress: fraction)
                        Text(CircleOverviewText.percent(fraction)).font(Typography.numeralSmall).foregroundStyle(colors.textPrimary)
                    }
                }
                Text(shared.progress.participantCount == 0
                    ? "Nobody has linked a commitment yet."
                    : "\(CircleOverviewText.finished(shared.progress)) this week")
                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
                if !shared.mine.isEmpty {
                    FlowLayout(spacing: Spacing.xs) {
                        ForEach(shared.mine) { goal in
                            Chip("You: \(goal.title)", systemImage: "link", tone: .selected)
                        }
                    }
                }
                Button { onLink(shared.goal) } label: {
                    Label(shared.mine.isEmpty ? "Link a commitment" : "Change what you link", systemImage: "link")
                }
                .buttonStyle(.inIt(.tertiary, fullWidth: true))
                .accessibilityIdentifier("circle.goal.\(shared.goal.id).link")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("circle.goal.\(shared.goal.id)")
    }

    private func manageMenu(_ goal: CircleGoal) -> some View {
        Menu {
            Button(role: .destructive) { archiveTarget = goal } label: { Label("Archive shared goal", systemImage: "archivebox") }
                .accessibilityIdentifier("circle.goal.\(goal.id).archive")
        } label: {
            Image(systemName: "ellipsis")
                .font(Typography.headline)
                .foregroundStyle(colors.textSecondary)
                .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Manage \(goal.title)")
        .accessibilityIdentifier("circle.goal.\(goal.id).manage")
    }
}

/// Where a member chooses which of their own commitments count toward one shared goal. Each
/// switch links or unlinks straight away; nothing is ever linked on someone's behalf.
struct SharedGoalLinkSheet: View {
    let sharedGoal: CircleGoal
    let viewModel: CircleDetailViewModel
    @State private var candidates: [CollectiveService.Candidate]?
    /// What the switches show: set the moment one is flipped, then confirmed from the store.
    @State private var linked: Set<GoalID> = []
    @State private var isWorking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    private var eligible: [CollectiveService.Candidate] {
        (candidates ?? []).filter { $0.ineligibility == nil }
    }

    private var ineligible: [CollectiveService.Candidate] {
        (candidates ?? []).filter { $0.ineligibility != nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(sharedGoal.title).font(Typography.title2).foregroundStyle(colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(
                            "Choose which of your commitments count toward this. The circle sees how far you are through your own target, never the amount, and a commitment's name only if you already show it here."
                        )
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = viewModel.sharedGoalError {
                        NoticeBanner(error, kind: .error)
                    }
                    if let candidates {
                        if candidates.isEmpty {
                            Text("You have no commitments yet. Create a goal first, then come back to link it.")
                                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                        if !eligible.isEmpty {
                            rows(eligible) { toggleRow($0) }
                        }
                        if !ineligible.isEmpty {
                            VStack(alignment: .leading, spacing: Spacing.sm) {
                                Text("Can't be linked").eyebrowStyle().foregroundStyle(colors.textTertiary)
                                rows(ineligible) { unavailableRow($0) }
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Link a commitment")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("circle.link.done")
                }
            }
        }
        .task {
            viewModel.clearSharedGoalError()
            await reload()
        }
        .accessibilityIdentifier("screen.circleLink")
    }

    private func rows(
        _ items: [CollectiveService.Candidate],
        @ViewBuilder row: @escaping (CollectiveService.Candidate) -> some View
    ) -> some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                ForEach(items) { candidate in
                    if candidate.id != items.first?.id {
                        Rectangle().fill(colors.border).frame(height: Size.hairline)
                    }
                    row(candidate)
                }
            }
        }
    }

    private func toggleRow(_ candidate: CollectiveService.Candidate) -> some View {
        Toggle(isOn: Binding(
            get: { linked.contains(candidate.id) },
            set: { isOn in Task { await set(candidate, linked: isOn) } }
        )) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(candidate.goal.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                Text(ProgressFormatter.target(candidate.goal)).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
        }
        .tint(colors.accent)
        .disabled(isWorking)
        .frame(minHeight: Size.minimumTouchTarget)
        .accessibilityIdentifier("circle.link.\(candidate.goal.id)")
    }

    /// A commitment that can't count here, with the reason. Shown, not hidden, so it is clear why.
    private func unavailableRow(_ candidate: CollectiveService.Candidate) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(candidate.goal.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textSecondary)
                Text(candidate.ineligibility?.explanation ?? "").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: .constant(false)).labelsHidden().disabled(true).accessibilityHidden(true)
        }
        .frame(minHeight: Size.minimumTouchTarget)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("circle.link.\(candidate.goal.id).unavailable")
    }

    private func reload() async {
        let fresh = await viewModel.candidates(for: sharedGoal)
        candidates = fresh
        linked = Set(fresh.filter(\.isLinked).map(\.id))
    }

    private func set(_ candidate: CollectiveService.Candidate, linked isOn: Bool) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        if isOn {
            linked.insert(candidate.id)
            await viewModel.link(candidate.goal, to: sharedGoal)
        } else {
            linked.remove(candidate.id)
            await viewModel.unlink(candidate.goal, from: sharedGoal)
        }
        // The store has the last word, so a link that was refused shows as off again.
        await reload()
    }
}

/// Where an owner or admin names a new shared goal. It holds no numbers: each member brings a
/// commitment with a target of their own.
struct SharedGoalEditorSheet: View {
    let viewModel: CircleDetailViewModel
    @State private var title = ""
    @State private var detail = ""
    @State private var category: GoalCategory?
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    /// The circle's own areas first, then the rest.
    private var categories: [GoalCategory] {
        let focus = viewModel.circle.focusCategories
        return focus + GoalCategory.interestOptions.filter { !focus.contains($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text(
                        "Something the circle works toward together, like \"Read more\" or \"Move every day\". It has no target of its own: each member links a commitment with whatever target suits them."
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    if let error = viewModel.sharedGoalError {
                        NoticeBanner(error, kind: .error)
                    }
                    field("Name") {
                        InItTextField("Read more", text: $title, systemImage: "leaf", identifier: "circle.goal.title")
                    }
                    field("Details (optional)") {
                        InItTextField("What counts, in a line", text: $detail, identifier: "circle.goal.detail")
                    }
                    field("Area (optional)") {
                        FlowLayout(spacing: Spacing.sm) {
                            ForEach(categories) { option in
                                SelectableChip(option.displayName, systemImage: option.symbolName, isSelected: category == option) {
                                    category = category == option ? nil : option
                                }
                                .accessibilityIdentifier("circle.goal.category.\(option.rawValue)")
                            }
                        }
                    }
                    Button { save() } label: { Label("Save shared goal", systemImage: "checkmark") }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(isSaving)
                        .accessibilityIdentifier("circle.goal.save")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("New shared goal")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("circle.goal.cancel")
                }
            }
        }
        .onAppear { viewModel.clearSharedGoalError() }
        .accessibilityIdentifier("screen.circleSharedGoal")
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(label).eyebrowStyle().foregroundStyle(colors.textTertiary)
            content()
        }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            let saved = await viewModel.createSharedGoal(title: title, detail: detail, category: category)
            isSaving = false
            if saved {
                dismiss()
            }
        }
    }
}
