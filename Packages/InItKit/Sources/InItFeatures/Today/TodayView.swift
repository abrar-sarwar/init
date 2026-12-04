import InItCore
import InItDesignSystem
import SwiftUI

/// Today: a compact dashboard of the day.
///
/// Top to bottom: the date and a greeting with Messages and Notifications; Milo with the day in
/// three numbers; the focus timer; the week; quick actions. Then the sections in the order the
/// person left them in Edit Dashboard (by default: today's commitments; the tiles they chose or that
/// their goals call for; a friend with a similar goal; challenges with friends; their part in their
/// circles; the latest lines of their log; the recap; the challenges they joined). Every number is read off the same snapshots, so nothing
/// here can disagree with a goal's
/// own page or with a circle's.
@MainActor
public struct TodayView: View {
    @State private var viewModel: TodayViewModel
    private let dependencies: AppDependencies
    @State private var showEditor = false
    @State private var checkInGoal: Goal?
    /// A goal opened from a dashboard tile rather than a row.
    @State private var openedGoal: Goal?
    /// The day a check-in is for, when it isn't today (a correction made from an earlier day).
    @State private var checkInDate: Date?
    @State private var showDone = false
    @State private var showWardrobe = false
    @State private var showRecap = false
    @State private var showNutrition = false
    @State private var showLog = false
    @State private var showWeight = false
    @State private var showDashboardEditor = false
    @State private var showTracking = false
    @State private var showLockIn = false
    @State private var discovery: DiscoveryRoute?
    @State private var showNotifications = false
    @State private var challengeReload = 0
    /// Circles already shown by the richer summary card, so the plain card is not repeated for them.
    @State private var summarisedCircles: Set<CircleID> = []
    @State private var animatingCostume = false
    @Environment(MiloLookModel.self) private var look: MiloLookModel?
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private let columns = [GridItem(.flexible(), spacing: Spacing.sm), GridItem(.flexible(), spacing: Spacing.sm)]

    public init(viewModel: TodayViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    /// Split out and type-erased: the whole screen as one nested generic type overflows the 1 MB main
    /// thread stack on a physical iPhone while resolving its metadata (the simulator has 8 MB).
    @ViewBuilder
    private func loadedContent(_ items: [GoalProgressItem]) -> some View {
        summaryCard
        FocusEntryButton(
            friends: lobbyFriends,
            hasRoomToJoin: !viewModel.joinableFocus.isEmpty,
            isRunning: viewModel.ongoingFocus != nil,
            environment: .cozyStudy,
            onOpen: { showLockIn = true }
        )
        if !viewModel.week.isEmpty {
            WeekStrip(
                days: viewModel.week,
                selected: viewModel.selectedDay,
                isCurrentWeek: viewModel.isShowingCurrentWeek,
                onSelect: { day in
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        viewModel.select(day.isToday ? nil : day.date)
                    }
                },
                onShift: { weeks in viewModel.shiftWeek(by: weeks) }
            )
        }
        if viewModel.selectedDay != nil {
            // Another day: what it held, in place of today's actions.
            dayPlan
        } else {
            quickActions
        }
    }

    /// Today's goals and tiles are shown for today only, once loaded; another day shows its plan instead.
    private var isShowingToday: Bool {
        viewModel.state.value != nil && viewModel.selectedDay == nil
    }

