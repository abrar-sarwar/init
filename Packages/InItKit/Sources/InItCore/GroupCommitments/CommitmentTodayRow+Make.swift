import Foundation

public enum CommitmentText {
    public static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... 1)))
    }

    public static func amount(_ value: Double, unit: String) -> String {
        unit.isEmpty ? number(value) : "\(number(value)) \(unit)"
    }
}

public extension CommitmentTodayRow {
    /// One row of Today for a commitment the viewer is in, worked out from the engine's own progress so the
    /// ring, the line and the detail screen can never disagree. Competitive: a rank only when the viewer agreed.
    static func make(
        commitment: GroupCommitment, progress: CommitmentProgress, viewer: UserID, viewerState: ParticipationState?,
        countsByHand: Bool, sourceNotice: String? = nil, now: Date
    ) -> CommitmentTodayRow {
        let mine = progress.row(for: viewer)
        let keptToday = mine?.keptToday
        var fraction = progress.fraction
        var summary: String
        switch commitment.mode {
        case .together:
            let total = progress.total ?? 0
            let unit = progress.totalCountsKeptDays ? "days" : commitment.metric.unitLabel
            let period = commitment.targetPeriod == .weekly ? " this week" : ""
            summary = "\(CommitmentText.amount(total, unit: unit)) of \(CommitmentText.amount(commitment.sharedTarget, unit: unit))\(period)"
        case .sideBySide:
            fraction = progress.todayFraction ?? 0
            summary = "\(progress.keptToday) of \(progress.expectedToday) kept today"
        case .competitive:
            fraction = progress.todayFraction ?? 0
            if let ranking = progress.ranking, let me = ranking.first(where: { $0.userID == viewer }) {
                summary = "You're \(me.rank) of \(ranking.count) in the ranking"
            } else {
                summary = "\(progress.keptToday) of \(progress.expectedToday) kept today"
            }
        }
        if viewerState == .paused {
            summary += " · you're paused"
        } else if keptToday == true {
            summary += " · yours is done"
        }
        let active = commitment.status(now: now) == .active
        return CommitmentTodayRow(
            id: commitment.id, title: commitment.title, mode: commitment.mode, isInvitation: false,
            fraction: min(max(fraction, 0), 1), summary: summary, viewerKeptToday: keptToday,
            canCheckInByHand: active && viewerState == .joined && (countsByHand || sourceNotice != nil) && keptToday == false,
            circleID: commitment.circleID, sourceNotice: sourceNotice
        )
    }
}
