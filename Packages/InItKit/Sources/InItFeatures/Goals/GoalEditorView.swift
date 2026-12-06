import InItCore
import InItDesignSystem
import SwiftUI

/// Create or edit a goal in one short screen: a name, a rhythm and how it is counted.
///
/// Everything else (who can see it, automatic tracking, a note, a deadline) sits one tap away under
/// "More options", so the first screen fits without scrolling. Rows of choices wrap instead of
/// running off the side, and the save button rides above the keyboard.
@MainActor
public struct GoalEditorView: View {
    @State private var viewModel: GoalEditorViewModel
    @State private var showOptions = false
    @State private var showTracking = false
    /// The keyboard is up. The save bar then carries the "hide keyboard" button itself: the system's floating
    /// keyboard toolbar drew its Done over the right end of "Create goal", so a tap meant to put the keyboard
    /// away could create the goal before Milo's suggestions were picked (Phase 5, early save).
    @State private var keyboardShown = false
    /// The form now edits the similar goal the person chose to change: saving it is an edit, not a new goal, so the
    /// caller's "created" callback isn't called.
    @State private var editsSimilarGoal = false
    private let onSaved: (Goal) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    /// A bottom safe area taller than this is a keyboard, not a home indicator or a toolbar.
    private static let keyboardInsetThreshold: CGFloat = 120

    /// "Check off" first: a name alone is then enough to make a goal.
    private static let measures: [GoalEditorViewModel.MetricKind] = [.completion, .count, .duration, .quantity]

    public init(viewModel: GoalEditorViewModel, onSaved: @escaping (Goal) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onSaved = onSaved
    }

