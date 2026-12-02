import InItCore
import InItDesignSystem
import SwiftUI

/// A circle's group commitments and its activity feed, reachable from the circle itself: one compact
/// card with a row per open commitment and a row for the feed. Nothing is shown when the circle has
/// no group commitments yet, apart from the feed link, so the screen stays short.
struct CircleGroupCommitmentsSection: View {
    let circleID: CircleID
    let dependencies: AppDependencies

    @State private var commitments: [GroupCommitment] = []
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !commitments.isEmpty {
                SectionHeader("Group commitments", subtitle: "Things this circle is doing together")
                ForEach(commitments) { commitment in
                    NavigationLink {
                        GroupCommitmentDetailView(commitmentID: commitment.id, dependencies: dependencies)
                    } label: {
                        row(commitment)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("circle.commitment.\(commitment.id.rawValue.uuidString)")
                }
            }
            NavigationLink {
                CircleActivityFeedView(circleID: circleID, dependencies: dependencies)
            } label: {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "leaf").foregroundStyle(colors.accentStrong).accessibilityHidden(true)
                    Text("Circle activity").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Size.minimumTouchTarget)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("circle.activity.open")
        }
        .task(id: circleID) { await load() }
    }

    private func row(_ commitment: GroupCommitment) -> some View {
        Card(padding: Spacing.md) {
            HStack(spacing: Spacing.md) {
                Image(systemName: commitment.mode.challengeKind.symbolName).foregroundStyle(colors.accentStrong)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(commitment.title).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(1)
                    Text(commitment.mode.title).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func load() async {
        let all = await (try? dependencies.groupCommitments.commitments(viewer: dependencies.currentUserID, circleID: circleID)) ?? []
        commitments = all.filter { $0.isOpen(now: Date()) }
    }
}
