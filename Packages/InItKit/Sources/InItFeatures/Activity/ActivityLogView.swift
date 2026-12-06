import InItCore
import InItDesignSystem
import SwiftUI

/// The personal activity log: every record, newest first, with filters and corrections.
/// Pushed from Today inside its navigation stack.
@MainActor
public struct ActivityLogView: View {
    private let dependencies: AppDependencies
    @State private var viewModel: ActivityLogViewModel
    /// Meals are corrected in the nutrition screen's own form.
    @State private var nutrition: NutritionViewModel
    @State private var entryDraft: LogEntryDraft?
    @State private var mealDraft: MealDraft?
    /// The read-only line whose reason is showing.
    @State private var explainedID: String?
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        _viewModel = State(initialValue: ActivityLogViewModel(dependencies: dependencies))
        _nutrition = State(initialValue: NutritionViewModel(dependencies: dependencies))
    }

    public var body: some View {
        ScrollView {
            LoadStateView(viewModel.state, retry: { await viewModel.load() }) { items in
                if items.isEmpty {
                    EmptyState(
                        .garden,
                        title: "Nothing in your log yet",
                        message: "Check-ins, focus sessions, meals and milestones appear here as you record them."
                    )
                    .accessibilityIdentifier("log.empty")
                } else {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        filters
                        if let message = viewModel.errorMessage {
                            NoticeBanner(message, kind: .error)
                        }
                        log
                    }
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle("Activity log")
        .inlineTitle()
        .sheet(item: $entryDraft) { draft in
            LogEntrySheet(viewModel: viewModel, draft: draft)
        }
        .sheet(item: $mealDraft) { draft in
            MealEntrySheet(viewModel: nutrition, draft: draft, deleteIdentifier: "log.entry.delete") {
                Task { await viewModel.load() }
            }
        }
        .task { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.activityLog")
    }

    // MARK: Filters

    private var filters: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            chipRow("Filter by date") {
                ForEach(ActivityLogViewModel.DateRange.allCases) { range in
                    SelectableChip(range.title, isSelected: viewModel.range == range) { viewModel.range = range }
                        .accessibilityIdentifier("log.filter.range.\(range.rawValue)")
                }
            }
            chipRow("Filter by kind") {
                ForEach(viewModel.availableKinds) { kind in
                    SelectableChip(kind.title, systemImage: kind.symbolName, isSelected: viewModel.selectedKinds.contains(kind)) {
                        viewModel.toggle(kind)
                    }
                    .accessibilityIdentifier("log.filter.kind.\(kind.rawValue)")
                }
            }
            if !viewModel.availableCategories.isEmpty {
                chipRow("Filter by goal area") {
                    ForEach(viewModel.availableCategories) { category in
                        SelectableChip(
                            category.displayName,
                            systemImage: category.symbolName,
                            isSelected: viewModel.selectedCategories.contains(category)
                        ) {
                            viewModel.toggle(category)
                        }
                        .accessibilityIdentifier("log.filter.category.\(category.rawValue)")
                    }
                }
            }
        }
    }

    /// One line of chips that scrolls sideways, edge to edge, so a long set doesn't push the log down.
    private func chipRow(_ label: String, @ViewBuilder chips: () -> some View) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) { chips() }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.xxs)
        }
        .padding(.horizontal, -Spacing.screenMargin)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    // MARK: Log

    @ViewBuilder private var log: some View {
        let sections = viewModel.sections
        if sections.isEmpty {
            EmptyState(
                .search,
                title: "Nothing matches these filters",
                message: "Your log has records, just none for this combination.",
                actionTitle: "Clear filters"
            ) {
                withAnimation(Motion.standard(reduceMotion: reduceMotion)) { viewModel.clearFilters() }
            }
            .accessibilityIdentifier("log.empty.filtered")
        } else {
            LazyVStack(alignment: .leading, spacing: Spacing.lg) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(section.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                            Text(section.items.count == 1 ? "1 record" : "\(section.items.count) records")
                                .font(Typography.caption)
                                .foregroundStyle(colors.textTertiary)
                        }
                        Card(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(section.items) { item in
                                    row(item)
                                    if item.id != section.items.last?.id {
                                        Rectangle().fill(colors.border).frame(height: Size.hairline).padding(.leading, Spacing.md)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func row(_ item: ActivityLogItem) -> some View {
        let reason = ActivityLogViewModel.readOnlyReason(for: item)
        return Button { open(item) } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .center, spacing: Spacing.md) {
                    IconBadge(systemImage: item.kind.symbolName, tint: tint(for: item.kind), size: Size.miloRow)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(item.title)
                            .font(Typography.bodyEmphasis)
                            .foregroundStyle(colors.textPrimary)
                            .multilineTextAlignment(.leading)
                        Text("\(time(item.timestamp)) · \(item.provenance)")
                            .font(Typography.caption)
                            .foregroundStyle(colors.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: Spacing.sm)
                    if let value = LogLine.value(item.measure) {
                        Text(value).font(Typography.numeralSmall).foregroundStyle(colors.textPrimary).lineLimit(1)
                    }
                    Image(systemName: item.canCorrect ? "chevron.right" : "lock")
                        .font(Typography.caption)
                        .foregroundStyle(colors.textTertiary)
                        .accessibilityHidden(true)
                }
                if explainedID == item.id, let reason {
                    Text(reason)
                        .font(Typography.caption)
                        .foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("log.row.reason")
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if item.canCorrect {
                Button { open(item) } label: { Label("Edit", systemImage: "pencil") }
                if viewModel.canDelete(item) {
                    Button(role: .destructive) { Task { await viewModel.delete(item) } } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(reason ?? "Opens this record so you can correct it.")
        .accessibilityIdentifier("log.row.\(item.id)")
    }

    /// A record the person made opens for correction; anything else says why it can't be changed here.
    private func open(_ item: ActivityLogItem) {
        guard item.canCorrect else {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                explainedID = explainedID == item.id ? nil : item.id
            }
            return
        }
        Task {
            switch item.reference {
            case .entry: entryDraft = await viewModel.entryDraft(for: item)
            case .meal: mealDraft = await viewModel.mealDraft(for: item)
            case .achievement, .goal: break
            }
        }
    }

    private func time(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = dependencies.engine.calendar.timeZone
        return date.formatted(style)
    }

    private func tint(for kind: ActivityLogItem.Kind) -> BadgeTint {
        switch kind {
        case .manualCheckIn: .green
        case .customEntry: .sky
        case .healthSync: .coral
        case .workout, .meal: .butter
        case .focusSession: .lavender
        case .goalCompletion, .milestone: .mint
        }
    }
}

/// Corrects one manual check-in: its amount, its time, or removes it.
@MainActor
private struct LogEntrySheet: View {
    private let viewModel: ActivityLogViewModel
    @State private var draft: LogEntryDraft
    /// The keyboard is up: the save bar then carries its own hide-keyboard button (see `HideKeyboardButton`).
    @State private var keyboardShown = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    init(viewModel: ActivityLogViewModel, draft: LogEntryDraft) {
        self.viewModel = viewModel
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(draft.title).font(Typography.title3).foregroundStyle(colors.textPrimary)
                        Text(draft.item.provenance).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    if let unit = draft.unitLabel {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("How much (\(unit))").font(Typography.caption).foregroundStyle(colors.textSecondary)
                            InItTextField(unit.capitalized, text: $draft.valueText, systemImage: "number", identifier: "log.entry.value")
                                .numberPad()
                        }
                    } else {
                        Text("This check-in is done or not done, so there is no amount to change. You can move its time or delete it.")
                            .font(Typography.footnote)
                            .foregroundStyle(colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    DatePicker(
                        selection: $draft.recordedAt,
                        in: ...max(viewModel.latestEntryTime, draft.recordedAt),
                        displayedComponents: [.date, .hourAndMinute]
                    ) {
                        Text("When").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    }
                    .accessibilityIdentifier("log.entry.time")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(colors.background)
            .navigationTitle("Correct a check-in")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { footer }
            .readingKeyboardShown($keyboardShown)
        }
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.formError {
                NoticeBanner(message, kind: .error)
            }
            HStack(spacing: Spacing.sm) {
                if viewModel.canDelete(draft.item) {
                    Button("Delete", role: .destructive) {
                        Task {
                            if await viewModel.delete(draft.item) {
                                dismiss()
                            }
                        }
                    }
                    .buttonStyle(.inIt(.destructive))
                    .accessibilityIdentifier("log.entry.delete")
                }
                Button("Save changes") {
                    Task {
                        if await viewModel.save(draft) {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(viewModel.isSaving)
                .accessibilityIdentifier("log.entry.save")
                if keyboardShown {
                    HideKeyboardButton()
                }
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.md)
        .background(colors.background)
    }
}

#if os(iOS)
    #Preview("Activity log") {
        NavigationStack { ActivityLogView(dependencies: .preview) }.theme(.matcha)
    }
#endif