    public var body: some View {
        NavigationStack {
            essentials
                .navigationTitle(viewModel.isEditing ? "Edit goal" : "New goal")
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }.accessibilityIdentifier("goal.cancel")
                    }
                }
                .navigationDestination(isPresented: $showOptions) { options }
                .navigationDestination(isPresented: $showTracking) { trackingPage }
        }
        // A half-typed goal isn't lost to a stray downward swipe; Cancel still closes it.
        .interactiveDismissDisabled(hasTitle && !viewModel.isEditing)
        .deferAchievementCelebrations(.editing)
    }

    private var hasTitle: Bool {
        !viewModel.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: The short form

    private var essentials: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                let guidance = MiloMoments.goalEditor(hasTitle: hasTitle, isEditing: viewModel.isEditing)
                MiloSays(guidance.line ?? "", state: MiloAnimationState(cue: guidance.cue.rawValue), size: Size.miloRow + Spacing.md)
                    .accessibilityIdentifier("goal.milo")
                InItTextField("What do you want to do?", text: $viewModel.title, systemImage: "target", identifier: "goal.title")
                    .submitLabel(.done)
                if viewModel.healthKind == nil {
                    Menu {
                        Picker("Area", selection: $viewModel.category) {
                            ForEach(GoalCategory.allCases) { category in
                                Label(category.displayName, systemImage: category.symbolName).tag(category)
                            }
                        }
                    } label: {
                        HStack(spacing: Spacing.sm) {
                            Image(systemName: viewModel.category.symbolName).foregroundStyle(colors.accentStrong).frame(width: 22)
                            Text("Area").font(Typography.body).foregroundStyle(colors.textSecondary)
                            Spacer(minLength: Spacing.sm)
                            Text(viewModel.category.displayName).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Image(systemName: "chevron.up.chevron.down").font(Typography.footnote).foregroundStyle(colors.textTertiary)
                        }
                        .padding(.horizontal, Spacing.lg)
                        .padding(.vertical, Spacing.md + Spacing.xxs)
                        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                            colors.border,
                            lineWidth: Size.hairline
                        ))
                        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                    .accessibilityLabel("Area: \(viewModel.category.displayName)")
                    .accessibilityIdentifier("goal.category")
                }
                if let objective = viewModel.objective {
                    GoalObjectiveCard(viewModel: viewModel, objective: objective)
                }
                // While Milo's suggestions are up they are the next step; the templates come back with "Not now".
                if !viewModel.isEditing, viewModel.objective == nil || viewModel.healthKind != nil {
                    healthGoalPicker
                }
                if let kind = viewModel.healthKind {
                    Text(kind.trackingNote)
                        .font(Typography.footnote)
                        .foregroundStyle(colors.textSecondary)
                }
                if let direction = viewModel.healthKind?.weightDirection {
                    WeightSetupFields(direction: direction, draft: $viewModel.weightSetup)
                } else {
                    group("How often?") {
                        choices(GoalEditorViewModel.CadenceKind.allCases, selection: $viewModel.cadence, title: \.title, id: "goal.cadence")
                    }
                    group("How will you count it?") {
                        choices(Self.measures, selection: $viewModel.metricKind, title: \.title, id: "goal.metric")
                        if viewModel.metricKind != .completion {
                            HStack(spacing: Spacing.sm) {
                                InItTextField(
                                    viewModel.metricKind == .duration ? viewModel.durationUnit.title : "How many",
                                    text: $viewModel.targetText,
                                    systemImage: "number",
                                    identifier: "goal.target"
                                )
                                .numberPad()
                                if viewModel.needsUnit {
                                    InItTextField("Of what (runs, pages…)", text: $viewModel.unitLabel, identifier: "goal.unit")
                                        .plainTextField()
                                }
                            }
                        }
                    }
                }
                // Whether Apple Health fills this goal in is said here, in one row, not behind
                // "More options". It waits for a name: an untitled goal isn't about anything yet.
                if hasTitle || viewModel.isEditing {
                    if viewModel.healthSource != nil {
                        GoalTrackingRow(viewModel: viewModel) { showTracking = true }
                    } else if !viewModel.otherTrackingSources.isEmpty {
                        GoalTrackingMenu(viewModel: viewModel)
                    }
                }
                Button { showOptions = true } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(colors.accentStrong)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("More options").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Text(optionsSummary).font(Typography.caption).foregroundStyle(colors.textSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .frame(minHeight: Size.minimumTouchTarget)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                        colors.border,
                        lineWidth: Size.hairline
                    ))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("goal.more")
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Scrolls only when it has to: large text, or a keyboard in the way.
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(colors.background)
        .safeAreaInset(edge: .bottom) { saveBar }
        // Read from the layout rather than keyboard notifications, which a freshly presented sheet can miss: with the
        // keyboard up, the bottom safe area is the keyboard's height, far taller than any home indicator.
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.bottom > Self.keyboardInsetThreshold } action: { keyboardShown = $0 }
        // Keyed by the model: "Edit the similar goal" swaps in another one, which loads its own context.
        .task(id: ObjectIdentifier(viewModel)) { await viewModel.loadTrackingContext() }
        .confirmationDialog(
            "It looks like you're already working toward something similar!",
            isPresented: Binding(get: { viewModel.similarGoal != nil }, set: {
                if !$0 {
                    viewModel.dismissSimilar()
                }
            }),
            titleVisibility: .visible,
            presenting: viewModel.similarGoal
        ) { similar in
            Button("Edit existing goal") {
                editsSimilarGoal = true
                viewModel = viewModel.editor(forSimilar: similar)
            }
            Button("Use existing goal") { dismiss() }
            Button("Create a separate goal") {
                Task {
                    if let goal = await viewModel.createSeparately(alongside: similar) {
                        onSaved(goal)
                        dismiss()
                    }
                }
            }
            Button("Cancel", role: .cancel) { viewModel.dismissSimilar() }
        } message: { similar in
            Text("You already have \u{201C}\(similar.title)\u{201D}.")
        }
        .onChange(of: viewModel.metricKind) { _, _ in viewModel.shapeChanged() }
        .onChange(of: viewModel.category) { _, _ in viewModel.shapeChanged() }
        .onChange(of: viewModel.unitLabel) { _, _ in viewModel.shapeChanged() }
    }

    private var healthGoalPicker: some View {
        Menu {
            if viewModel.healthKind != nil {
                Button("Custom goal") { viewModel.clearHealthGoal() }
            }
            ForEach(HealthGoalKind.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.kinds) { kind in
                        Button {
                            Task { await viewModel.selectHealthGoal(kind) }
                        } label: {
                            Label(kind.title, systemImage: kind.symbolName)
                        }
                    }
                }
            }
        } label: {
            // A row that reads as tappable: what it is, what it does, and the system's menu chevron.
            HStack(spacing: Spacing.md) {
                Image(systemName: viewModel.healthKind?.symbolName ?? "heart.text.square")
                    .font(Typography.bodyEmphasis)
                    .foregroundStyle(colors.accentStrong)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(viewModel.healthKind?.title ?? "Health and fitness goals")
                        .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text(viewModel
                        .healthKind == nil ? "Steps, sleep, workouts, set up for Apple Health" :
                        "Change or go back to a custom goal")
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(Typography.footnote.weight(.semibold))
                    .foregroundStyle(colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Size.minimumTouchTarget)
            .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("goal.health.kind")
    }

    /// One line saying what the options are set to, so nothing behind the row is a surprise.
    private var optionsSummary: String {
        var parts = [viewModel.visibility.displayName]
        if viewModel.tracking == .automaticWhenAuthorized,
           let source = viewModel.suitableSources.first(where: { $0.id == viewModel.trackingSource }) {
            parts.append(source.permission == .health ? "tracked with Apple Health" : "tracked from \(source.title.lowercased())")
            if viewModel.isCountingGymVisits {
                parts.append("gym visits count")
            }
        } else {
            parts.append("manual check-ins")
        }
        if viewModel.cadence == .total, let deadline = viewModel.deadline {
            parts.append("by \(deadline.formatted(date: .abbreviated, time: .omitted))")
        }
        parts += viewModel.scheduleSummary
        if !viewModel.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("note added")
        }
        return parts.joined(separator: " · ")
    }

    private var saveTitle: String {
        if viewModel.isEditing {
            return "Save changes"
        }
        let more = viewModel.chosenRecommendations.count
        return more == 0 ? "Create goal" : "Create goal and \(more) more"
    }

    private var saveBar: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.validationMessage {
                NoticeBanner(message, kind: .error)
            }
            HStack(spacing: Spacing.sm) {
                saveButton
                if keyboardShown {
                    Button { Keyboard.hide() } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(Typography.bodyEmphasis)
                            .foregroundStyle(colors.textPrimary)
                            .frame(width: Size.minimumTouchTarget + Spacing.sm, height: Size.minimumTouchTarget + Spacing.xxs)
                            .background(colors.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(colors.border, lineWidth: Size.hairline))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide keyboard")
                    .accessibilityIdentifier("keyboard.done")
                }
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.md)
        .background(colors.background)
    }

    private var saveButton: some View {
        Button {
            Task {
                if let goal = await viewModel.save() {
                    if !editsSimilarGoal {
                        onSaved(goal)
                    }
                    dismiss()
                }
            }
        } label: {
            HStack {
                if viewModel.isSaving {
                    ProgressView().tint(colors.textOnAccent)
                }
                Text(saveTitle)
            }
        }
        .buttonStyle(.inIt(.primary, fullWidth: true))
        .disabled(viewModel.isSaving)
        .accessibilityIdentifier("goal.save")
    }

    // MARK: Tracking

    /// Apple Health and the gym, in full. Reached from the row on the form.
    private var trackingPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                MiloSays(
                    viewModel.canCountGymVisits
                        ? "Tell me which gym you go to and I'll notice when you've been."
                        : "I can keep count for you, so you can get on with it.",
                    state: .encouraging,
                    size: Size.miloRow + Spacing.md
                )
                GoalTrackingSetup(viewModel: viewModel)
                Button("Done") { showTracking = false }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("goal.tracking.done")
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(colors.background)
        .navigationTitle("Tracking")
        .inlineTitle()
        .keyboardDoneButton()
        .accessibilityIdentifier("goal.tracking.page")
    }

    // MARK: More options

    private var options: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                group("Why it matters (optional)") {
                    InItTextField("A note to yourself", text: $viewModel.detail, systemImage: "text.alignleft", identifier: "goal.detail")
                }
                if viewModel.cadence == .total {
                    group("Deadline (optional)") {
                        DatePicker(
                            "Finish by",
                            selection: Binding(
                                get: { viewModel.deadline ?? Date().addingTimeInterval(30 * 86_400) },
                                set: { viewModel.deadline = $0 }
                            ),
                            // A deadline in the past can't be met: it isn't offered.
                            in: Calendar.autoupdatingCurrent.startOfDay(for: Date())...,
                            displayedComponents: .date
                        )
                        .font(Typography.body)
                        if viewModel.deadline != nil {
                            Button("No deadline") { viewModel.deadline = nil }
                                .buttonStyle(.inItTertiary)
                        }
                    }
                }
                if viewModel.canSetBound {
                    group("Amount") {
                        choices(TargetBound.allCases, selection: $viewModel.bound, title: \.title, id: "goal.bound")
                        Text(viewModel.bound == .atMost
                            ? "Staying under the amount is the win. It's looked at when the period ends, and a period with nothing recorded is simply no data."
                            : "Reaching the amount is the win.")
                            .font(Typography.caption).foregroundStyle(colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        if viewModel.metricKind == .duration {
                            FlowLayout(spacing: Spacing.xs) {
                                ForEach(TargetUnit.minutes.siblings) { unit in
                                    SelectableChip(unit.title, isSelected: viewModel.durationUnit == unit) {
                                        viewModel.setDurationUnit(unit)
                                    }
                                    .accessibilityIdentifier("goal.durationUnit.\(unit.rawValue)")
                                }
                            }
                        }
                        if let current = viewModel.distanceUnit {
                            FlowLayout(spacing: Spacing.xs) {
                                ForEach(current.siblings) { unit in
                                    SelectableChip(unit.title, isSelected: current == unit) { viewModel.setDistanceUnit(unit) }
                                        .accessibilityIdentifier("goal.distanceUnit.\(unit.rawValue)")
                                }
                            }
                        }
                    }
                }
                group("Schedule") {
                    GoalScheduleOptions(viewModel: viewModel)
                }
                group("Who can see it?") {
                    choices(GoalVisibility.allCases, selection: $viewModel.visibility, title: \.displayName, id: "goal.visibility")
                    Text(visibilityNote).font(Typography.caption).foregroundStyle(colors.textTertiary)
                    if viewModel.isSensitive {
                        NoticeBanner(
                            "Goals like this stay private by default. You can share them with a circle later if you want to.",
                            kind: .info
                        )
                    }
                }
                group("Friends") {
                    Toggle(isOn: Binding(get: { viewModel.allowsMatching }, set: { viewModel.allowsMatching = $0 })) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Let friends find similar goals").font(Typography.bodyEmphasis)
                            Text(viewModel.matchingIsSensitive
                                ? "Off for goals like this. If you turn it on, friends can only see the general area, never your words, numbers or progress."
                                :
                                "Friends and circle-mates who also allow it can see you're both working on something like this. They never see your title or progress.")
                                .font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                    }
                    .tint(colors.accentStrong)
                    .accessibilityIdentifier("goal.matching")
                }
                group("Tracking") {
                    Toggle(isOn: Binding(
                        get: { viewModel.tracking == .automaticWhenAuthorized },
                        set: { viewModel.setTracksAutomatically($0) }
                    )) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Track automatically when possible").font(Typography.bodyEmphasis)
                            Text("You choose the source and grant access later. Manual check-ins always work.")
                                .font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                    }
                    .tint(colors.accentStrong)
                    .accessibilityIdentifier("goal.tracking.automatic")
                    if viewModel.tracking == .automaticWhenAuthorized {
                        trackingSources
                        Toggle(isOn: $viewModel.sharesProgress) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text("Share this commitment's progress").font(Typography.bodyEmphasis)
                                Text(
                                    "Off until you turn it on. Lets a challenge or circle count what fills this in. Private readings like sleep and energy are never counted or ranked, and nothing raw leaves your phone."
                                )
                                .font(Typography.caption).foregroundStyle(colors.textSecondary)
                            }
                        }
                        .tint(colors.accentStrong)
                        .accessibilityIdentifier("goal.sharesProgress")
                    }
                    if viewModel.asksWorkoutPlace {
                        workoutPlace
                    }
                }
                Button("Done") { showOptions = false }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("goal.options.done")
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(colors.background)
        .navigationTitle("More options")
        .inlineTitle()
        .keyboardDoneButton()
        .accessibilityIdentifier("goal.options")
    }

    private var visibilityNote: String {
        switch viewModel.visibility {
        case .private: "Only you. Milo still helps."
        case .circles: "Members of circles you share it with."
        case .public: "Anyone on InIt."
        }
    }

    @ViewBuilder private var trackingSources: some View {
        if viewModel.suitableSources.isEmpty {
            NoticeBanner("Nothing automatic fits this goal yet, so it stays on manual check-ins. That counts just the same.", kind: .info)
        } else {
            VStack(spacing: Spacing.sm) {
                ForEach(viewModel.suitableSources) { source in
                    Button { viewModel.trackingSource = source.id } label: {
                        HStack(spacing: Spacing.md) {
                            Image(systemName: source.symbolName).foregroundStyle(colors.accentStrong).frame(width: 28)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(source.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                Text(source.detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: viewModel.trackingSource == source.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(viewModel.trackingSource == source.id ? colors.accentStrong : colors.textTertiary)
                        }
                        .padding(Spacing.md)
                        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                            viewModel.trackingSource == source.id ? colors.accentStrong : colors.border,
                            lineWidth: viewModel.trackingSource == source.id ? 2 : Size.hairline
                        ))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("goal.tracking.source.\(source.id.rawValue)")
                    .accessibilityAddTraits(viewModel.trackingSource == source.id ? .isSelected : [])
                }
            }
        }
    }

    private var workoutPlace: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Where do you usually work out? (optional)").font(Typography.subheadline).foregroundStyle(colors.textPrimary)
            FlowLayout(spacing: Spacing.xs) {
                ForEach(WorkoutPlacePreference.allCases) { place in
                    SelectableChip(place.title, isSelected: viewModel.workoutPlace == place) {
                        viewModel.workoutPlace = viewModel.workoutPlace == place ? nil : place
                    }
                    .accessibilityIdentifier("goal.workoutPlace.\(place.rawValue)")
                }
            }
            Text(
                "Only used on this device to notice gym visits. Friends, circles and sponsors never see where or when you train, and a workout anywhere else counts just the same."
            )
            .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    // MARK: Pieces

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// One line of choices sharing the width equally, so a row can never run past the edge of the
    /// screen. At accessibility text sizes the choices wrap onto further lines instead of shrinking.
    @ViewBuilder
    private func choices<T: Hashable & RawRepresentable<String>>(
        _ options: [T],
        selection: Binding<T>,
        title: KeyPath<T, String>,
        id: String
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            FlowLayout(spacing: Spacing.xs) {
                ForEach(options, id: \.self) { option in
                    SelectableChip(option[keyPath: title], isSelected: selection.wrappedValue == option) { selection.wrappedValue = option }
                        .accessibilityIdentifier("\(id).\(option.rawValue)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: Spacing.xxs) {
                ForEach(options, id: \.self) { option in
                    let isSelected = selection.wrappedValue == option
                    Button { selection.wrappedValue = option } label: {
                        Text(option[keyPath: title])
                            .font(Typography.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(.horizontal, Spacing.xs)
                            .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget - Spacing.xs)
                            .foregroundStyle(isSelected ? colors.textOnSelected : colors.textPrimary)
                            .background(isSelected ? colors.selected : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .accessibilityIdentifier("\(id).\(option.rawValue)")
                }
            }
            .padding(Spacing.xxs)
            .background(colors.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(colors.border, lineWidth: Size.hairline))
            .animation(Motion.snappy(reduceMotion: reduceMotion), value: selection.wrappedValue)
        }
    }
}

#if os(iOS)
    #Preview("Goal editor") {
        GoalEditorView(viewModel: GoalEditorViewModel(dependencies: .preview)) { _ in }.theme(.matcha)
    }
#endif
