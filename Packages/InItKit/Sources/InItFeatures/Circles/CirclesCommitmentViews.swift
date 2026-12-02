import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// "Invitations" on top of the Circles tab: group commitments people have asked the viewer to join, with a
/// clear yes or no. Shows nothing when there are none.
struct CirclesInvitationsStrip: View {
    @State private var model: GroupCommitmentsTodayViewModel
    private let reloadToken: Int
    private let onAnswered: () -> Void

    init(dependencies: AppDependencies, reloadToken: Int, onAnswered: @escaping () -> Void) {
        _model = State(initialValue: GroupCommitmentsTodayViewModel(dependencies: dependencies, includeProgress: false))
        self.reloadToken = reloadToken
        self.onAnswered = onAnswered
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !model.invitations.isEmpty {
                SectionHeader("Invitations", subtitle: "Group commitments waiting for your answer")
                ForEach(model.invitations) { overview in
                    CommitmentInvitationCard(
                        overview: overview, isWorking: model.working.contains(overview.id),
                        onAccept: { share, rank, automatic in
                            Task {
                                await model.accept(overview, shareAmount: share, rankMe: rank, countAutomatically: automatic)
                                onAnswered()
                            }
                        },
                        onDecline: {
                            Task {
                                await model.decline(overview)
                                onAnswered()
                            }
                        }
                    )
                }
                if let notice = model.notice {
                    NoticeBanner(notice, kind: .info)
                }
            }
        }
        .task(id: reloadToken) { await model.load() }
        // Contain, so the children keep their own identifiers (a bare container identifier replaces them all).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("circles.invitations")
    }
}

/// A circle's running commitments under its card: a thin bar and one line each, so the group's progress is
/// readable without opening anything.
struct CircleCommitmentProgress: View {
    @State private var model: GroupCommitmentsTodayViewModel
    private let reloadToken: Int
    @Environment(\.colors) private var colors
    @Environment(\.dynamicTypeSize) private var typeSize

    init(circleID: CircleID, dependencies: AppDependencies, reloadToken: Int) {
        _model = State(initialValue: GroupCommitmentsTodayViewModel(dependencies: dependencies, circleID: circleID))
        self.reloadToken = reloadToken
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(model.rows.prefix(2)) { row in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    ProgressBar(progress: row.fraction).frame(width: 56)
                    // Two lines: the sentence after "this week" says whose part is done, and one line cut it off.
                    Text("\(row.title): \(row.summary)").font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 6 : 2)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Spacing.md)
        .task(id: reloadToken) { await model.load() }
    }
}

#if os(iOS)
    #Preview("Circles, invitations and progress") {
        VStack(alignment: .leading, spacing: Spacing.md) {
            CirclesInvitationsStrip(dependencies: .preview, reloadToken: 0, onAnswered: {})
            CircleCommitmentProgress(circleID: DevelopmentFixtures.commitmentCircle.id, dependencies: .preview, reloadToken: 0)
        }
        .padding(Spacing.screenMargin)
        .theme(.matcha)
    }
#endif
