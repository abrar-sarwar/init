import InItCore
import InItDesignSystem
import SwiftUI

/// The words this page uses for progress, in one place so every section says them the same way.
enum CircleOverviewText {
    /// A whole percent. Never rounds an unfinished week up to 100.
    static func percent(_ fraction: Double) -> String {
        fraction >= 1 ? "100%" : "\(min(99, Int((max(fraction, 0) * 100).rounded())))%"
    }

    static func finished(_ progress: CollectiveProgress) -> String {
        progress.participantCount == 0
            ? "Nobody has linked a commitment yet"
            : "\(progress.completedCount) of \(progress.participantCount) finished"
    }

    static func finishedWeeks(_ count: Int) -> String {
        "\(count.formatted()) finished \(count == 1 ? "week" : "weeks")"
    }

    static func members(_ count: Int) -> String {
        "\(count.formatted()) \(count == 1 ? "member" : "members")"
    }

    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    static func symbol(for milestone: CircleMilestone) -> String {
        milestone.kind == .stage ? "leaf.fill" : "checkmark.seal.fill"
    }
}

/// The first section: the pod, the garden, this week together, the viewer's own part, and what
/// the circle has reached lately.
struct CircleOverviewSection: View {
    let viewModel: CircleDetailViewModel
    let dependencies: AppDependencies
    let challengeReload: Int
    let onSelectMember: (CircleDetailViewModel.MemberProgress) -> Void
    let onShow: (CircleOverviewTab) -> Void
    let onLink: (CircleGoal) -> Void
    let onNewSharedGoal: () -> Void
    let onNewChallenge: () -> Void
    @Environment(\.colors) private var colors

