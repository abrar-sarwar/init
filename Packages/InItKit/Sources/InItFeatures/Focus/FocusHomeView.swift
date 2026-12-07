import InItCore
import InItDesignSystem
import SwiftUI

/// The front door of Focus Mode: Milo in a quiet room, a way to start in two taps, and who else is focusing right now.
@MainActor
public struct FocusHomeView: View {
    @State private var controller: FocusSessionController
    @State private var showEnvironments = false
    @State private var showStats = false
    @State private var showOptions = false
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @State private var showSession = false
    @State private var customFocus = 25
    @State private var customBreak = 5
    @State private var pomodoroPreset: PomodoroPreset = .classic
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    private let suggestions: [FocusSuggestion]
    private let dependencies: AppDependencies
    private let lobbyFriends: [FocusLobbyFriend]

    enum PomodoroPreset: String, CaseIterable, Identifiable {
        case classic
        case long
        case custom
        var id: String {
            rawValue
        }

        var title: String {
            switch self {
            case .classic: "25 / 5"
            case .long: "50 / 10"
            case .custom: "Custom"
            }
        }
    }

    public init(
        controller: FocusSessionController,
        dependencies: AppDependencies,
        suggestions: [FocusSuggestion] = [],
        friends: [FocusLobbyFriend] = []
    ) {
        lobbyFriends = friends
        _controller = State(initialValue: controller)
        self.dependencies = dependencies
        self.suggestions = suggestions
    }