    /// One of the sections the person can reorder and hide in Edit Dashboard.
    @ViewBuilder
    private func section(_ section: TodaySection) -> some View {
        let shown = viewModel.layout.isVisible(section)
        switch section {
        case .commitments:
            if isShowingToday {
                if !viewModel.items.isEmpty {
                    commitments.tutorialTarget(.todayCommitments)
                    completed
                }
                if let costume = viewModel.costumeCelebration {
                    costumeUnlock(costume)
                }
            }
        case .dashboard:
            if isShowingToday, shown {
                dashboard
            }
            // Not a tile: it stays when the tiles are hidden, where it has always been.
            if isShowingToday {
                if viewModel.items.contains(where: { $0.goal.healthKind?.isWeightManagement == true }) {
                    NavigationLink {
                        WeightTrackingView(dependencies: dependencies)
                    } label: {
                        Label("Weight history", systemImage: "chart.xyaxis.line")
                            .font(Typography.bodyEmphasis)
                            .frame(minHeight: Size.minimumTouchTarget)
                    }
                    .accessibilityIdentifier("today.weight")
                }
            }
        case .friendMatches:
            if shown {
                TodayMatchCard(dependencies: dependencies, reloadToken: viewModel.loadCount)
            }
        case .challenges:
            // Invitations waiting for an answer stay even when the section is hidden: Notifications doesn't list them.
            GroupChallengesSection(dependencies: dependencies, reloadToken: viewModel.loadCount, invitationsOnly: !shown)
        case .yourChallenges:
            if shown {
                ChallengeListSection(
                    "Your challenges",
                    subtitle: "Progress you log on a goal you brought counts here too",
                    source: .joined,
                    dependencies: dependencies,
                    reloadToken: challengeReload + viewModel.loadCount
                )
            }
        case .circles:
            // Circle commitments waiting on the person stay even when circle progress is hidden.
            GroupCommitmentsTodaySection(
                dependencies: dependencies,
                reloadToken: viewModel.loadCount == 0 ? GroupCommitmentsTodaySection.waitingForToday
                    : viewModel.loadCount + viewModel.groupSyncCount + challengeReload
            )
            if shown {
                circles
            }
        case .recentActivity:
            if shown {
                recentActivity
            }
        case .weeklyRecap:
            if shown, !viewModel.items.isEmpty {
                recapLink
            }
        }
    }

