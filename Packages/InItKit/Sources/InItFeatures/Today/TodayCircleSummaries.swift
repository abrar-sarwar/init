import InItCore
import InItDesignSystem
import SwiftUI

/// The circles that have something going on today, on the Today screen: picture, members, today's
/// group progress, running commitments and what just happened. It only shows a circle that has
/// something to say (a running group commitment, unread activity or a recent accomplishment), so
/// Today stays compact; every other circle keeps the plain card the screen already had.
struct TodayCircleSummaries: View {
    let dependencies: AppDependencies
    /// The circles this person is in, to draw their pictures and to open them.
    let circles: [InItCore.Circle]
    let reloadToken: Int
    /// Reports which circles this section covers, so Today does not also show them a second time.
    let onCovered: (Set<CircleID>) -> Void

    @State private var model: CircleTodaySummaryViewModel

    init(dependencies: AppDependencies, circles: [InItCore.Circle], reloadToken: Int, onCovered: @escaping (Set<CircleID>) -> Void) {
        self.dependencies = dependencies
        self.circles = circles
        self.reloadToken = reloadToken
        self.onCovered = onCovered
        _model = State(initialValue: CircleTodaySummaryViewModel(dependencies: dependencies))
    }

    private var summaries: [CircleTodaySummary] {
        (model.state.value ?? []).filter {
            !$0.activeCommitments.isEmpty || $0.unreadCount > 0 || !$0.recentAccomplishments.isEmpty
        }
    }

    private var byID: [CircleID: InItCore.Circle] {
        Dictionary(circles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let lookup = byID
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ForEach(summaries) { summary in
                if let circle = lookup[summary.circleID] {
                    NavigationLink(value: circle) {
                        CircleTodaySummaryCard(
                            summary: summary,
                            names: model.names,
                            avatar: CircleAvatarSlot { _, _, _ in AnyView(CircleAvatar(circle, size: .row)) }
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task(id: reloadToken) {
            await model.load()
            onCovered(Set(summaries.map(\.circleID)).intersection(Set(circles.map(\.id))))
        }
    }
}