    public var body: some View {
        NavigationStack {
            Group {
                if controller.active == nil {
                    immersive
                } else {
                    classic
                }
            }
            .background(colors.background)
            .modifier(HideNavigationBarWhenImmersive(hidden: controller.active == nil))
            .navigationTitle("Focus")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("lockin.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showStats = true } label: { Image(systemName: "chart.bar") }
                        .accessibilityLabel("Focus stats").accessibilityIdentifier("focus.stats.open")
                }
            }
            .task {
                await controller.load()
                if controller.active != nil {
                    showSession = true
                }
            }
            .task(id: controller.active != nil) {
                // Rooms refresh every few seconds while one is open.
                while !Task.isCancelled, controller.active != nil {
                    try? await Task.sleep(for: .seconds(5))
                    await controller.refreshRoom()
                }
            }
            .fullScreenCoverOrSheet(isPresented: Binding(get: { showSession && controller.active != nil }, set: { showSession = $0 })) {
                FocusSessionView(controller: controller) { showSession = false }
            }
            .sheet(isPresented: $showEnvironments) { FocusEnvironmentPicker(
                selection: $controller.environment,
                unlocked: Set(FocusEnvironment.allCases)
            ) }
            .sheet(isPresented: $showStats) { FocusStatsView(stats: controller.stats, dependencies: dependencies) }
            .sheet(isPresented: Binding(get: { controller.completion != nil }, set: {
                if !$0 {
                    controller.dismissCompletion()
                }
            })) {
                if let done = controller.completion {
                    FocusCompletionView(completion: done) {
                        controller.dismissCompletion()
                    } another: {
                        controller.dismissCompletion()
                    }
                }
            }
        }
        .accessibilityIdentifier("screen.lockIn")
    }

    // MARK: Layouts

    /// While a session is running the home is just a way back to it.
    private var classic: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                hero
                if let running = controller.active {
                    runningCard(running)
                }
                todayCard
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.xl)
        }
    }

    private var focusingFriends: [FocusLobbyFriend] {
        lobbyFriends.filter(\.isFocusing)
    }

    /// The Focus place: a full-width room with Milo and whoever is already in it, and a panel to pick a mode and begin.
    private var immersive: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                FocusLobbyScene(environment: controller.environment, friends: lobbyFriends, myState: .relaxed)
                    .frame(height: proxy.size.height * 0.5 + proxy.safeAreaInsets.top)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
                VStack(spacing: Spacing.sm) {
                    topBar
                    whoIsHere
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Spacing.screenMargin)
                panel(height: proxy.size.height)
            }
        }
        .background(colors.background)
    }

    private var topBar: some View {
        HStack(spacing: Spacing.sm) {
            overlayButton("xmark", label: "Close", id: "lockin.close") { dismiss() }
            Spacer()
            overlayButton(controller.environment.symbolName, label: "Scene", id: "focus.environment.open") { showEnvironments = true }
            overlayButton("chart.bar", label: "Focus stats", id: "focus.stats.open") { showStats = true }
        }
    }

    private func overlayButton(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(colors.textPrimary)
                .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label).accessibilityIdentifier(id)
    }

    /// Avatars and one line about who is in the room right now; it says nothing when nobody is.
    @ViewBuilder private var whoIsHere: some View {
        if let sentence = lobbyFriends.focusingSentence {
            HStack(spacing: Spacing.sm) {
                HStack(spacing: -Spacing.sm) {
                    ForEach(focusingFriends.prefix(4)) { friend in
                        Avatar(initials: friend.initials, url: friend.avatarURL, size: 30)
                            .overlay(Circle().strokeBorder(colors.background, lineWidth: 2))
                    }
                }
                Text(sentence).font(Typography.footnote).foregroundStyle(colors.textPrimary)
            }
            .padding(.horizontal, Spacing.md).padding(.vertical, Spacing.xs)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("focus.whoIsHere")
        }
    }

    private func panel(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: Spacing.md) {
                Capsule().fill(colors.border).frame(width: 36, height: 4).frame(maxWidth: .infinity)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Ready to lock in?").font(Typography.title).foregroundStyle(colors.textPrimary)
                            if !controller.joinable.isEmpty {
                                Text("A room is open. Join it, or start your own.")
                                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            }
                        }
                        joinBanner
                        setup
                        ForEach(suggestions.prefix(1)) { suggestionCard($0) }
                    }
                }
            }
            .padding(.horizontal, Spacing.screenMargin).padding(.top, Spacing.sm)
            .frame(maxWidth: .infinity)
            .frame(height: height * 0.56)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: Radius.xl, topTrailingRadius: Radius.xl, style: .continuous)
                    .fill(colors.background).ignoresSafeArea(edges: .bottom)
            )
        }
    }

    /// The first open room, as the biggest thing in the panel.
    @ViewBuilder private var joinBanner: some View {
        if let summary = controller.joinable.first {
            Button {
                Task {
                    await controller.join(summary)
                    showSession = controller.active != nil
                }
            } label: {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "person.2.fill")
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Join \(summary.room.title)").font(Typography.bodyEmphasis)
                        Text("\(summary.presentCount) focusing · \(FocusStatsBuilder.duration(summary.combinedSeconds)) together")
                            .font(Typography.caption)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right")
                }
                .foregroundStyle(colors.textOnSelected)
                .padding(Spacing.md)
                .background(colors.selected, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lockin.join")
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(controller.active == nil ? "Ready to lock in?" : "Locked in").font(Typography.title)
                    .foregroundStyle(colors.textPrimary)
                Spacer()
                Button { showEnvironments = true } label: {
                    Label("Scene", systemImage: controller.environment.symbolName)
                        .font(Typography.caption).padding(.horizontal, Spacing.md).frame(minHeight: Size.minimumTouchTarget)
                        .background(colors.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(colors.border, lineWidth: Size.hairline))
                }
                .buttonStyle(.plain).foregroundStyle(colors.textPrimary)
                .accessibilityIdentifier("focus.environment.open")
            }
            FocusSceneHost(
                environment: controller.environment, snapshot: controller.snapshot, roster: controller.roomRoster,
                peopleStates: Dictionary(controller.roomPeople.map { ($0.userID, $0.state) }, uniquingKeysWith: { a, _ in a }),
                myState: controller.isRunning ? .focused : .relaxed
            )
            .frame(height: 230)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        }
    }

    // MARK: Setup

    /// How long, then Start. Everything else about the session is behind Options, which says what is set.
    private var setup: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            durationRow
            Button {
                Task {
                    await controller.start()
                    showSession = controller.active != nil
                }
            } label: {
                Label("Start focusing", systemImage: "play.fill")
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .accessibilityIdentifier("lockin.start")
            if let message = controller.errorMessage {
                NoticeBanner(message, kind: .error)
            }
            Button { withAnimation(Motion.standard(reduceMotion: reduceMotion)) { showOptions.toggle() } } label: {
                HStack(spacing: Spacing.sm) {
                    Text("Options").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Spacer(minLength: 0)
                    Text(optionsSummary).font(Typography.footnote).foregroundStyle(colors.textSecondary).lineLimit(1)
                    Image(systemName: showOptions ? "chevron.up" : "chevron.down")
                        .font(Typography.footnoteStrong).foregroundStyle(colors.textTertiary)
                }
                .frame(minHeight: Size.minimumTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("focus.options")
            if showOptions {
                options
            }
        }
    }

    private var optionsSummary: String {
        let kind = controller.plan.kind.title
        return controller.canShare ? "\(kind) · \(controller.audience.title)" : kind
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(FocusPlan.Kind.allCases, id: \.self) { kind in
                        SelectableChip(kind.title, systemImage: kind.symbolName, isSelected: controller.plan.kind == kind) { choose(kind) }
                            .accessibilityIdentifier("focus.kind.\(kind.rawValue)")
                    }
                }.padding(.horizontal, 1)
            }
            if !controller.goals.isEmpty {
                goalPicker
            }
            InItTextField("What are you working on? (optional)", text: $controller.note, systemImage: "pencil")
                .accessibilityIdentifier("lockin.note")
            if controller.canShare {
                audienceRow
            }
        }
    }

    private func choose(_ kind: FocusPlan.Kind) {
        switch kind {
        case .quick: controller.plan = .quick(minutes: 25)
        case .pomodoro: applyPomodoro()
        case .deep: controller.plan = .deep(minutes: 90)
        case .stopwatch: controller.plan = .stopwatch
        case .shared:
            controller.plan = .shared(minutes: 50)
            if controller.canShare, controller.audience == .solo {
                controller.audience = .friends
            }
        }
    }

    private func applyPomodoro() {
        switch pomodoroPreset {
        case .classic: controller.plan = .pomodoro(focusMinutes: 25, breakMinutes: 5, cycles: 4)
        case .long: controller.plan = .pomodoro(focusMinutes: 50, breakMinutes: 10, cycles: 3)
        case .custom: controller.plan = .pomodoro(focusMinutes: customFocus, breakMinutes: customBreak, cycles: controller.plan.totalCycles)
        }
    }

    @ViewBuilder private var durationRow: some View {
        switch controller.plan.kind {
        case .quick, .deep, .shared:
            let options: [Int] = controller.plan.kind == .quick ? [15, 25, 45, 60] : (controller.plan.kind == .deep ? [90, 120, 180] : [
                25,
                50,
                90
            ])
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(options, id: \.self) { minutes in
                        SelectableChip("\(minutes) min", isSelected: Int(controller.plan.focusSeconds / 60) == minutes) {
                            switch controller.plan.kind {
                            case .deep: controller.plan = .deep(minutes: minutes)
                            case .shared: controller.plan = .shared(minutes: minutes)
                            default: controller.plan = .quick(minutes: minutes)
                            }
                        }
                        .accessibilityIdentifier("lockin.length.\(minutes)")
                    }
                }.padding(.horizontal, 1)
            }
        case .pomodoro:
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    ForEach(PomodoroPreset.allCases) { preset in
                        SelectableChip(preset.title, isSelected: pomodoroPreset == preset) {
                            pomodoroPreset = preset
                            applyPomodoro()
                        }
                        .accessibilityIdentifier("focus.pomodoro.\(preset.rawValue)")
                    }
                }
                if pomodoroPreset == .custom {
                    Stepper("Focus \(customFocus) min", value: $customFocus, in: 5 ... 120, step: 5)
                        .onChange(of: customFocus) { _, _ in applyPomodoro() }
                    Stepper("Break \(customBreak) min", value: $customBreak, in: 1 ... 30)
                        .onChange(of: customBreak) { _, _ in applyPomodoro() }
                }
                Stepper(
                    controller.plan.totalCycles.map { "\($0) rounds" } ?? "Keep going",
                    value: Binding(get: { controller.plan.totalCycles ?? 0 }, set: {
                        var plan = controller.plan
                        plan.totalCycles = $0 == 0 ? nil : $0
                        controller.plan = plan
                    }),
                    in: 0 ... FocusPlan.maximumCycles
                )
            }
            .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
        case .stopwatch:
            Text("No time limit. Stop whenever you're done.").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
        }
    }

    private var goalPicker: some View {
        Menu {
            Button("Not counting toward a commitment") { controller.selectedGoalID = nil }
            ForEach(controller.goals) { goal in Button(goal.title) { controller.selectedGoalID = goal.id } }
        } label: {
            HStack {
                Image(systemName: "target")
                Text(controller.goals.first { $0.id == controller.selectedGoalID }
                    .map { "Counts toward: \($0.title)" } ?? "Not counting toward a commitment")
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote)
            }
            .font(Typography.subheadline).foregroundStyle(colors.textPrimary)
            .padding(.horizontal, Spacing.md).frame(minHeight: Size.minimumTouchTarget)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        }
        .accessibilityIdentifier("focus.goal")
    }

    private var audienceRow: some View {
        HStack(spacing: Spacing.sm) {
            ForEach([FocusAudience.solo, .friends], id: \.self) { audience in
                SelectableChip(
                    audience.title,
                    systemImage: audience == .solo ? "person" : "person.2",
                    isSelected: controller.audience == audience
                ) {
                    controller.audience = audience
                }
                .accessibilityIdentifier("lockin.audience.\(audience.rawValue)")
            }
        }
    }

    private func runningCard(_ session: ActiveFocusSession) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(session.title.isEmpty ? "Your session is running" : session.title).font(Typography.headline)
            if let snapshot = controller.snapshot {
                Text("\(snapshot.phaseCaption) · \(snapshot.clockText)").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
            Button("Back to the session") { showSession = true }.buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("focus.resume")
        }
    }

    // MARK: Friends and today

    @ViewBuilder private var friendsNow: some View {
        if !controller.joinable.isEmpty, controller.active == nil {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(controller.joinable
                    .count == 1 ? "A friend is focusing right now" : "\(controller.joinable.count) rooms are focusing right now")
                    .font(Typography.headline).foregroundStyle(colors.textPrimary)
                ForEach(controller.joinable, id: \.room.id) { summary in
                    HStack {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(summary.room.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Text("\(summary.presentCount) focusing · \(FocusStatsBuilder.duration(summary.combinedSeconds)) together")
                                .font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                        Spacer()
                        Button("Join") {
                            Task {
                                await controller.join(summary)
                                showSession = controller.active != nil
                            }
                        }
                        .buttonStyle(.inIt(.secondary))
                        .accessibilityIdentifier("lockin.join")
                    }
                    .padding(Spacing.md)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                        colors.border,
                        lineWidth: Size.hairline
                    ))
                }
            }
        }
    }

    @ViewBuilder private var todayCard: some View {
        if let stats = controller.stats, stats.sessionCount > 0 {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Today's focus: \(FocusStatsBuilder.duration(stats.todaySeconds))").font(Typography.headline)
                Text(
                    "This week: \(FocusStatsBuilder.duration(stats.weekSeconds)) in \(stats.focusDaysThisWeek) \(stats.focusDaysThisWeek == 1 ? "day" : "days")"
                )
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                FocusWeekBars(values: stats.lastSevenDays).frame(height: 38)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colors.surfaceTinted, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    private func suggestionCard(_ suggestion: FocusSuggestion) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(suggestion.headline).font(Typography.headline)
            Text(suggestion.detail).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            Button(suggestion.actionTitle) {
                controller.plan = suggestion.plan
                controller.audience = controller.canShare ? .friends : .solo
                controller.note = suggestion.roomTitle
            }
            .buttonStyle(.inIt(.secondary))
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.accentSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityIdentifier("focus.suggestion")
    }
}

struct FocusWeekBars: View {
    let values: [TimeInterval]
    @Environment(\.colors) private var colors

    var body: some View {
        let peak = max(values.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: Spacing.xs) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(index == values.count - 1 ? colors.accentStrong : colors.accent.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(4, CGFloat(value / peak) * 38))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct HideNavigationBarWhenImmersive: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        #if os(iOS)
            content.toolbar(hidden ? .hidden : .automatic, for: .navigationBar)
        #else
            content
        #endif
    }
}
