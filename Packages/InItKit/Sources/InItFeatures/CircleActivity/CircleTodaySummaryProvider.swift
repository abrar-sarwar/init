import Foundation
import InItCore
import Observation

/// Builds the compact per-circle look the Today screen shows, from the same stores everything else reads.
/// Nothing here is a second source of truth: progress comes from `CommitmentEngine`, the news from the feed,
/// who is in from circle membership minus anyone hidden from the viewer.
public struct CircleTodaySummaryProvider: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    /// Every circle the viewer is in, unranked. Pass the result to `CircleRelevance.rank`.
    public func summaries(memberLimit: Int = 5) async -> [CircleTodaySummary] {
        let viewer = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let circles = await (try? dependencies.circles.circles(containing: viewer)) ?? []
        guard !circles.isEmpty else { return [] }
        let hidden = await dependencies.blocks.hidden(from: viewer)
        let unread = await (try? dependencies.circleActivity.unreadCounts(viewer: viewer)) ?? [:]
        var result: [CircleTodaySummary] = []
        for circle in circles {
            let members = await dependencies.circleManager?.members(of: circle.id) ?? []
            let visibleMembers = members.filter { !hidden.contains($0) }
            let commitments = await (try? dependencies.groupCommitments.commitments(viewer: viewer, circleID: circle.id)) ?? []
            var lines: [CircleTodaySummary.ActiveCommitment] = []
            var kept = 0
            var expected = 0
            var open = false
            for commitment in commitments where commitment.status(now: now) == .active {
                guard let snapshot = try? await dependencies.groupCommitments.snapshot(commitment.id, viewer: viewer),
                      let mine = snapshot.viewerParticipation(viewer), mine.state == .joined || mine.state == .paused else { continue }
                let progress = snapshot.progress(viewer: viewer, now: now)
                lines.append(.init(id: commitment.id, title: commitment.title, mode: commitment.mode, fraction: progress.fraction))
                kept += progress.keptToday
                expected += progress.expectedToday
                if progress.row(for: viewer)?.keptToday == false {
                    open = true
                }
            }
            let feed = await (try? dependencies.circleActivity.feed(circleID: circle.id, viewer: viewer, limit: 5)) ?? []
            let preference = await (try? dependencies.circleActivity.preference(for: circle.id, viewer: viewer))
            result.append(CircleTodaySummary(
                circleID: circle.id,
                name: circle.name,
                memberIDs: Array(visibleMembers.prefix(memberLimit)),
                memberCount: max(visibleMembers.count, circle.memberCount),
                dailyProgress: expected > 0 ? Double(kept) / Double(expected) : nil,
                activeCommitments: lines,
                recentAccomplishments: feed.prefix(3).map {
                    .init(
                        id: $0.event.id, kind: $0.event.kind, actorName: $0.actorName, title: $0.event.title,
                        milestonePercent: $0.event.milestonePercent, occurredAt: $0.event.occurredAt
                    )
                },
                unreadCount: unread[circle.id] ?? 0,
                lastActivityAt: feed.first?.event.occurredAt,
                viewerHasOpenCommitmentToday: open,
                notificationLevel: preference?.level ?? .mentionsAndMilestones
            ))
        }
        return result
    }

    /// The circles that deserve room on Today, most relevant first.
    public func mostRelevant(limit: Int = 3, memberLimit: Int = 5) async -> [CircleTodaySummary] {
        await CircleRelevance.rank(summaries(memberLimit: memberLimit), now: dependencies.dateProvider.now(), limit: limit)
    }
}

/// Entry point for the Today screen: load, then render `CircleTodaySummaryCard` for each entry.
@MainActor
@Observable
public final class CircleTodaySummaryViewModel {
    public private(set) var state: LoadState<[CircleTodaySummary]> = .idle
    /// Names for the avatars, by person. Missing names fall back to an initial-less avatar.
    public private(set) var names: [UserID: String] = [:]
    private let dependencies: AppDependencies
    private let limit: Int

    public init(dependencies: AppDependencies, limit: Int = 3) {
        self.dependencies = dependencies
        self.limit = limit
    }

    public func load() async {
        if state.value == nil {
            state = .loading
        }
        let summaries = await CircleTodaySummaryProvider(dependencies: dependencies).mostRelevant(limit: limit)
        let ids = Array(Set(summaries.flatMap(\.memberIDs)))
        if !ids.isEmpty, let profiles = try? await dependencies.profiles.profiles(for: ids) {
            names = Dictionary(profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        }
        state = .loaded(summaries)
    }
}
