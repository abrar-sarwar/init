import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// Edit Today: the order of its sections and which are shown, the dashboard tiles, and the goals
/// put first. Nothing is saved until Done; Cancel leaves Today as it was. Saved for the signed-in account.
@MainActor
@Observable
public final class DashboardEditorViewModel {
    /// The tiles on the dashboard, in order.
    public private(set) var chosen: [DashboardModule] = []
    /// Today's sections, top to bottom.
    public private(set) var sections: [TodaySection] = TodaySection.defaultOrder
    public private(set) var hiddenSections: Set<TodaySection> = []
    /// Goals the person wants first on Today.
    public private(set) var priorityGoals: [GoalID] = []
    public private(set) var isLoaded = false
    private var available: [DashboardModule] = []
    public private(set) var goals: [Goal] = []
    /// While true the tiles follow the person's goals: they haven't arranged them, or just restored the default.
    private var tilesFollowGoals = true
    /// The tiles as they were when they last followed the goals, to tell whether they were touched since.
    private var suggestedTiles: [DashboardModule] = []
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var service: DashboardService {
        DashboardService(dependencies: dependencies)
    }

    /// Everything that can still be added, most relevant to this person first.
    public var addable: [DashboardModule] {
        available.filter { !chosen.contains($0) }
    }

    public func load() async {
        goals = await ((try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []).filter { !$0.isArchived }
        let configuration = await service.configuration()
        chosen = await service.modules(goals: goals)
        available = await service.available(goals: goals)
        sections = configuration.sections
        hiddenSections = configuration.hiddenSections
        let live = Set(goals.map(\.id))
        priorityGoals = configuration.priorityGoals.filter(live.contains)
        tilesFollowGoals = !configuration.isCustomized
        suggestedTiles = chosen
        isLoaded = true
    }

    public func title(for module: DashboardModule) -> String {
        if module.kind == .customMeasurement, let goal = goals.first(where: { $0.id == module.goalID }) {
            return goal.title
        }
        return module.kind.title
    }

    /// Where the module's numbers come from, so nothing is added expecting data it can't have.
    public func detail(for module: DashboardModule) -> String {
        module.kind.sourceDescription
    }

    // MARK: Tiles

    public func add(_ module: DashboardModule) {
        guard !chosen.contains(module) else { return }
        chosen.append(module)
    }

    public func remove(_ module: DashboardModule) {
        chosen.removeAll { $0 == module }
    }

    public func remove(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where chosen.indices.contains(index) {
            chosen.remove(at: index)
        }
    }

    public func move(from source: IndexSet, to destination: Int) {
        chosen = DashboardPlanner.moving(chosen, from: source, to: destination)
    }

    // MARK: Sections

    public func moveSections(from source: IndexSet, to destination: Int) {
        sections = DashboardPlanner.moving(sections, from: source, to: destination)
    }

    public func isShown(_ section: TodaySection) -> Bool {
        !section.isHideable || !hiddenSections.contains(section)
    }

    public func setShown(_ section: TodaySection, _ shown: Bool) {
        guard section.isHideable else { return }
        if shown {
            hiddenSections.remove(section)
        } else {
            hiddenSections.insert(section)
        }
    }

    // MARK: Goals first

    public func isPrioritized(_ goal: GoalID) -> Bool {
        priorityGoals.contains(goal)
    }

    public func setPrioritized(_ goal: GoalID, _ first: Bool) {
        priorityGoals.removeAll { $0 == goal }
        if first {
            priorityGoals.append(goal)
        }
    }

    // MARK: Saving

    /// The layout as it stands in the editor.
    public var configuration: DashboardConfiguration {
        let followsGoals = tilesFollowGoals && chosen == suggestedTiles
        return DashboardConfiguration(
            modules: followsGoals ? [] : chosen,
            isCustomized: !followsGoals,
            sectionOrder: sections,
            hiddenSections: hiddenSections,
            priorityGoals: priorityGoals
        )
    }

    /// Whether anything differs from the layout everyone starts with.
    public var isDefault: Bool {
        let configuration = configuration
        return !configuration.isCustomized && configuration.hasDefaultLayout
    }

    /// Keeps this arrangement. Untouched tiles keep following the person's goals. Does nothing until loaded.
    public func save() async {
        // Before the saved layout is read the editor holds only defaults: saving them would wipe it.
        guard isLoaded else { return }
        await service.save(configuration)
    }

    /// Puts everything back as a new person would find it: tiles from their goals, sections in the
    /// usual order, nothing hidden or put first. Saved with Done, like any other change.
    public func restoreDefault() async {
        guard isLoaded else { return }
        chosen = await service.suggested(goals: goals)
        suggestedTiles = chosen
        tilesFollowGoals = true
        sections = TodaySection.defaultOrder
        hiddenSections = TodaySection.defaultHidden
        priorityGoals = []
    }
}

@MainActor
public struct EditDashboardView: View {
    @State private var viewModel: DashboardEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: DashboardEditorViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(viewModel.sections) { section in
                        // A container, so the switch inside keeps its own identifier (an outer one would replace it).
                        sectionRow(section)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("dashboard.section.\(section.rawValue)")
                    }
                    .onMove { viewModel.moveSections(from: $0, to: $1) }
                } header: {
                    Text("Today, top to bottom")
                } footer: {
                    Text(
                        "Milo, the week and the quick actions always stay at the top. Circle commitments and challenge invitations waiting on you are shown either way."
                    )
                }
                Section {
                    if viewModel.chosen.isEmpty {
                        Text("Nothing here yet. Add what you want to keep an eye on.")
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    ForEach(viewModel.chosen) { module in
                        row(module)
                            .accessibilityIdentifier("dashboard.row.\(module.id)")
                    }
                    .onMove { viewModel.move(from: $0, to: $1) }
                    .onDelete { viewModel.remove(at: $0) }
                } header: {
                    Text("Dashboard tiles")
                } footer: {
                    Text("Drag to reorder. Only what you add is shown: nobody sees health, nutrition or weight tiles they didn't choose.")
                }
                Section("Add a tile") {
                    ForEach(viewModel.addable) { module in
                        Button { viewModel.add(module) } label: {
                            HStack(spacing: Spacing.md) {
                                row(module)
                                Image(systemName: "plus.circle.fill").font(Typography.title3).foregroundStyle(colors.accentStrong)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(viewModel.title(for: module))")
                        .accessibilityIdentifier("dashboard.add.\(module.id)")
                    }
                }
                if !viewModel.goals.isEmpty {
                    Section {
                        ForEach(viewModel.goals) { goal in
                            Toggle(isOn: Binding(
                                get: { viewModel.isPrioritized(goal.id) },
                                set: { viewModel.setPrioritized(goal.id, $0) }
                            )) {
                                Label(goal.title, systemImage: goal.category.symbolName)
                                    .font(Typography.body).foregroundStyle(colors.textPrimary)
                            }
                            .tint(colors.accentStrong)
                            .accessibilityIdentifier("dashboard.first.\(goal.id.rawValue.uuidString)")
                        }
                    } header: {
                        Text("Show these goals first")
                    } footer: {
                        Text("Chosen goals lead Today's list. The rest follow in their usual order.")
                    }
                }
                Section {
                    Button("Restore the default layout") { Task { await viewModel.restoreDefault() } }
                        .foregroundStyle(viewModel.isDefault ? colors.textTertiary : colors.accentStrong)
                        .disabled(!viewModel.isLoaded || viewModel.isDefault)
                        .accessibilityIdentifier("dashboard.reset")
                } footer: {
                    Text("Tiles that follow your goals and every section in its usual place. Saved when you tap Done.")
                }
            }
            .listRowBackground(colors.surface)
            .scrollContentBackground(.hidden)
            .background(colors.background)
            .activeEditMode()
            .navigationTitle("Edit dashboard")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            await viewModel.save()
                            dismiss()
                        }
                    }
                    .disabled(!viewModel.isLoaded)
                    .accessibilityIdentifier("dashboard.done")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await viewModel.load() }
        .accessibilityIdentifier("dashboard.editor")
    }

    private func sectionRow(_ section: TodaySection) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: section.symbolName).foregroundStyle(colors.accentStrong).frame(width: Size.iconBadge - Spacing.lg)
            if section.isHideable {
                Toggle(isOn: Binding(get: { viewModel.isShown(section) }, set: { viewModel.setShown(section, $0) })) {
                    Text(section.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                }
                .tint(colors.accentStrong)
                .accessibilityIdentifier("dashboard.show.\(section.rawValue)")
            } else {
                Text(section.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                Spacer(minLength: 0)
                Text("Always shown").font(Typography.caption).foregroundStyle(colors.textTertiary)
            }
        }
    }

    private func row(_ module: DashboardModule) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: module.kind.symbolName).foregroundStyle(colors.accentStrong).frame(width: Size.iconBadge - Spacing.lg)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(viewModel.title(for: module)).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                Text(viewModel.detail(for: module)).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

#if os(iOS)
    #Preview("Edit dashboard") {
        EditDashboardView(viewModel: DashboardEditorViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
