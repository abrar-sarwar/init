import Foundation

/// One person's place in a challenge.
public struct ChallengeStanding: Identifiable, Sendable, Hashable {
    public let userID: UserID
    /// What they added, in the challenge's unit. For commitment challenges this is the ratio 0…1.
    public let contribution: Double
    /// What ranking uses: the contribution after caps. Never more than the cap, so nobody wins by
    /// simply doing unlimited amounts.
    public let score: Double
    /// 1-based; equal scores share a rank and the next rank is skipped (1, 1, 3). `nil` when this
    /// challenge does not rank people or the person has nothing countable yet.
    public let rank: Int?
    public var id: UserID {
        userID
    }

    public init(userID: UserID, contribution: Double, score: Double, rank: Int?) {
        self.userID = userID
        self.contribution = contribution
        self.score = score
        self.rank = rank
    }
}

public struct ChallengeMilestone: Sendable, Hashable, Identifiable {
    public let fraction: Double
    public let reachedAt: Date?
    public var id: Double {
        fraction
    }

    public var isReached: Bool {
        reachedAt != nil
    }
}

public struct ChallengeActivity: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case joined(UserID)
        case contributed(UserID, amount: Double)
        case milestone(fraction: Double)
    }

    public let kind: Kind
    public let date: Date
    public var id: String {
        "\(kind)|\(date.timeIntervalSince1970)"
    }
}

public struct ChallengeProgress: Sendable, Hashable {
    public let challengeID: ChallengeID
    public let participantCount: Int
    /// Collective: the shared total. Parallel and commitment challenges: the average ratio.
    public let total: Double
    /// Progress toward the shared target (or the average commitment ratio), 0…1.
    public let fraction: Double
    public let standings: [ChallengeStanding]
    public let milestones: [ChallengeMilestone]
    public let activity: [ChallengeActivity]
    public let isRanked: Bool
    /// False when sensitive goals take part: only group progress and milestones are shown then.
    public let showsIndividuals: Bool

    public func standing(of userID: UserID) -> ChallengeStanding? {
        standings.first { $0.userID == userID }
    }

    public var isComplete: Bool {
        fraction >= 1
    }
}

/// Turns participants and their progress entries into totals, ratios and rankings.
///
/// Scoring, in full (also in docs/CHALLENGES.md):
/// - **Counted entries**: on a goal the person brought, inside the challenge window and after they
///   joined, not in the future, positive, and accepted by the challenge's evidence rule.
/// - **Duration / count / sessions**: a person's contribution is the sum of counted amounts
///   (seconds, units, or one per entry).
/// - **Commitment**: `completed scheduled units / planned scheduled units` across their frozen
///   commitments. A unit is one day (daily goals), one week (weekly goals) or the whole target
///   (one-off goals). Each unit earns `min(1, amount / frozen target)`, so over-delivering in one
///   period never makes up for another or scores above 1. Each week, `restDaysPerWeek` daily units
///   are dropped from the plan, lowest first. An unfinished current period is not planned yet: it
///   starts counting once it is met or once it is over.
/// - **Rest days** scale with how much of a week lies inside the window: `restDaysPerWeek × days / 7`,
///   rounded down. A unit is "over" when its part inside the window is over.
/// - **Ranking score**: competitive challenges cap the contribution at `target`; commitment ratios
///   are already capped at 1. Ties share a rank.
public struct ChallengeEngine: Sendable {
    public var calendar: Calendar

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    public struct Input: Sendable {
        public let participant: ChallengeParticipant
        public let entries: [ProgressEntry]

        public init(participant: ChallengeParticipant, entries: [ProgressEntry]) {
            self.participant = participant
            self.entries = entries
        }
    }

    public static let milestoneFractions: [Double] = [0.25, 0.5, 0.75, 1]

    // MARK: Counted entries

    func window(for challenge: Challenge, participant: ChallengeParticipant, now: Date) -> DateInterval? {
        let start = max(challenge.startDate, calendar.startOfDay(for: participant.joinedAt))
        let end = min(challenge.endDate, now)
        return end > start ? DateInterval(start: start, end: end) : nil
    }