    /// The quiet way into Edit Dashboard that stays when the dashboard tiles are hidden.
    private var editTodayLink: some View {
        Button { showDashboardEditor = true } label: {
            Label("Edit Today", systemImage: "slider.horizontal.3")
                .font(Typography.footnote.weight(.semibold))
                .foregroundStyle(colors.textSecondary)
                .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.customize")
    }

    private var lobbyFriends: [FocusLobbyFriend] {
        viewModel.activeFriends.map {
            FocusLobbyFriend(
                id: $0.profile.id,
                name: $0.profile.displayName,
                avatarURL: $0.profile.avatarURL,
                isFocusing: $0.presence == .focusing
            )
        }
    }

    /// After a goal is saved: if friends have compatible commitments, a moment to say so. Never blocks or delays the goal.
    private func showMatches(for goal: Goal) async {
        let matches = await GoalMatchingService(dependencies: dependencies).matches(for: goal)
        guard !matches.isEmpty else { return }
        // The editor sheet is still closing: wait for it before presenting the next one.
        try? await Task.sleep(for: .milliseconds(700))
        discovery = DiscoveryRoute(goal: goal, matches: matches, dependencies: dependencies)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header
                    LoadStateView(viewModel.state, retry: viewModel.load) { items in
                        AnyView(loadedContent(items))
                    }
                    if viewModel.isLayoutKnown {
                        ForEach(viewModel.layout.sections) { item in
                            AnyView(section(item))
                        }
                    }
                    editTodayLink
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .scrollContentBackground(.hidden)
            .hidingNavigationBar()
            .clearingFloatingTabBar()
            .reloadingWhenPeopleChange { await viewModel.load() }
            .task { await GoalMatchingService(dependencies: dependencies).syncAll() }
            .navigationDestination(item: $openedGoal) { goal in
                GoalDetailView(goal: goal, dependencies: dependencies) { Task { await viewModel.progressRecorded(on: goal) } }
            }
            .navigationDestination(for: Goal.self) { goal in
                GoalDetailView(goal: goal, dependencies: dependencies) { Task { await viewModel.progressRecorded(on: goal) } }
            }
            .navigationDestination(for: ChallengeID.self) { id in
                ChallengeDetailView(challengeID: id, dependencies: dependencies) { Task { await viewModel.load()
                    challengeReload += 1
                } }
            }
            .navigationDestination(for: InItCore.Circle.self) { circle in
                CircleDetailView(circle: circle, dependencies: dependencies) { Task { await viewModel.load() } }
            }
            .navigationDestination(isPresented: $showRecap) {
                RecapView(viewModel: RecapViewModel(dependencies: dependencies))
            }
            .navigationDestination(isPresented: $showNutrition) {
                NutritionView(dependencies: dependencies)
            }
            .navigationDestination(isPresented: $showLog) {
                ActivityLogView(dependencies: dependencies)
            }
            .navigationDestination(isPresented: $showWeight) {
                WeightTrackingView(dependencies: dependencies)
            }
            .refreshable {
                await viewModel.load()
                challengeReload += 1
            }
        }
        .sheet(isPresented: $showEditor) {
            GoalEditorView(viewModel: GoalEditorViewModel(dependencies: dependencies)) { goal in
                Task {
                    await viewModel.goalCreated(goal)
                    await showMatches(for: goal)
                }
            }
        }
        .sheet(item: $discovery, onDismiss: { Task { await viewModel.load() } }, content: { route in
            GoalMatchDiscoveryView(viewModel: route.model)
        })
        .sheet(item: $checkInGoal, onDismiss: { checkInDate = nil }, content: { goal in
            let sheet = CheckInViewModel(goal: goal, dependencies: dependencies, date: checkInDate)
            CheckInSheet(viewModel: sheet) { _ in
                Task { await viewModel.progressRecorded(on: goal, completedPeriod: sheet.completedPeriod) }
            }
        })
        // The day changed while the app was open (midnight, or the clock or time zone moved): the
        // next commitment opens by the calendar, so Today is read again rather than counted down to.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { @MainActor in await viewModel.load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            Task { @MainActor in await viewModel.load() }
        }
        .sheet(isPresented: $showWardrobe) {
            WardrobeView(viewModel: WardrobeViewModel(dependencies: dependencies, look: look ?? MiloLookModel(dependencies: dependencies)))
        }
        .sheet(isPresented: $showDashboardEditor, onDismiss: { Task { await viewModel.load() } }, content: {
            EditDashboardView(viewModel: DashboardEditorViewModel(dependencies: dependencies))
        })
        .sheet(isPresented: $showTracking, onDismiss: { Task { await viewModel.load() } }, content: {
            TrackingSettingsView(viewModel: TrackingSettingsViewModel(dependencies: dependencies))
        })
        .sheet(isPresented: $showLockIn, onDismiss: { Task { await viewModel.load() } }, content: {
            FocusHomeView(controller: FocusSessionController(dependencies: dependencies), dependencies: dependencies, friends: lobbyFriends)
        })
        .sheet(isPresented: $showNotifications, onDismiss: { Task { await viewModel.load() } }, content: {
            NotificationsView(viewModel: NotificationsViewModel(dependencies: dependencies), dependencies: dependencies)
        })
        // Coming back from the log, a meal or a goal: what changed there shows here.
        .onChange(of: showNutrition) { _, shown in
            if !shown {
                Task { await viewModel.load() }
            }
        }
        .onChange(of: showLog) { _, shown in
            if !shown {
                Task { await viewModel.load() }
            }
        }
        .onChange(of: showWeight) { _, shown in
            if !shown {
                Task { await viewModel.load() }
            }
        }
        .task {
            viewModel.animator.reduceMotion = reduceMotion
            await viewModel.load()
        }
        .onChange(of: reduceMotion) { _, new in viewModel.animator.reduceMotion = new }
        // A reaction has its moment, then Milo goes back to his line for the day.
        .task(id: viewModel.reactionCount) {
            guard viewModel.reaction != nil else { return }
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.standard(reduceMotion: reduceMotion)) { viewModel.settleReaction() }
        }
        .miloHaptic(viewModel.reaction?.haptic, trigger: viewModel.reactionCount)
        .onDisappear { viewModel.cancelGroupSync() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.today.accessibilityIdentifier)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .center, spacing: Spacing.sm) {
                Text(viewModel.dateLine.uppercased()).eyebrowStyle().foregroundStyle(colors.textTertiary)
                Spacer(minLength: 0)
                MessagesShortcut(dependencies: dependencies)
                Button { showNotifications = true } label: { Image(systemName: "bell") }
                    .buttonStyle(RoundIconButtonStyle(.soft))
                    .overlay(alignment: .topTrailing) {
                        if viewModel.hasNotifications {
                            Circle().fill(colors.danger).frame(width: Spacing.sm, height: Spacing.sm).accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel(viewModel.hasNotifications ? "Notifications, new" : "Notifications")
                    .accessibilityIdentifier("today.notifications")
            }
            Text(viewModel.personalGreeting)
                .font(Typography.title)
                .tracking(Typography.tightTracking)
                .foregroundStyle(colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("today.greeting")
        }
        .padding(.top, Spacing.sm)
    }

    // MARK: Summary

    /// Milo, his line for the day, and the day in three numbers. With no goals yet, a pointer to New goal.
    private var summaryCard: some View {
        Card(padding: Spacing.md, style: .tinted) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                miloHero
                if let costume = viewModel.newGoalCostume {
                    Label("Work toward \(costume.track.name)", systemImage: "lock")
                        .font(Typography.footnote)
                        .foregroundStyle(colors.textSecondary)
                }
                if viewModel.items.isEmpty {
                    Text("Pick one thing that matters to you. Milo will help you shape it.")
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                        .accessibilityIdentifier("today.empty.hint")
                } else {
                    HStack(alignment: .top, spacing: Spacing.sm) {
                        TodayStat(
                            value: "\(viewModel.summary.done)/\(viewModel.summary.total)",
                            label: "done for now",
                            progress: viewModel.summary.progress
                        )
                        .accessibilityIdentifier("today.summary.done")
                        TodayStat(
                            value: "\(viewModel.summary.activeDays)",
                            label: viewModel.summary.activeDays == 1 ? "active day this week" : "active days this week"
                        )
                        .accessibilityIdentifier("today.summary.week")
                        TodayStat(
                            value: viewModel.summary.streak.map(String.init) ?? "–",
                            label: viewModel.summary.streak == nil ? "no run going yet" : "in a row",
                            systemImage: viewModel.summary.streak == nil ? nil : "flame.fill"
                        )
                        .accessibilityIdentifier("today.summary.streak")
                    }
                }
                // The one way to start a goal, beside Milo, who helps shape it. With no goals yet it is the
                // main action; once there are goals it steps back so Check in below leads.
                Button { showEditor = true } label: {
                    Label("New goal", systemImage: "plus")
                }
                .buttonStyle(.inIt(viewModel.items.isEmpty ? .primary : .secondary, fullWidth: true))
                .tutorialTarget(.newGoal)
                .accessibilityIdentifier("today.newGoal")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.summary")
    }

    private var miloHero: some View {
        HStack(alignment: .center, spacing: Spacing.xs) {
            Button { showWardrobe = true } label: {
                MiloAvatarView(state: viewModel.animator.state, size: Size.miloCompanion - Spacing.lg, grounded: true)
                    .miloFlourish(viewModel.reaction?.flourish, trigger: viewModel.reactionCount)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your Milo")
            .accessibilityHint("Opens Milo's wardrobe")
            .accessibilityIdentifier("today.milo.avatar")
            SpeechBubble(
                viewModel.items.isEmpty ? MiloMoments.noGoals : viewModel.miloLine,
                tail: .leading,
                emphasized: viewModel.reaction != nil
            )
            .id(viewModel.miloLine)
            .transition(.opacity)
            Spacer(minLength: 0)
        }
        .overlay {
            if viewModel.reaction?.flourish == .confetti {
                ConfettiBurst(isActive: true, spread: 150).id(viewModel.reactionCount)
            }
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.miloLine)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.milo")
    }

    // MARK: Quick actions

    /// Check in, where New goal used to be: one tap for a single goal waiting on the person, a list for several.
    /// Goals tracked automatically count themselves, so with nothing waiting there is no button at all.
    @ViewBuilder
    private var quickActions: some View {
        let waiting = viewModel.needsAction
        let detail = waiting.count == 1 ? "1 left for now" : "\(waiting.count) left for now"
        if waiting.count == 1, let only = waiting.first {
            Button { checkIn(only.goal) } label: { CheckInBarLabel(detail: detail) }
                .buttonStyle(.plain)
                .accessibilityLabel("Check in, \(only.goal.title)")
                .accessibilityIdentifier("today.quick.checkIn")
        } else if !waiting.isEmpty {
            Menu {
                ForEach(waiting) { item in
                    Button(item.goal.title, systemImage: item.goal.category.symbolName) { checkIn(item.goal) }
                }
            } label: {
                CheckInBarLabel(detail: detail)
            }
            .accessibilityLabel("Check in, \(detail)")
            .accessibilityIdentifier("today.quick.checkIn")
        }
    }

    /// Counts it straight away when a tap is all it takes; otherwise opens the check-in sheet.
    private func checkIn(_ goal: Goal) {
        Task {
            if await viewModel.quickCheckIn(goal) == false {
                checkInGoal = goal
            } else if viewModel.done.contains(where: { $0.goal.id == goal.id }) {
                // It just moved to Done: open that group so "Completed for today" and when the
                // next one opens are on screen rather than behind "Show".
                withAnimation(Motion.standard(reduceMotion: reduceMotion)) { showDone = true }
            }
        }
    }

    // MARK: Modules

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Dashboard", actionTitle: "Edit") { showDashboardEditor = true }
                .accessibilityIdentifier("today.dashboard.edit")
            if viewModel.modules.isEmpty {
                Button { showDashboardEditor = true } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "square.grid.2x2").foregroundStyle(colors.accentStrong)
                        Text("Choose what to keep an eye on: steps, sleep, focus time, meals and more.")
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.dashboard.empty")
            } else {
                LazyVGrid(columns: columns, spacing: Spacing.sm) {
                    ForEach(viewModel.modules) { module in
                        Button { open(module.destination) } label: { ModuleTile(state: module) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("today.module.\(module.id)")
                    }
                }
            }
        }
    }

    private func open(_ destination: DashboardModuleState.Destination) {
        switch destination {
        case let .goal(id):
            if let item = viewModel.items.first(where: { $0.goal.id == id }) {
                // A goal tracked automatically has nothing to log by hand: open its page instead.
                if item.policy.needsAction(item.commitment) {
                    checkInGoal = item.goal
                } else {
                    openedGoal = item.goal
                }
            }
        case .nutrition: showNutrition = true
        case .trackingSettings: showTracking = true
        case .activityLog: showLog = true
        case .weight: showWeight = true
        case .none: showDashboardEditor = true
        }
    }

    // MARK: Goals

    private var commitments: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Today", subtitle: commitmentsSubtitle)
            ForEach(viewModel.objectives) { objective in
                NavigationLink(value: objective.goal) { ObjectiveRow(progress: objective) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today.objective.\(objective.goal.id.rawValue.uuidString)")
            }
            checkInStatus
            ForEach(viewModel.open) { item in
                // A goal InIt counts by itself (Apple Health, gym visits, the focus timer) has no check-in button.
                GoalCard(
                    item,
                    trailing: item.policy.isAutomatic ? trackedMark(item) : quickAction(for: item.goal),
                    now: viewModel.now,
                    opensGoal: true
                )
            }
            // Nothing is asked of these today, so there is nothing to tap: the row says why and what is next.
            ForEach(viewModel.resting) { item in
                NavigationLink(value: item.goal) {
                    GoalCard(item, trailing: restingMark, now: viewModel.now)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.goal.\(item.goal.id.rawValue.uuidString)")
            }
        }
    }

    /// Said only when it is true: what's left is automatic and its sources can deliver, or they can't.
    @ViewBuilder private var checkInStatus: some View {
        switch viewModel.checkInState {
        case .caughtUp:
            checkInStatusCard(
                title: "You're all caught up!",
                detail: "InIt is automatically tracking your remaining goals.",
                milo: .happy
            )
            .accessibilityIdentifier("today.caughtUp")
        case let .trackingUnavailable(sources):
            Button { showTracking = true } label: {
                checkInStatusCard(
                    title: "Some goals can't update right now",
                    detail: "\(ListFormatter.localizedString(byJoining: sources)) isn't sending readings. Tap to check tracking.",
                    milo: .encouraging,
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.trackingUnavailable")
        case .noGoals, .allDone, .needsAction:
            EmptyView()
        }
    }

    private func checkInStatusCard(title: String, detail: String, milo: MiloAnimationState, showsChevron: Bool = false) -> some View {
        HStack(spacing: Spacing.md) {
            MiloAvatarView(state: milo, size: Size.miloRow, animated: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
            }
        }
        .padding(Spacing.md)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var commitmentsSubtitle: String {
        var parts = viewModel.open.isEmpty ? ["Everything's done for now."] : [
            "\(viewModel.open.count) to go",
            "\(viewModel.completedCount) done"
        ]
        if !viewModel.resting.isEmpty {
            parts.append("\(viewModel.resting.count) resting")
        }
        return parts.joined(separator: viewModel.open.isEmpty ? " " : " · ")
    }

    /// Shown instead of a check-in button on a goal that is tracked automatically.
    private func trackedMark(_ item: GoalProgressItem) -> AnyView {
        let source = item.policy.source.flatMap { id in TrackingSource.all.first { $0.id == id } }
        return AnyView(
            Image(systemName: source?.symbolName ?? "arrow.triangle.2.circlepath")
                .font(.body.weight(.semibold))
                .foregroundStyle(colors.textTertiary)
                .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                .accessibilityLabel("Tracked automatically\(source.map { " from \($0.title)" } ?? "")")
                .accessibilityIdentifier("today.tracked.\(item.goal.id.rawValue.uuidString)")
        )
    }

    private var restingMark: AnyView {
        AnyView(
            Image(systemName: "moon.zzz")
                .font(.body.weight(.semibold))
                .foregroundStyle(colors.textTertiary)
                .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                .accessibilityHidden(true)
        )
    }

    // MARK: Another day

    /// The picked day: every goal that had a commitment, a rest day or some activity on it.
    private var dayPlan: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader(
                viewModel.selectedDayTitle ?? "",
                subtitle: viewModel.dayPlan.isEmpty ? "Nothing was scheduled." : nil,
                actionTitle: "Back to today"
            ) {
                withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { viewModel.shiftWeek(by: 0) }
            }
            ForEach(viewModel.dayPlan) { commitment in
                NavigationLink(value: commitment.goal) {
                    DayCommitmentRow(commitment: commitment) {
                        // Midday of that day, so the entry belongs to it whatever the hour is now.
                        let calendar = dependencies.engine.commitments.ownCalendar(for: commitment.goal)
                        checkInDate = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: commitment.day.date) ?? commitment.day.date
                        checkInGoal = commitment.goal
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.day.\(commitment.goal.id.rawValue.uuidString)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.dayPlan")
    }

    @ViewBuilder
    private var completed: some View {
        if !viewModel.done.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Done", subtitle: "\(viewModel.done.count) this period", actionTitle: showDone ? "Hide" : "Show") {
                    withAnimation(Motion.standard(reduceMotion: reduceMotion)) { showDone.toggle() }
                }
                if showDone || viewModel.open.isEmpty {
                    ForEach(viewModel.done) { item in
                        NavigationLink(value: item.goal) { GoalCard(item, now: viewModel.now) }.buttonStyle(.plain)
                            .accessibilityIdentifier("today.goal.\(item.goal.id.rawValue.uuidString)")
                    }
                }
            }
        }
    }

    private var recapLink: some View {
        Button { showRecap = true } label: {
            HStack(spacing: Spacing.md) {
                IconBadge(systemImage: "leaf", tint: .butter, size: Size.iconBadge - Spacing.sm)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Your week so far").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text("A recap of your progress, ready to keep or share.").font(Typography.footnote)
                        .foregroundStyle(colors.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
            }
            .padding(Spacing.md)
            .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.recap")
    }

    private func quickAction(for goal: Goal) -> AnyView {
        AnyView(
            Button { checkIn(goal) } label: {
                Image(systemName: TodayViewModel.canQuickCheckIn(goal) ? "checkmark" : "plus")
            }
            .buttonStyle(RoundIconButtonStyle(.primary))
            .accessibilityLabel(TodayViewModel.canQuickCheckIn(goal) ? "Quick check-in" : "Log progress")
            .accessibilityIdentifier("today.quick.\(goal.id.rawValue.uuidString)")
        )
    }

    // MARK: Circles

    /// The person's part in each shared circle goal, then a light moment for circles they haven't
    /// linked anything to yet. Each card opens that circle.
    @ViewBuilder private var circles: some View {
        let linked = Set(viewModel.contributions.map(\.circle.id))
        let others = viewModel.circleMoments.filter { !linked.contains($0.circle.id) && !summarisedCircles.contains($0.circle.id) }
        let allCircles = viewModel.contributions.map(\.circle) + viewModel.circleMoments.map(\.circle)
        if !viewModel.contributions.isEmpty || !viewModel.circleMoments.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Your circles", subtitle: viewModel.contributions.isEmpty ? nil : "What your commitments add this week")
                TodayCircleSummaries(
                    dependencies: dependencies,
                    circles: allCircles,
                    reloadToken: viewModel.loadCount,
                    onCovered: { summarisedCircles = $0 }
                )
                ForEach(viewModel.contributions) { contribution in
                    NavigationLink(value: contribution.circle) { ContributionCard(contribution: contribution) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("today.contribution.\(contribution.sharedGoal.id.rawValue.uuidString)")
                }
                ForEach(others) { moment in
                    NavigationLink(value: moment.circle) {
                        CirclePodCard(
                            circle: moment.circle,
                            pod: moment.pod,
                            caption: moment.line ?? "Nothing logged here yet today."
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today.circle.\(moment.circle.id.rawValue.uuidString)")
                }
            }
        }
    }

    // MARK: Log

    @ViewBuilder private var recentActivity: some View {
        if !viewModel.recentLog.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Recent activity", actionTitle: "See all") { showLog = true }
                    .accessibilityIdentifier("today.log.all")
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.recentLog.enumerated()), id: \.element.id) { index, item in
                        LogLine(item: item, calendar: dependencies.engine.calendar, now: dependencies.dateProvider.now())
                        if index < viewModel.recentLog.count - 1 {
                            Rectangle().fill(colors.border).frame(height: Size.hairline).padding(.leading, Size.iconBadge)
                        }
                    }
                }
                .padding(.horizontal, Spacing.md)
                .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                    colors.border,
                    lineWidth: Size.hairline
                ))
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("today.log")
        }
    }

    private func costumeUnlock(_ costume: CostumeEntitlement) -> some View {
        let item = dependencies.cosmetics.item(.outfit, costume.outfitID)
        return HStack(spacing: Spacing.md) {
            MiloAvatarView(
                state: animatingCostume ? .celebrating : .happy,
                size: Size.miloRow,
                style: MiloStyle(MiloAppearance(outfitID: costume.outfitID))
            )
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item?.name ?? "New outfit").font(Typography.headline)
                Text("Unlocked after 30 consistency days").font(Typography.footnote)
            }
            Spacer(minLength: 0)
            Button("View") {
                Task { await viewModel.acknowledgeCostume() }
                showWardrobe = true
            }
            .buttonStyle(.inItSecondary)
            .accessibilityLabel("View unlocked outfit in wardrobe")
            .accessibilityIdentifier("today.costume.wardrobe")
        }
        .foregroundStyle(colors.textPrimary)
        .padding(Spacing.md)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md))
        .task(id: costume.outfitID) {
            guard !reduceMotion else { return }
            animatingCostume = true
            defer { animatingCostume = false }
            try? await Task.sleep(for: .seconds(1.8))
        }
    }
}

