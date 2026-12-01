import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// Add, remove and reorder the Today dashboard's modules. Saved for the signed-in account.
@MainActor
@Observable
public final class DashboardEditorViewModel {
    /// The modules on the dashboard, in order.
    public private(set) var chosen: [DashboardModule] = []
    public private(set) var isLoaded = false
    private var available: [DashboardModule] = []
    private var goals: [Goal] = []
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
        chosen = await service.modules(goals: goals)
        available = await service.available(goals: goals)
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
        let moving = source.sorted().compactMap { chosen.indices.contains($0) ? chosen[$0] : nil }
        guard !moving.isEmpty else { return }
        let before = chosen[..<min(destination, chosen.count)].filter { !moving.contains($0) }.count
        chosen.removeAll { moving.contains($0) }
        chosen.insert(contentsOf: moving, at: min(before, chosen.count))
    }

    /// Keeps this arrangement. From now on the dashboard is the person's own.
    public func save() async {
        await service.save(chosen)
    }

    /// Goes back to the modules the person's goals call for.
    public func reset() async {
        await service.resetToSuggested()
        await load()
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
                    Text("On your dashboard")
                } footer: {
                    Text("Drag to reorder. Only what you add is shown: nobody sees health or nutrition tiles they didn't choose.")
                }
                Section("Add") {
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
                Section {
                    Button("Use the modules my goals suggest") { Task { await viewModel.reset() } }
                        .foregroundStyle(colors.accentStrong)
                        .accessibilityIdentifier("dashboard.reset")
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