    func countedEntries(_ input: Input, challenge: Challenge, now: Date) -> [ProgressEntry] {
        guard let window = window(for: challenge, participant: input.participant, now: now) else { return [] }
        let goals = Set(input.participant.commitments.map(\.goalID))
        return input.entries.filter { entry in
            goals.contains(entry.goalID) && entry.value > 0 && entry.recordedAt >= window.start && entry.recordedAt < window.end
                && entry.recordedAt <= now && challenge.evidenceRule.accepts(entry)
        }
    }

    private func amount(_ entry: ProgressEntry, measure: ChallengeMeasure) -> Double {
        switch measure {
        case .duration, .count: entry.value
        case .sessions: 1
        case .commitment: 0
        }
    }

    // MARK: Commitment ratio

    public struct Ratio: Sendable, Hashable {
        public let completed: Double
        public let planned: Double
        public var value: Double? {
            planned > 0 ? min(1, completed / planned) : nil
        }
    }

    /// The normalized completion of frozen commitments over `window`. See the type's documentation.
    public func commitmentRatio(
        commitments: [ChallengeCommitment],
        entries: [ProgressEntry],
        window: DateInterval,
        restDaysPerWeek: Int,
        now: Date
    ) -> Ratio {
        var completed = 0.0
        var planned = 0.0
        let end = min(window.end, now)
        guard end > window.start else { return Ratio(completed: 0, planned: 0) }
        for commitment in commitments where commitment.targetValue > 0 {
            let own = entries.filter { $0.goalID == commitment.goalID && $0.recordedAt >= window.start && $0.recordedAt < end }
            func credit(_ interval: DateInterval) -> Double {
                let sum = own.filter { $0.recordedAt >= interval.start && $0.recordedAt < interval.end }.reduce(0) { $0 + $1.value }
                return min(1, sum / commitment.targetValue)
            }
            switch commitment.cadence {
            case .daily:
                var weeks: [Date: (credits: [Double], daysInWindow: Int)] = [:]
                var day = calendar.startOfDay(for: window.start)
                while day < window.end {
                    guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                    let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
                    weeks[week, default: ([], 0)].daysInWindow += 1
                    if day < end {
                        // A unit is over when its part inside the window is over, so the last (possibly
                        // partial) day of a challenge still counts once the challenge has ended.
                        let unitEnd = min(next, window.end)
                        let value = credit(DateInterval(start: max(day, window.start), end: unitEnd))
                        // Today only joins the plan once it's met; it is never held against anyone.
                        if unitEnd <= end || value >= 1 {
                            weeks[week, default: ([], 0)].credits.append(value)
                        }
                    }
                    day = next
                }
                for week in weeks.values {
                    // Rest days scale with how much of the week is inside the window: a full week gets
                    // them all, a one-day stub gets none (so a met day is never thrown away).
                    let allowance = max(0, restDaysPerWeek) * week.daysInWindow / 7
                    let required = max(0, min(week.credits.count, week.daysInWindow - allowance))
                    planned += Double(required)
                    completed += week.credits.sorted(by: >).prefix(required).reduce(0, +)
                }
            case .weekly:
                var week = calendar.dateInterval(of: .weekOfYear, for: window.start)
                while let interval = week, interval.start < end {
                    let unitEnd = min(interval.end, window.end)
                    let value = credit(DateInterval(start: max(interval.start, window.start), end: unitEnd))
                    if unitEnd <= end || value >= 1 {
                        planned += 1
                        completed += value
                    }
                    week = calendar.dateInterval(of: .weekOfYear, for: interval.end)
                }
            case .monthly:
                // The same rule as a week, one calendar month at a time.
                var month = calendar.dateInterval(of: .month, for: window.start)
                while let interval = month, interval.start < end {
                    let unitEnd = min(interval.end, window.end)
                    let value = credit(DateInterval(start: max(interval.start, window.start), end: unitEnd))
                    if unitEnd <= end || value >= 1 {
                        planned += 1
                        completed += value
                    }
                    month = calendar.dateInterval(of: .month, for: interval.end)
                }
            case .total:
                planned += 1
                completed += credit(DateInterval(start: window.start, end: window.end))
            }
        }
        return Ratio(completed: completed, planned: planned)
    }

