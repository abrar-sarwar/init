import InItCore
import InItDesignSystem
import SwiftUI

/// Today: a compact dashboard of the day.
///
/// Top to bottom: the date and a greeting with Messages and Notifications; Milo with the day in
/// three numbers; the week; quick actions; the modules this person chose (or that their goals call
/// for); today's commitments; their part in their circles; the latest lines of their log; the
/// recap. Every number is read off the same snapshots, so nothing here can disagree with a goal's
/// own page or with a circle's.
@MainActor
public struct TodayView: View {
    @State private var viewModel: TodayViewModel
    private let dependencies: AppDependencies
    @State private var showEditor = false
    @State private var checkInGoal: Goal?
    /// The day a check-in is for, when it isn't today (a correction made from an earlier day).
    @State private var checkInDate: Date?
    @State private var showDone = false
    @State private var showWardrobe = false
    @State private var showRecap = false
    @State private var showNutrition = false
    @State private var showLog = false
    @State private var showDashboardEditor = false
    @State private var showTracking = false
    @State private var showLockIn = false
    @State private var showNotifications = false
    @State private var challengeReload = 0
    @State private var animatingCostume = false
    @Environment(MiloLookModel.self) private var look: MiloLookModel?
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private let columns = [GridItem(.flexible(), spacing: Spacing.sm), GridItem(.flexible(), spacing: Spacing.sm)]

    public init(viewModel: TodayViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header
                    LoadStateView(viewModel.state, retry: viewModel.load) { items in
                        summaryCard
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
                            if !items.isEmpty {
                                commitments.tutorialTarget(.todayCommitments)
                                completed
                            }
                            if let costume = viewModel.costumeCelebration {
                                costumeUnlock(costume)
                            }
                            if !viewModel.celebration.isEmpty {
                                celebrationCard
                            }
                            dashboard
                            if items.contains(where: { $0.goal.healthKind?.isWeightManagement == true }) {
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
                    }
                    FriendsRightNow(
                        friends: viewModel.activeFriends,
                        rooms: viewModel.joinableFocus,
                        ongoing: viewModel.ongoingFocus,
                        onLockIn: { showLockIn = true }
                    )
                    GroupChallengesSection(dependencies: dependencies, reloadToken: viewModel.loadCount)
                    circles
                    recentActivity
                    if !viewModel.items.isEmpty {
                        recapLink
                    }
                    ChallengeListSection(
                        "Your challenges",
                        subtitle: "Progress you log on a goal you brought counts here too",
                        source: .joined,
                        dependencies: dependencies,
                        reloadToken: challengeReload + viewModel.loadCount
                    )
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .scrollContentBackground(.hidden)
            .hidingNavigationBar()
            .clearingFloatingTabBar()
            .reloadingWhenPeopleChange { await viewModel.load() }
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
            .refreshable {
                await viewModel.load()
                challengeReload += 1
            }
        }
        .sheet(isPresented: $showEditor) {
            GoalEditorView(viewModel: GoalEditorViewModel(dependencies: dependencies)) { goal in
                Task { await viewModel.goalCreated(goal) }
            }
        }
        .sheet(item: $checkInGoal, onDismiss: { checkInDate = nil }, content: { goal in
            CheckInSheet(viewModel: CheckInViewModel(goal: goal, dependencies: dependencies, date: checkInDate)) { _ in
                Task { await viewModel.progressRecorded(on: goal) }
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
            LockInView(viewModel: LockInViewModel(dependencies: dependencies))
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

    /// Milo, his line for the day, and the day in three numbers. With no goals yet, the way to make one.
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
                    Text("Pick one thing that matters to you. Milo can help you shape it.")
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    Button("Create a goal") { showEditor = true }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("today.empty.create")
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

    private var quickActions: some View {
        HStack(spacing: Spacing.sm) {
            QuickAction(title: "New goal", systemImage: "plus", isPrimary: true) { showEditor = true }
                .tutorialTarget(.newGoal)
                .accessibilityIdentifier("today.newGoal")
            if viewModel.open.count == 1, let only = viewModel.open.first {
                QuickAction(title: "Check in", systemImage: "checkmark") { checkIn(only.goal) }
                    .accessibilityIdentifier("today.quick.checkIn")
            } else if !viewModel.open.isEmpty {
                Menu {
                    ForEach(viewModel.open) { item in
                        Button(item.goal.title, systemImage: item.goal.category.symbolName) { checkIn(item.goal) }
                    }
                } label: {
                    QuickActionLabel(title: "Check in", systemImage: "checkmark", isPrimary: false)
                }
                .accessibilityIdentifier("today.quick.checkIn")
            }
            QuickAction(title: "Meal", systemImage: "fork.knife") { showNutrition = true }
                .accessibilityIdentifier("today.quick.meal")
            QuickAction(title: "Log", systemImage: "list.bullet") { showLog = true }
                .accessibilityIdentifier("today.quick.log")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.quickActions")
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
            if let goal = viewModel.items.first(where: { $0.goal.id == id })?.goal {
                checkInGoal = goal
            }
        case .nutrition: showNutrition = true
        case .trackingSettings: showTracking = true
        case .activityLog: showLog = true
        case .none: showDashboardEditor = true
        }
    }

    // MARK: Goals

    private var commitments: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Today", subtitle: commitmentsSubtitle)
            ForEach(viewModel.open) { item in
                GoalCard(item, trailing: quickAction(for: item.goal), now: viewModel.now, opensGoal: true)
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
        let others = viewModel.circleMoments.filter { !linked.contains($0.circle.id) }
        if !viewModel.contributions.isEmpty || !others.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Your circles", subtitle: viewModel.contributions.isEmpty ? nil : "What your commitments add this week")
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

    private var celebrationCard: some View {
        Card(style: .selected) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .center, spacing: Spacing.md) {
                    MiloAvatarView(state: .celebrating, size: 60)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(viewModel.celebration.count == 1 ? "Achievement earned" : "\(viewModel.celebration.count) achievements earned")
                            .eyebrowStyle()
                        ForEach(viewModel.celebration) { achievement in
                            Label(achievement.title, systemImage: achievement.symbolName).font(Typography.headline)
                        }
                        if !viewModel.celebrationRewards.isEmpty {
                            Text("Unlocked for Milo: \(viewModel.celebrationRewards.joined(separator: ", "))")
                                .font(Typography.footnote)
                        }
                    }
                }
                HStack(spacing: Spacing.sm) {
                    if !viewModel.celebrationRewards.isEmpty {
                        Button("Open wardrobe") {
                            showWardrobe = true
                            viewModel.dismissCelebration()
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("today.celebration.wardrobe")
                    }
                    Button("Nice") {
                        withAnimation(Motion.standard(reduceMotion: reduceMotion)) { viewModel.dismissCelebration() }
                    }
                    .buttonStyle(.inItSecondary)
                    .accessibilityIdentifier("today.celebration.dismiss")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.celebration")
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