    private var state: CollectiveService.CircleState? {
        viewModel.collectiveState
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if let motd = viewModel.circle.messageOfTheDay {
                messageOfTheDay(motd)
            }
            CircleOverviewPodCard(viewModel: viewModel, onSelectMember: onSelectMember) { onShow(.members) }
            CircleCommonGroundSection(circle: viewModel.circle, dependencies: dependencies)
            if let state {
                CircleOverviewGardenCard(growth: state.growth)
                weekCard(state)
                commitments(state)
                contribution(state)
                milestones(state)
            }
            challenges
            CircleOverviewAbout(circle: viewModel.circle)
        }
    }

    private func messageOfTheDay(_ text: String) -> some View {
        Card(padding: Spacing.md, style: .tinted) {
            HStack(alignment: .top, spacing: Spacing.md) {
                Image(systemName: "megaphone.fill").foregroundStyle(colors.accentStrong).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Message of the day").eyebrowStyle().foregroundStyle(colors.textTertiary)
                    Text(text).font(Typography.body).foregroundStyle(colors.textPrimary)
                }
            }
        }
    }

    // MARK: This week

    /// Everyone taking part, as one figure. With nobody taking part there is no figure at all:
    /// an empty week is not a week at zero.
    private func weekCard(_ state: CollectiveService.CircleState) -> some View {
        Card(padding: Spacing.md) {
            HStack(alignment: .center, spacing: Spacing.md) {
                if let fraction = state.weekFraction {
                    ZStack {
                        ProgressRing(progress: fraction)
                        if fraction < 1 {
                            Text(CircleOverviewText.percent(fraction)).font(Typography.label).foregroundStyle(colors.textPrimary)
                                .accessibilityHidden(true)
                        }
                    }
                } else {
                    IconBadge(systemImage: "link", tint: .neutral)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("This week").eyebrowStyle().foregroundStyle(colors.textTertiary)
                    Text("Collective progress").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text(weekLine(state)).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("circle.collective")
    }

    private func weekLine(_ state: CollectiveService.CircleState) -> String {
        if state.sharedGoals.isEmpty {
            return "This circle has no shared goals yet."
        }
        guard state.weekFraction != nil else {
            return "Nobody has linked a commitment yet."
        }
        let total = max(viewModel.circle.memberCount, state.participantCount)
        return "\(state.participantCount.formatted()) of \(CircleOverviewText.members(total)) taking part"
    }

    // MARK: Shared commitments

    private func commitments(_ state: CollectiveService.CircleState) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            CircleOverviewTitle("Shared commitments", actionTitle: state.sharedGoals.isEmpty ? nil : "All goals") { onShow(.goals) }
            if state.sharedGoals.isEmpty {
                Text(state.canManage
                    ? "Set something the circle works toward together. Each member brings their own commitment to it."
                    : "Nothing yet. The circle's owner or an admin can set a shared goal.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                if state.canManage {
                    Button(action: onNewSharedGoal) { Label("New shared goal", systemImage: "plus") }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("circle.overview.newGoal")
                }
            } else {
                Card(padding: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        ForEach(state.sharedGoals) { shared in
                            if shared.id != state.sharedGoals.first?.id {
                                Rectangle().fill(colors.border).frame(height: Size.hairline)
                            }
                            SharedGoalProgressRow(shared)
                        }
                    }
                }
                .accessibilityIdentifier("circle.commitments")
            }
        }
    }

    // MARK: Your contribution

    @ViewBuilder
    private func contribution(_ state: CollectiveService.CircleState) -> some View {
        if !state.sharedGoals.isEmpty {
            Card(padding: Spacing.md, style: .tinted) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Your contribution").eyebrowStyle().foregroundStyle(colors.textTertiary)
                    if let mine = viewModel.myWeekFraction {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                            Text(CircleOverviewText.percent(mine)).font(Typography.numeral).foregroundStyle(colors.textPrimary)
                            Text(mine >= 1 ? "of your week. Finished." : "of your own week so far")
                                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                        ProgressBar(progress: mine)
                        FlowLayout(spacing: Spacing.xs) {
                            ForEach(viewModel.myLinkedCommitments) { goal in
                                Chip(goal.title, systemImage: goal.category.symbolName, tone: .selected)
                            }
                        }
                        Button("Change what you link") { linkOrBrowse(state) }
                            .buttonStyle(.plain)
                            .font(Typography.footnote.weight(.semibold))
                            .foregroundStyle(colors.accentStrong)
                            .frame(minHeight: Size.minimumTouchTarget)
                            .accessibilityIdentifier("circle.contribution.change")
                    } else {
                        Text("You're not taking part yet").font(Typography.headline).foregroundStyle(colors.textPrimary)
                        Text(
                            "Link one of your commitments and it counts here. The circle sees how far you are through your own target, never the amount."
                        )
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        Button { linkOrBrowse(state) } label: { Label("Link a commitment", systemImage: "link") }
                            .buttonStyle(.inIt(.primary, fullWidth: true))
                            .accessibilityIdentifier("circle.contribution.link")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("circle.contribution")
        }
    }

    /// With one shared goal there is nothing to choose between, so its sheet opens directly.
    private func linkOrBrowse(_ state: CollectiveService.CircleState) {
        if state.sharedGoals.count == 1, let only = state.sharedGoals.first {
            onLink(only.goal)
        } else {
            onShow(.goals)
        }
    }

    // MARK: Milestones

    @ViewBuilder
    private func milestones(_ state: CollectiveService.CircleState) -> some View {
        let newest = Array(state.growth.milestones.reversed().prefix(3))
        if !newest.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                CircleOverviewTitle(
                    "Milestones",
                    actionTitle: state.growth.milestones.count > newest.count ? "See all" : nil
                ) { onShow(.activity) }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ForEach(newest) { CircleOverviewMilestoneRow(milestone: $0) }
                }
            }
            .accessibilityIdentifier("circle.milestones")
        }
    }

    // MARK: Challenges

    @ViewBuilder private var challenges: some View {
        ChallengeListSection(
            "Challenges",
            subtitle: "Shared efforts in this circle",
            source: .circle(viewModel.circle.id),
            dependencies: dependencies,
            emptyMessage: viewModel.isOwnerOrAdmin
                ? "No challenges yet. Start one for the circle."
                : "No challenges yet. Admins can start one.",
            reloadToken: challengeReload
        )
        if viewModel.isOwnerOrAdmin {
            Button(action: onNewChallenge) { Label("New challenge", systemImage: "plus") }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("circle.newChallenge")
        }
    }
}

