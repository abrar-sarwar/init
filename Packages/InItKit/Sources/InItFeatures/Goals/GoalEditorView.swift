import InItCore
import InItDesignSystem
import SwiftUI

/// Create/edit sheet for a goal. Works embedded (onboarding) or presented (Today).
@MainActor
public struct GoalEditorView: View {
    @State private var viewModel: GoalEditorViewModel
    private let embedded: Bool
    private let onSaved: (Goal) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: GoalEditorViewModel, embedded: Bool = false, onSaved: @escaping (Goal) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.embedded = embedded
        self.onSaved = onSaved
    }

    public var body: some View {
        if embedded {
            form
        } else {
            NavigationStack {
                form
                    .navigationTitle(viewModel.isEditing ? "Edit goal" : "New goal")
                    .inlineTitle()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    }
            }
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                section("What's the goal?") {
                    InItTextField("Goal name", text: $viewModel.title, systemImage: "target", identifier: "goal.title")
                    InItTextField("Why it matters (optional)", text: $viewModel.detail, systemImage: "text.alignleft")
                }
                section("Category") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.sm) {
                            ForEach(GoalCategory.allCases) { category in
                                SelectableChip(
                                    category.displayName,
                                    systemImage: category.symbolName,
                                    isSelected: viewModel.category == category
                                ) {
                                    viewModel.category = category
                                }
                                .accessibilityIdentifier("goal.category.\(category.rawValue)")
                            }
                        }
                        .padding(.horizontal, 1)
                    }
                    if viewModel.isSensitive {
                        NoticeBanner(
                            "Goals like this stay private by default. You can share them with a circle later if you want to.",
                            kind: .info
                        )
                    }
                }
                section("How will you measure it?") {
                    picker(GoalEditorViewModel.MetricKind.allCases, selection: $viewModel.metricKind, title: \.title)
                    if viewModel.metricKind != .completion {
                        HStack(spacing: Spacing.sm) {
                            InItTextField(
                                viewModel.metricKind == .duration ? "Minutes" : "Target",
                                text: $viewModel.targetText,
                                systemImage: "number",
                                identifier: "goal.target"
                            )
                            .numberPad()
                            if viewModel.needsUnit {
                                InItTextField("Unit (runs, pages…)", text: $viewModel.unitLabel, identifier: "goal.unit").plainTextField()
                            }
                        }
                        Text(viewModel.metricKind.hint).font(Typography.caption).foregroundStyle(colors.textTertiary)
                    }
                }
                section("How often?") {
                    picker(GoalEditorViewModel.CadenceKind.allCases, selection: $viewModel.cadence, title: \.title)
                    if viewModel.cadence == .total {
                        DatePicker(
                            "Deadline (optional)",
                            selection: Binding(
                                get: { viewModel.deadline ?? Date().addingTimeInterval(30 * 86_400) },
                                set: { viewModel.deadline = $0 }
                            ),
                            displayedComponents: .date
                        )
                        .font(Typography.body)
                    }
                }
                section("Who can see it?") {
                    picker(GoalVisibility.allCases, selection: $viewModel.visibility, title: \.displayName)
                    Text(viewModel.visibility == .private ? "Only you. Milo still helps." : viewModel
                        .visibility == .circles ? "Members of circles you share it with." : "Anyone on InIt.")
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
                section("Tracking") {
                    Toggle(isOn: Binding(
                        get: { viewModel.tracking == .automaticWhenAuthorized },
                        set: { viewModel.tracking = $0 ? .automaticWhenAuthorized : .manual }
                    )) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Track automatically when possible").font(Typography.bodyEmphasis)
                            Text("Uses Health, timers or gym check-ins you authorize later. Manual check-ins always work.")
                                .font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                    }
                    .tint(colors.accentStrong)
                }
                if let message = viewModel.validationMessage {
                    NoticeBanner(message, kind: .error)
                }
                Button {
                    Task {
                        if let goal = await viewModel.save() {
                            onSaved(goal)
                            if !embedded {
                                dismiss()
                            }
                        }
                    }
                } label: {
                    HStack {
                        if viewModel.isSaving {
                            ProgressView().tint(colors.textOnAccent)
                        }
                        Text(viewModel.isEditing ? "Save changes" : "Create goal")
                    }
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(viewModel.isSaving)
                .accessibilityIdentifier("goal.save")
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(colors.background)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            content()
        }
    }

    private func picker<T: Hashable>(_ options: [T], selection: Binding<T>, title: KeyPath<T, String>) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(options, id: \.self) { option in
                SelectableChip(option[keyPath: title], isSelected: selection.wrappedValue == option) { selection.wrappedValue = option }
            }
        }
    }
}

#if os(iOS)
    #Preview("Goal editor") {
        GoalEditorView(viewModel: GoalEditorViewModel(dependencies: .preview)) { _ in }.theme(.matcha)
    }
#endif