    // MARK: Ranking

    /// Standard competition ranking (1, 1, 3), highest score first. Order within a tie is by user id
    /// so the result is the same every time.
    public static func rank(_ scores: [(userID: UserID, score: Double)]) -> [(userID: UserID, score: Double, rank: Int)] {
        /// Scores are compared after rounding to six decimal places. One key for both ordering and
        /// ties keeps the comparison consistent: "close enough" pairwise checks are not transitive.
        func key(_ score: Double) -> Int64 {
            Int64((score * 1_000_000).rounded())
        }
        let sorted = scores.sorted { lhs, rhs in
            key(lhs.score) != key(rhs.score) ? key(lhs.score) > key(rhs.score) : lhs.userID.description < rhs.userID.description
        }
        var result: [(userID: UserID, score: Double, rank: Int)] = []
        for (index, item) in sorted.enumerated() {
            let rank = index > 0 && key(result[index - 1].score) == key(item.score) ? result[index - 1].rank : index + 1
            result.append((item.userID, item.score, rank))
        }
        return result
    }

    // MARK: Progress

    public func progress(for challenge: Challenge, inputs: [Input], circle: Circle?, now: Date) -> ChallengeProgress {
        let ranked = ChallengePolicy.showsLeaderboard(challenge, circle: circle)
        // Checked again here, at scoring time, whatever was true when people joined: a sensitive goal
        // never feeds a board, and where sensitive goals take part nobody's individual activity is shown.
        // The sharing rules are applied here too, once, for every kind of challenge: a together
        // challenge builds a shared total, the others set people side by side or against each other.
        let use: ShareUse = challenge.kind == .collective ? .sharedTotal : .individualRanking
        let inputs = inputs.map { input -> Input in
            var participant = input.participant
            participant.commitments.removeAll { !SharingPolicy.mayContribute($0, to: use) }
            if ranked {
                participant.commitments.removeAll { $0.category.isSensitiveByDefault }
            }
            return Input(participant: participant, entries: input.entries)
        }
        let showsIndividuals = !challenge.touchesSensitiveGoals
            && !(circle?.focusCategories.contains(where: \.isSensitiveByDefault) ?? false)
            && !inputs.contains { $0.participant.commitments.contains { $0.category.isSensitiveByDefault } }
        var contributions: [(userID: UserID, contribution: Double, score: Double?)] = []
        var timeline: [(date: Date, userID: UserID, amount: Double)] = []

        for input in inputs {
            let userID = input.participant.userID
            if challenge.measure.isCommitment {
                let ratio = window(for: challenge, participant: input.participant, now: now).map {
                    commitmentRatio(
                        commitments: input.participant.commitments,
                        entries: input.entries.filter { challenge.evidenceRule.accepts($0) && $0.value > 0 && $0.recordedAt <= now },
                        window: DateInterval(start: $0.start, end: challenge.endDate),
                        restDaysPerWeek: challenge.restDaysPerWeek,
                        now: now
                    )
                }
                contributions.append((userID, ratio?.value ?? 0, ratio?.value))
            } else {
                let counted = countedEntries(input, challenge: challenge, now: now)
                let sum = counted.reduce(0) { $0 + amount($1, measure: challenge.measure) }
                timeline += counted.map { ($0.recordedAt, userID, amount($0, measure: challenge.measure)) }
                let capped = challenge.kind == .competitive && challenge.target > 0 ? min(sum, challenge.target) : sum
                contributions.append((userID, sum, sum > 0 ? capped : nil))
            }
        }

        let ranks = ranked
            ?
            Dictionary(Self.rank(contributions.compactMap { item in
                item.score.map { (item.userID, $0) }
            }).map { ($0.userID, $0.rank) }) { first, _ in first }
            : [:]
        let standings = contributions.map {
            ChallengeStanding(userID: $0.userID, contribution: $0.contribution, score: $0.score ?? 0, rank: ranks[$0.userID])
        }
        .sorted { lhs, rhs in
            switch (lhs.rank, rhs.rank) {
            case let (l?, r?):
                // Inside a tie the order is by id, never by the uncapped amount: a shared rank must
                // not hide a second ranking underneath it.
                l != r ? l < r : lhs.userID.description < rhs.userID.description
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil):
                lhs.contribution != rhs.contribution ? lhs.contribution > rhs.contribution : lhs.userID.description < rhs.userID.description
            }
        }