/// A week as seven small days: today stands out, and a pea marks each day something was logged.
///
/// With `onSelect` each day is a button that shows that day's commitments, and with `onShift` the
/// ends of the strip step to the week before and after.
struct WeekStrip: View {
    let days: [TodayViewModel.Day]
    /// The day being looked at, when it isn't today.
    var selected: Date?
    var isCurrentWeek = true
    var onSelect: ((TodayViewModel.Day) -> Void)?
    /// Called with -1 or 1 to move a week, and 0 to come back to this one.
    var onShift: ((Int) -> Void)?
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if let onShift {
                step("chevron.left", label: "Previous week", id: "today.week.previous") { onShift(-1) }
            }
            ForEach(days) { day in
                if let onSelect {
                    Button { onSelect(day) } label: { cell(day) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(label(for: day))
                        .accessibilityAddTraits(day.date == selected || (selected == nil && day.isToday) ? .isSelected : [])
                        .accessibilityIdentifier("today.week.day.\(day.date.formatted(.dateTime.day()))")
                } else {
                    cell(day)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(label(for: day))
                }
            }
            if let onShift {
                step("chevron.right", label: "Next week", id: "today.week.next") { onShift(1) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.week")
    }

    private func step(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Typography.footnote.weight(.bold))
                .foregroundStyle(colors.textSecondary)
                .frame(width: Spacing.xl, height: Size.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func cell(_ day: TodayViewModel.Day) -> some View {
        let isSelected = day.date == selected
        return VStack(spacing: Spacing.xs) {
            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                .font(Typography.label)
                .foregroundStyle(day.isToday ? colors.textOnAccent.opacity(0.85) : colors.textTertiary)
            Text(day.date.formatted(.dateTime.day()))
                .font(Typography.numeralSmall)
                .foregroundStyle(day.isToday ? colors.textOnAccent : (day.isFuture ? colors.textTertiary : colors.textPrimary))
            PeaBodyShape()
                .fill(day.hasProgress ? (day.isToday ? colors.navigationSelected : colors.highlight) : Color.clear)
                .frame(width: 8, height: 7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
        .background(
            day.isToday ? colors.accent : (isSelected ? colors.accentSoft : colors.surface),
            in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.accentStrong, lineWidth: Spacing.xxs)
            } else if !day.isToday {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func label(for day: TodayViewModel.Day) -> String {
        var parts = [day.date.formatted(.dateTime.weekday(.wide).day().month(.wide))]
        if day.isToday {
            parts.append("today")
        }
        if day.hasProgress {
            parts.append("progress logged")
        }
        return parts.joined(separator: ", ")
    }
}

#if os(iOS)
    #Preview("Today") {
        TodayView(viewModel: TodayViewModel(dependencies: .preview), dependencies: .preview).theme(.matcha)
    }
#endif