/// The circle as its members' Milos. The main picture on the page, open for members and shut for
/// everyone else.
struct CircleOverviewPodCard: View {
    let viewModel: CircleDetailViewModel
    let onSelectMember: (CircleDetailViewModel.MemberProgress) -> Void
    let onSeeMembers: () -> Void
    @State private var podWidth: CGFloat = Size.podCompact
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(spacing: Spacing.sm) {
            PodView(
                members: viewModel.podMembers(),
                overflow: viewModel.pod?.roster.overflow ?? 0,
                style: viewModel.pod?.style ?? PodStyle.resolve(id: viewModel.circle.podStyleID, themeID: viewModel.circle.themeID),
                mood: viewModel.podMood,
                isClosed: viewModel.pod?.isClosed ?? true,
                width: podWidth,
                showsViewerTag: true,
                decorationID: viewModel.circle.podDecorationID
            ) { seat in
                if let member = viewModel.member(seat: seat.id) {
                    onSelectMember(member)
                }
            }
            // Headroom for hats and the "you" tag, which sit above the pod's own frame.
            .padding(.top, Spacing.xxxl)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                podWidth = max(Size.podMinimum, min(width - Spacing.xl, Size.podMaximum))
            }
            .accessibilityIdentifier("circle.pod")
            if viewModel.canSeeInside {
                Button(action: onSeeMembers) {
                    Text(caption).font(Typography.footnote).foregroundStyle(colors.accentStrong)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: Size.minimumTouchTarget)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows everyone in this circle")
                .accessibilityIdentifier("circle.members.all")
            } else {
                Text("Join to see who's growing in this pod.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .frame(minHeight: Size.minimumTouchTarget)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.sm)
        .padding(.horizontal, Spacing.sm)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
    }

    private var caption: String {
        switch viewModel.podMood {
        case .celebrating:
            viewModel.milestoneMoment == nil ? "Everyone's done for now. That's a pod." : "Something new, grown together."
        case .welcoming: "You're in the pod. Welcome!"
        default: "Tap a Milo to see who it is · See all members"
        }
    }
}

/// What the circle has grown: the picture, the stage, and how far it is to the next one. It only
/// ever grows, and the card says so.
struct CircleOverviewGardenCard: View {
    let growth: CircleGrowth
    @Environment(\.colors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let gardenHeight = Spacing.xxxl * 2

    var body: some View {
        // Side by side until the text is too large to share a line with the picture.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.md))
        return Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                layout {
                    CircleGardenView(stage: growth.stage.rawValue, progress: growth.progressToNextStage, height: Self.gardenHeight)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Circle garden").eyebrowStyle().foregroundStyle(colors.textTertiary)
                        Text(growth.stage.title)
                            .font(Typography.title3)
                            .foregroundStyle(colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(CircleOverviewText.finishedWeeks(growth.count))
                            .font(Typography.numeralSmall)
                            .foregroundStyle(colors.accentStrong)
                        Text("One for each member who keeps a shared goal for a week. A quiet week takes nothing away.")
                            .font(Typography.caption)
                            .foregroundStyle(colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if growth.stage.next != nil {
                    ProgressBar(progress: growth.progressToNextStage)
                }
                Text(nextLine).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("circle.garden")
    }

    /// How far the next stage is and what it brings.
    private var nextLine: String {
        guard let next = growth.stage.next, let remaining = growth.finishedWeeksToNextStage else {
            return "In full flower. Every pod decoration is unlocked."
        }
        let distance = "Next: \(next.title), \(remaining) more finished \(remaining == 1 ? "week" : "weeks") away."
        guard let decoration = next.unlockedDecorationID else { return distance }
        return "\(distance) It unlocks the \(decoration.capitalized) pod decoration."
    }
}

/// One milestone with the day it was reached.
struct CircleOverviewMilestoneRow: View {
    let milestone: CircleMilestone
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            IconBadge(
                systemImage: CircleOverviewText.symbol(for: milestone),
                tint: milestone.kind == .stage ? .green : .butter,
                size: Size.miloRow
            )
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(milestone.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(milestone.detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(CircleOverviewText.date(milestone.reachedAt)).font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the circle says about itself, and its rules. Shown to members and visitors alike.
struct CircleOverviewAbout: View {
    let circle: InItCore.Circle
    @Environment(\.colors) private var colors

    var body: some View {
        if circle.about != nil || circle.rules != nil {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if let about = circle.about {
                    CircleOverviewTitle("About")
                    Text(about).font(Typography.body).foregroundStyle(colors.textPrimary)
                }
                if let rules = circle.rules {
                    Card(padding: Spacing.md, style: .soft) {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("Circle rules").eyebrowStyle().foregroundStyle(colors.textTertiary)
                            Text(rules).font(Typography.footnote).foregroundStyle(colors.textPrimary)
                        }
                    }
                }
            }
        }
    }
}

/// The page for someone who is not a member: the pod, shut, a way in, and what the circle says
/// about itself. Nothing from inside the circle is loaded or shown.
struct CircleOverviewOutsider: View {
    let viewModel: CircleDetailViewModel
    let onJoin: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            CircleOverviewPodCard(viewModel: viewModel, onSelectMember: { _ in }, onSeeMembers: {})
            action
            CircleOverviewAbout(circle: viewModel.circle)
        }
    }

    @ViewBuilder private var action: some View {
        switch viewModel.membership {
        case .requested:
            Chip("Request sent", systemImage: "clock", tone: .info)
        case .notMember where viewModel.circle.visibility == .public:
            Button(action: onJoin) { Label(viewModel.circle.isFull ? "Circle is full" : "Join circle", systemImage: "plus") }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(viewModel.circle.isFull || viewModel.isWorking)
                .accessibilityIdentifier("circle.join")
        case .notMember where viewModel.circle.visibility == .requestOnly:
            Button(action: onJoin) { Label("Request to join", systemImage: "hand.raised") }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(viewModel.isWorking)
                .accessibilityIdentifier("circle.request")
        default:
            EmptyView()
        }
    }
}
