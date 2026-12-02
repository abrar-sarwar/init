import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// Today's "Group commitments": invitations waiting for an answer, then one compact row per commitment with a
/// ring, a line that explains the number, and a one-tap check-in when it is counted by hand. Appears only when
/// there is something in it. Reload with `reloadToken`.
public struct GroupCommitmentsTodaySection: View {
    @State private var model: GroupCommitmentsTodayViewModel
    @State private var showCreate = false
    private let dependencies: AppDependencies
    private let reloadToken: Int
    @Environment(\.colors) private var colors

    public init(dependencies: AppDependencies, reloadToken: Int = 0) {
        self.dependencies = dependencies
        self.reloadToken = reloadToken
        _model = State(initialValue: GroupCommitmentsTodayViewModel(dependencies: dependencies))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if model.isVisible {
                SectionHeader("Group commitments", actionTitle: "Start one") { showCreate = true }
                ForEach(model.invitations) { overview in
                    CommitmentInvitationCard(
                        overview: overview, isWorking: model.working.contains(overview.id),
                        onAccept: { share, rank, automatic in
                            Task { await model.accept(overview, shareAmount: share, rankMe: rank, countAutomatically: automatic) }
                        },
                        onDecline: { Task { await model.decline(overview) } }
                    )
                }
                ForEach(model.rows) { row in
                    TodayCommitmentRow(
                        row: row, circleName: model.circleNames[row.id], dependencies: dependencies,
                        isWorking: model.working.contains(row.id), onCheckIn: { Task { await model.checkIn(row) } }
                    )
                }
                if let notice = model.notice {
                    NoticeBanner(notice, kind: .info)
                }
            }
        }
        .task(id: reloadToken) { await model.load() }
        .sheet(isPresented: $showCreate, onDismiss: { Task { await model.load() } }, content: {
            CreateGroupCommitmentView(dependencies: dependencies)
        })
        // Contain, so the children keep their own identifiers (a bare container identifier replaces them all).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.groupCommitments")
    }
}

/// One commitment on Today. The whole row opens it; the trailing button checks in by hand when that is how
/// it is counted.
struct TodayCommitmentRow: View {
    let row: CommitmentTodayRow
    let circleName: String?
    let dependencies: AppDependencies
    let isWorking: Bool
    let onCheckIn: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Card(padding: Spacing.md) {
            HStack(spacing: Spacing.md) {
                NavigationLink {
                    GroupCommitmentDetailView(commitmentID: row.id, dependencies: dependencies)
                } label: {
                    HStack(spacing: Spacing.md) {
                        ProgressRing(progress: row.fraction, size: Size.iconBadge, lineWidth: Size.ringStrokeHeavy)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            HStack(spacing: Spacing.xs) {
                                Text(row.title).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(1)
                                Chip(row.mode.title, tone: .neutral)
                            }
                            Text(row.summary).font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(2)
                            if let circleName {
                                Text(circleName).font(Typography.label).foregroundStyle(colors.textSecondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                trailing
            }
        }
        // Contain, so the children keep their own identifiers (a bare container identifier replaces them all).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.commitment.\(row.id.rawValue.uuidString)")
    }

    @ViewBuilder
    private var trailing: some View {
        if row.canCheckInByHand {
            Button(action: onCheckIn) {
                Image(systemName: "checkmark")
            }
            .buttonStyle(RoundIconButtonStyle(.primary))
            .disabled(isWorking)
            .accessibilityLabel("Check in for \(row.title)")
            .accessibilityIdentifier("today.commitment.checkIn")
        } else if row.viewerKeptToday == true {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.success)
                .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                .accessibilityLabel("Kept today")
        } else {
            Image(systemName: "chevron.right").font(Typography.caption).foregroundStyle(colors.textSecondary)
                .accessibilityHidden(true)
        }
    }
}

#if os(iOS)
    #Preview("Today, group commitments") {
        NavigationStack {
            ScrollView {
                GroupCommitmentsTodaySection(dependencies: .preview)
                    .padding(Spacing.screenMargin)
            }
        }
        .theme(.matcha)
    }
#endif
