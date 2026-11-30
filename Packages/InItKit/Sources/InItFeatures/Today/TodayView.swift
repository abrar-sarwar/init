import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct TodayView: View {
    @State private var viewModel: TodayViewModel
    private let dependencies: AppDependencies
    @State private var showEditor = false
    @State private var checkInGoal: Goal?
    @State private var showDone = true
    @State private var showWardrobe = false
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
                    if !viewModel.celebration.isEmpty {
                        celebrationCard
                    }
                    LoadStateView(viewModel.state, retry: viewModel.load) { items in
                        if items.isEmpty {
                            MiloAvatarView(state: .curious, size: 88).frame(maxWidth: .infinity)
                            EmptyState(
                                systemImage: "target",
                                title: "No goals yet",
                                message: "Pick one thing that matters to you. Milo can help you shape it.",
                                actionTitle: "Create a goal"
                            ) { showEditor = true }
                        } else {
                            if let line = viewModel.encouragement {
                                miloCard(line)
                            }
                            commitments
                            completed
                            if items.count < 3 {
                                addAnother
                            }
                        }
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
            .navigationTitle("Today")
            .largeTitleIfAvailable()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showEditor = true } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                        .accessibilityLabel("New goal")
                        .accessibilityIdentifier("today.newGoal")
                }
            }
            .navigationDestination(for: Goal.self) { goal in
                GoalDetailView(goal: goal, dependencies: dependencies) { Task { await viewModel.load() } }
            }
            .navigationDestination(for: ChallengeID.self) { id in
                ChallengeDetailView(challengeID: id, dependencies: dependencies) { Task { await viewModel.load()
                    challengeReload += 1
                } }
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
            CheckInSheet(viewModel: CheckInViewModel(goal: goal, dependencies: dependencies)) { _ in Task { await viewModel.load() } }
        }
        .sheet(isPresented: $showWardrobe) {
            WardrobeView(viewModel: WardrobeViewModel(dependencies: dependencies, look: look ?? MiloLookModel(dependencies: dependencies)))
        }
        .task { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.today.accessibilityIdentifier)
        .hapticOnChange(viewModel.lastQuickCheckIn)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(viewModel.dateLine.uppercased()).font(Typography.label).foregroundStyle(colors.textTertiary)
            Text(viewModel.greeting).font(Typography.title).foregroundStyle(colors.textPrimary)
            if !viewModel.items.isEmpty {
                Text(viewModel.open
                    .isEmpty ? "Everything's done for now. Nice." :
                    "\(viewModel.completedCount) of \(viewModel.items.count) done · \(viewModel.open.count) to go")
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            } else {
                Text("We're in it together.").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
        }
        .padding(.top, Spacing.sm)
    }

    private var celebrationCard: some View {
        Card(tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .center, spacing: Spacing.md) {
                    MiloAvatarView(state: .celebrating, size: 64)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(viewModel.celebration.count == 1 ? "Achievement earned" : "\(viewModel.celebration.count) achievements earned")
                            .font(Typography.label).foregroundStyle(colors.textTertiary)
                        ForEach(viewModel.celebration) { achievement in
                            Label(achievement.title, systemImage: achievement.symbolName)
                                .font(Typography.headline).foregroundStyle(colors.textPrimary)
                        }
                        if !viewModel.celebrationRewards.isEmpty {
                            Text("Unlocked for Milo: \(viewModel.celebrationRewards.joined(separator: ", "))")
                                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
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
                    .buttonStyle(.inItTertiary)
                    .accessibilityIdentifier("today.celebration.dismiss")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.celebration")
    }

    private func miloCard(_ line: String) -> some View {
        Card(padding: Spacing.md, tinted: true) {
            HStack(alignment: .top, spacing: Spacing.md) {
                MiloAvatarView(expression: viewModel.open.isEmpty ? .cheering : .happy, size: 44)
                Text(line).font(Typography.subheadline).foregroundStyle(colors.textPrimary)
            }
        }
        .accessibilityIdentifier("today.milo")
    }

    private var addAnother: some View {
        Button { showEditor = true } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: "plus.circle").font(.title2).foregroundStyle(colors.accentStrong)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Add another goal").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text("Or tell Milo what you want to get better at.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                Spacer()
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity)
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
                colors.accentStrong.opacity(0.5),
                style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])
            ))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.addAnother")
    }

    private var commitments: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Up next", subtitle: viewModel.open.isEmpty ? nil : "Tap a card for details, or check in right here")
            if viewModel.open.isEmpty {
                Card(tinted: true) {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "checkmark.seal.fill").font(.title2).foregroundStyle(colors.success)
                        Text("All commitments for this period are done.").font(Typography.body)
                    }
                }
            }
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

    private func quickAction(for goal: Goal) -> AnyView {
        AnyView(
            Button {
                Task {
                    if await viewModel.quickCheckIn(goal) == false {
                        checkInGoal = goal
                    }
                }
            } label: {
                Image(systemName: TodayViewModel.canQuickCheckIn(goal) ? "plus" : "square.and.pencil")
                    .font(.body.weight(.bold))
                    .foregroundStyle(colors.textOnAccent)
                    .frame(width: 40, height: 40)
                    .background(colors.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(TodayViewModel.canQuickCheckIn(goal) ? "Quick check-in" : "Log progress")
            .accessibilityIdentifier("today.quick.\(goal.id.rawValue.uuidString)")
        )
    }
}

#if os(iOS)
    #Preview("Today") {
        TodayView(viewModel: TodayViewModel(dependencies: .preview), dependencies: .preview).theme(.matcha)
    }
#endif
