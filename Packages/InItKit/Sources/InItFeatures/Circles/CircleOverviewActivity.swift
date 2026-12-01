import InItCore
import InItDesignSystem
import SwiftUI

/// The second section: what members have done on the shared goals this week, and what the garden
/// has reached, with dates.
///
/// Everything here is something a member could already see. Each row is a share of that person's
/// own target; there are no amounts and no health data, and the rows keep the order the service
/// gives them, which has nothing to do with who is ahead. Someone the viewer has blocked (or been
/// blocked by) is counted with the others and never listed.
struct CircleOverviewActivitySection: View {
    let viewModel: CircleDetailViewModel
    let onShow: (CircleOverviewTab) -> Void
    let onRecap: () -> Void
    @Environment(\.colors) private var colors

    /// A fixed column for the bar and the figure beside it, so rows line up.
    private static let barWidth = Spacing.xxxl + Spacing.lg
    private static let figureWidth = Spacing.xxl + Spacing.md

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                CircleOverviewTitle("This week")
                Text("How far each person is through their own target. It isn't a ranking, and the amounts stay with them.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if viewModel.activity.isEmpty {
                Text("Nothing to show yet. Activity appears here once the circle has a shared goal.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                Button("See shared goals") { onShow(.goals) }
                    .buttonStyle(.inItTertiary)
                    .accessibilityIdentifier("circle.activity.goals")
            }
            ForEach(viewModel.activity) { goalCard($0) }
            history
            Button(action: onRecap) { Label("Circle recap", systemImage: "leaf") }
                .buttonStyle(.inIt(.tertiary, fullWidth: true))
                .accessibilityIdentifier("circle.recap")
        }
    }

    // MARK: Contributions

    private func goalCard(_ activity: CircleDetailViewModel.SharedGoalActivity) -> some View {
        let progress = activity.sharedGoal.progress
        return Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    if let category = activity.sharedGoal.goal.category {
                        Image(systemName: category.symbolName).font(Typography.footnote).foregroundStyle(colors.accentStrong)
                            .accessibilityHidden(true)
                    }
                    Text(activity.sharedGoal.goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Spacing.sm)
                    if progress.participantCount > 0 {
                        Text("\(progress.participantCount.formatted()) taking part").font(Typography.caption)
                            .foregroundStyle(colors.textSecondary)
                    }
                }
                if progress.participantCount == 0 {
                    Text("Nobody has linked a commitment yet.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                ForEach(activity.rows) { row($0) }
                if activity.unlistedCount > 0 {
                    Text(unlistedLine(activity))
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                        .accessibilityIdentifier("circle.activity.unlisted")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("circle.activity.\(activity.id)")
    }

    private func unlistedLine(_ activity: CircleDetailViewModel.SharedGoalActivity) -> String {
        let count = activity.unlistedCount
        if activity.rows.isEmpty {
            return count == 1 ? "1 member is taking part." : "\(count.formatted()) members are taking part."
        }
        return count == 1 ? "1 more member is taking part." : "\(count.formatted()) more members are taking part."
    }

    private func row(_ row: CircleDetailViewModel.ContributionRow) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            MemberMilo(profile: row.profile, size: Size.miloInline + Spacing.xs, state: row.isComplete ? .proud : .happy)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(name(row)).font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textPrimary)
                    .lineLimit(1)
                if !row.visibleTitles.isEmpty {
                    Text(row.visibleTitles.joined(separator: ", ")).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .lineLimit(2)
                }
                if !row.hasData {
                    Text("No check-ins yet this week").font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.hasData {
                ProgressBar(progress: row.fraction).frame(width: Self.barWidth)
                Group {
                    if row.isComplete {
                        Image(systemName: "checkmark.circle.fill").font(Typography.headline).foregroundStyle(colors.success)
                    } else {
                        Text(CircleOverviewText.percent(row.fraction)).font(Typography.numeralSmall).foregroundStyle(colors.textPrimary)
                    }
                }
                .frame(width: Self.figureWidth, alignment: .trailing)
            }
        }
        .frame(minHeight: Size.miloRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name(row))
        .accessibilityValue(spoken(row))
        .accessibilityIdentifier("circle.activity.row")
    }

    private func name(_ row: CircleDetailViewModel.ContributionRow) -> String {
        if row.isViewer {
            return "You"
        }
        return row.profile?.displayName ?? "A member"
    }

    private func spoken(_ row: CircleDetailViewModel.ContributionRow) -> String {
        let commitments = row.visibleTitles.isEmpty ? "" : row.visibleTitles.joined(separator: ", ") + ". "
        if row.isComplete {
            return commitments + "Finished this week"
        }
        guard row.hasData else { return commitments + "No check-ins yet this week" }
        return commitments + "\(CircleOverviewText.percent(row.fraction)) of \(row.isViewer ? "your" : "their") own target this week"
    }

    // MARK: Garden history

    @ViewBuilder private var history: some View {
        let milestones = Array((viewModel.collectiveState?.growth.milestones ?? []).reversed())
        VStack(alignment: .leading, spacing: Spacing.sm) {
            CircleOverviewTitle("Garden milestones")
            if milestones.isEmpty {
                Text("None yet. The first arrives when a member finishes a week on a shared goal.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            ForEach(milestones) { CircleOverviewMilestoneRow(milestone: $0) }
        }
        .accessibilityIdentifier("circle.activity.milestones")
    }
}
