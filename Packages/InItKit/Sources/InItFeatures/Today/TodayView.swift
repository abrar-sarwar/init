import InItCore
import InItDesignSystem
import SwiftUI

/// Today: what there is to do, and Milo keeping you company while you do it.
///
/// Top to bottom: a greeting, the week at a glance, Milo with a line that reflects the real state
/// of the day, the goals still open, the ones already done, then (quietly) your circles and
/// challenges. No charts lead the screen; the first thing it answers is "what do I do today?".
@MainActor
public struct TodayView: View {
    @State private var viewModel: TodayViewModel
    private let dependencies: AppDependencies
    @State private var showEditor = false
    @State private var checkInGoal: Goal?
    @State private var showDone = true
    @State private var showWardrobe = false
    @State private var showRecap = false
    @State private var challengeReload = 0
    @Environment(MiloLookModel.self) private var look: MiloLookModel?
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: TodayViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    header
                    if !viewModel.week.isEmpty {
                        WeekStrip(days: viewModel.week)
                    }
                    if !viewModel.celebration.isEmpty {
                        celebrationCard
                    }
                    LoadStateView(viewModel.state, retry: viewModel.load) { items in
                        if items.isEmpty {
                            EmptyState(
                                .garden,
                                title: MiloMoments.noGoals,
                                message: "Pick one thing that matters to you. Milo can help you shape it.",
                                actionTitle: "Create a goal"
                            ) { showEditor = true }
                        } else {
                            miloHero
                            commitments
                            completed
                            if items.count < 3 {
                                addAnother
                            }
                            recapLink
                        }
                    }
                    circles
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
            .refreshable {
                await viewModel.load()
                challengeReload += 1
            }
        }
        .sheet(isPresented: $showEditor) {
            GoalEditorView(viewModel: GoalEditorViewModel(dependencies: dependencies)) { _ in Task { await viewModel.load() } }
        }
        .sheet(item: $checkInGoal) { goal in
            CheckInSheet(viewModel: CheckInViewModel(goal: goal, dependencies: dependencies)) { _ in
                Task { await viewModel.progressRecorded(on: goal) }
            }
        }
        .sheet(isPresented: $showWardrobe) {
            WardrobeView(viewModel: WardrobeViewModel(dependencies: dependencies, look: look ?? MiloLookModel(dependencies: dependencies)))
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
        HStack(alignment: .top, spacing: Spacing.md) {
            HeroTitle(viewModel.personalGreeting, eyebrow: viewModel.dateLine)
            Spacer(minLength: 0)
            MessagesShortcut(dependencies: dependencies)
            Button { showEditor = true } label: { Image(systemName: "plus") }
                .buttonStyle(RoundIconButtonStyle(.primary))
                .accessibilityLabel("New goal")
                .accessibilityIdentifier("today.newGoal")
        }
        .padding(.top, Spacing.md)
    }

    // MARK: Milo

    private var miloHero: some View {
        HStack(alignment: .center, spacing: Spacing.xs) {
            Button { showWardrobe = true } label: {
                MiloAvatarView(state: viewModel.animator.state, size: Size.miloCompanion, grounded: true)
                    .miloFlourish(viewModel.reaction?.flourish, trigger: viewModel.reactionCount)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your Milo")
            .accessibilityHint("Opens Milo's wardrobe")
            .accessibilityIdentifier("today.milo.avatar")
            SpeechBubble(viewModel.miloLine, tail: .leading, emphasized: viewModel.reaction != nil)
                .id(viewModel.miloLine)
                .transition(.opacity)
            Spacer(minLength: 0)
        }
        .overlay {
            if viewModel.reaction?.flourish == .confetti {
                ConfettiBurst(isActive: true, spread: 150).id(viewModel.reactionCount)
            }
        }
        .animation(.easeOut(duration: 0.2), value: viewModel.miloLine)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.milo")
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

    // MARK: Goals

    private var commitments: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader(
                "Today",
                subtitle: viewModel.open.isEmpty ? "Everything's done for now." : "\(viewModel.open.count) to go · \(viewModel.completedCount) done"
            )
            ForEach(viewModel.open) { item in
                NavigationLink(value: item.goal) {
                    GoalCard(item, trailing: quickAction(for: item.goal))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.goal.\(item.goal.id.rawValue.uuidString)")
            }
        }
    }

    @ViewBuilder
    private var completed: some View {
        if !viewModel.done.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader("Done", subtitle: "\(viewModel.done.count) this period", actionTitle: showDone ? "Hide" : "Show") {
                    withAnimation(Motion.standard(reduceMotion: reduceMotion)) { showDone.toggle() }
                }
                if showDone {
                    ForEach(viewModel.done) { item in
                        NavigationLink(value: item.goal) { GoalCard(item) }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var addAnother: some View {
        Button { showEditor = true } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: "plus").font(.body.weight(.bold)).foregroundStyle(colors.accentStrong)
                    .frame(width: Size.iconBadge, height: Size.iconBadge)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Add another goal").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text("Or tell Milo what you want to get better at.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                Spacer()
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity)
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
                colors.accentStrong.opacity(0.45),
                style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])
            ))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.addAnother")
    }

    private var recapLink: some View {
        Button { showRecap = true } label: {
            HStack(spacing: Spacing.md) {
                IconBadge(systemImage: "leaf", tint: .butter)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Look how far you've grown").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text("Your progress so far, ready to keep or share.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
            }
            .padding(Spacing.md)
            .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.recap")
    }

    private func quickAction(for goal: Goal) -> AnyView {
        AnyView(
            Button {
                Task {
                    if await viewModel.quickCheckIn(goal) == false {
                        checkInGoal = goal
                    }
                }
            } label: {
                Image(systemName: TodayViewModel.canQuickCheckIn(goal) ? "checkmark" : "plus")
            }
            .buttonStyle(RoundIconButtonStyle(.primary))
            .accessibilityLabel(TodayViewModel.canQuickCheckIn(goal) ? "Quick check-in" : "Log progress")
            .accessibilityIdentifier("today.quick.\(goal.id.rawValue.uuidString)")
        )
    }

    // MARK: Circles

    /// A light social moment per circle: the real pod, and what its members got done today.
    @ViewBuilder private var circles: some View {
        if !viewModel.circleMoments.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader("Your circles")
                ForEach(viewModel.circleMoments) { moment in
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
}

/// The current week as seven small days: today stands out, and a pea marks each day something was logged.
struct WeekStrip: View {
    let days: [TodayViewModel.Day]
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(days) { day in
                VStack(spacing: Spacing.xs) {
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
                .background(day.isToday ? colors.accent : colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay {
                    if !day.isToday {
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(for: day))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.week")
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