        let total: Double
        let fraction: Double
        if challenge.measure.isCommitment || challenge.kind == .parallel && challenge.target <= 0 {
            let values = challenge.measure.isCommitment ? contributions.compactMap(\.score) : []
            total = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
            fraction = min(1, total)
        } else {
            total = contributions.reduce(0) { $0 + $1.contribution }
            fraction = challenge.target > 0 ? min(1, total / challenge.target) : 0
        }

        // Milestones: for summed measures we know exactly when the shared total crossed each mark.
        var milestones: [ChallengeMilestone] = []
        var milestoneActivity: [ChallengeActivity] = []
        if !challenge.measure.isCommitment, challenge.kind == .collective, challenge.target > 0 {
            var running = 0.0
            var reached: [Double: Date] = [:]
            for event in timeline.sorted(by: { ($0.date, $0.userID.description) < ($1.date, $1.userID.description) }) {
                running += event.amount
                for mark in Self.milestoneFractions where reached[mark] == nil && running >= mark * challenge.target {
                    reached[mark] = event.date
                }
            }
            milestones = Self.milestoneFractions.map { ChallengeMilestone(fraction: $0, reachedAt: reached[$0]) }
            milestoneActivity = reached.map { ChallengeActivity(kind: .milestone(fraction: $0.key), date: $0.value) }
        } else {
            milestones = Self.milestoneFractions.map { ChallengeMilestone(fraction: $0, reachedAt: fraction >= $0 ? now : nil) }
        }

        var activity = inputs
            .map { ChallengeActivity(kind: .joined($0.participant.userID), date: $0.participant.joinedAt) } + milestoneActivity
        var perDay: [String: (UserID, Date, Double)] = [:]
        for event in timeline {
            let day = calendar.startOfDay(for: event.date)
            let key = "\(event.userID)|\(day.timeIntervalSince1970)"
            perDay[key] = (event.userID, max(perDay[key]?.1 ?? event.date, event.date), (perDay[key]?.2 ?? 0) + event.amount)
        }
        if showsIndividuals {
            activity += perDay.values.map { ChallengeActivity(kind: .contributed($0.0, amount: $0.2), date: $0.1) }
        }
        activity.sort { ($0.date, $0.id) > ($1.date, $1.id) }

        return ChallengeProgress(
            challengeID: challenge.id,
            participantCount: inputs.count,
            total: total,
            fraction: fraction,
            standings: standings,
            milestones: milestones,
            activity: Array(activity.prefix(30)),
            isRanked: ranked,
            showsIndividuals: showsIndividuals
        )
    }

    // MARK: Circle boards

    /// Weekly or monthly circle ranking: each member's commitment ratio over the period, using the
    /// non-sensitive goals they share with the circle. Members with nothing countable are left out.
    public func circleRanking(
        members: [(userID: UserID, goals: [Goal], entries: [ProgressEntry])],
        period: DateInterval,
        restDaysPerWeek: Int = 1,
        now: Date
    ) -> [LeaderboardSnapshot.Row] {
        let scores: [(userID: UserID, score: Double)] = members.compactMap { member in
            let commitments = member.goals
                .filter { !$0.category.isSensitiveByDefault && !$0.isArchived && SharingPolicy.mayContribute($0, to: .individualRanking) }
                .map(ChallengeCommitment.init(goal:))
            let start = max(period.start, member.goals.map(\.startDate).min() ?? period.start)
            guard !commitments.isEmpty, period.end > start else { return nil }
            let ratio = commitmentRatio(
                commitments: commitments,
                entries: member.entries.filter { $0.value > 0 },
                window: DateInterval(start: start, end: period.end),
                restDaysPerWeek: restDaysPerWeek,
                now: now
            )
            return ratio.value.map { (member.userID, $0) }
        }
        return Self.rank(scores).map { LeaderboardSnapshot.Row(userID: $0.userID, rank: $0.rank, score: $0.score) }
    }
}
