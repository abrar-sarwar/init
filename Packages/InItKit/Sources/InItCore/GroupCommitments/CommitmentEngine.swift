import Foundation

/// One line of "who is in this", as the viewer is allowed to see it.
public struct CommitmentMemberRow: Identifiable, Sendable, Hashable {
    /// `nil` when the member asked not to be shown by name: the row stays so totals add up.
    public let userID: UserID?
    public let displayName: String?
    public let isViewer: Bool
    public let state: ParticipationState
    /// Days they were expected to keep and did, up to yesterday in their own time zone.
    public let daysKept: Int
    public let daysExpected: Int
    /// Whether today (their today) is kept. `nil` when today isn't expected of them.
    public let keptToday: Bool?
    /// What they added. `nil` unless they chose to share amounts (a person always sees their own).
    public let amount: Double?
    public let anonymousIndex: Int?

    public var id: String {
        userID.map(\.description) ?? "anonymous-\(anonymousIndex ?? 0)"
    }

    public var consistency: Double? {
        daysExpected > 0 ? Double(daysKept) / Double(daysExpected) : nil
    }
}

public struct CommitmentRankRow: Identifiable, Sendable, Hashable {
    public let userID: UserID
    public let displayName: String?
    public let score: Double
    /// 1-based; equal scores share a rank.
    public let rank: Int

    public var id: UserID {
        userID
    }
}

/// Ranking, behind a type that only a checked metric can produce. There is no overload that takes a
/// raw metric, so weight loss, calorie restriction, sleep and personal-only numbers cannot reach it.
public enum CompetitiveRanking {
    public static func rank(_ metric: CompetitiveMetric, scores: [(userID: UserID, name: String?, score: Double)]) -> [CommitmentRankRow] {
        _ = metric
        let sorted = scores.sorted { ($0.score, $1.userID.description) > ($1.score, $0.userID.description) }
        var rows: [CommitmentRankRow] = []
        var rank = 0
        var previous: Double?
        for (index, item) in sorted.enumerated() {
            if previous == nil || abs(previous! - item.score) > 0.0001 {
                rank = index + 1
            }
            previous = item.score
            rows.append(CommitmentRankRow(userID: item.userID, displayName: item.name, score: item.score, rank: rank))
        }
        return rows
    }
}

public struct CommitmentProgress: Sendable, Hashable {
    public let commitmentID: GroupCommitmentID
    public let mode: CommitmentMode
    public let status: GroupCommitmentStatus
    /// Together only: what the group added in the current period. For a personal-only metric this is
    /// the number of days kept (`totalCountsKeptDays`), never a health value.
    public let total: Double?
    public let totalCountsKeptDays: Bool
    /// 0...1. Together: toward the shared target. Otherwise the group's consistency.
    public let fraction: Double
    /// Together: the target was met (overall: final, never reopens). Weekly targets report the current week.
    public let isComplete: Bool
    /// When the shared target was first reached, from the contributions themselves.
    public let completionInstant: Date?
    public let members: [CommitmentMemberRow]
    /// Share of expected member-days kept, up to yesterday. `nil` before anyone was expected to do anything.
    public let groupConsistency: Double?
    public let keptToday: Int
    public let expectedToday: Int
    /// Only in a competitive commitment on a rankable metric, among people who agreed to be ranked.
    public let ranking: [CommitmentRankRow]?
    /// 50, 75 and 100 as the group reaches them (Together only).
    public let milestones: [Int]

    public func row(for userID: UserID) -> CommitmentMemberRow? {
        members.first { $0.userID == userID }
    }

    public var todayFraction: Double? {
        expectedToday > 0 ? Double(keptToday) / Double(expectedToday) : nil
    }
}

/// The one place a commitment's numbers are worked out, for every mode. Pure.
public enum CommitmentEngine {
    public static let milestonePercents = [50, 75, 100]

    public struct Input: Sendable {
        public let commitment: GroupCommitment
        public let participations: [CommitmentParticipation]
        public let contributions: [CommitmentContribution]
        public let viewer: UserID
        /// Everyone hidden from the viewer, in both directions (`BlockBook.hidden(from:)`).
        public let hidden: Set<UserID>
        public let names: [UserID: String]
        public let now: Date
        /// The group's total for the current period as the server worked it out, when it did. A member who
        /// shares done-or-not only has their amounts withheld from the contributions the app receives, but
        /// they still count in this number. `nil` sums the contributions in hand.
        public let aggregateTotal: Double?

        public init(
            commitment: GroupCommitment,
            participations: [CommitmentParticipation],
            contributions: [CommitmentContribution],
            viewer: UserID,
            hidden: Set<UserID> = [],
            names: [UserID: String] = [:],
            now: Date,
            aggregateTotal: Double? = nil
        ) {
            self.commitment = commitment
            self.participations = participations
            self.contributions = contributions
            self.viewer = viewer
            self.hidden = hidden
            self.names = names
            self.now = now
            self.aggregateTotal = aggregateTotal
        }
    }

    /// The contributions that count, keyed by member. Everything the rules exclude is dropped here, once.
    public static func countable(
        _ contributions: [CommitmentContribution],
        commitment: GroupCommitment,
        participations: [UserID: CommitmentParticipation],
        now: Date
    ) -> [CommitmentContribution] {
        var latest: [String: CommitmentContribution] = [:]
        for c in contributions where c.commitmentID == commitment.id {
            guard let p = participations[c.userID], p.hasCounted, c.day >= commitment.startDay, c.day <= commitment.endDay,
                  c.day <= p.today(now: now) else { continue }
            // Late: after the end day finished everywhere, after an admin ended it, or after the target was met.
            guard c.recordedAt <= commitment.closeInstant else { continue }
            if let done = commitment.completedAt, c.recordedAt > done {
                continue
            }
            if let exit = p.exitDay, c.day > exit {
                continue
            }
            guard c.value.isFinite, c.value >= 0, c.value <= CommitmentContribution.maxValue else { continue }
            // The same member and day sent again replaces the earlier one.
            if let existing = latest[c.idempotencyKey], existing.recordedAt >= c.recordedAt {
                continue
            }
            latest[c.idempotencyKey] = c
        }
        return latest.values.sorted { ($0.recordedAt, $0.idempotencyKey) < ($1.recordedAt, $1.idempotencyKey) }
    }

    public static func isKept(_ c: CommitmentContribution, participation p: CommitmentParticipation, commitment: GroupCommitment) -> Bool {
        if c.completed {
            return true
        }
        guard commitment.metric.sharing != .personalOnly else { return false }
        let target = p.settings.individualDailyTarget ?? commitment.dailyTarget
        return c.value >= target
    }

    /// Days off that count: the first `restDaysPerWeek` in any week, so a stale or tampered set can't hide misses.
    static func effectiveRestDays(_ p: CommitmentParticipation, limit: Int) -> Set<LocalDay> {
        var perWeek: [LocalDay: [LocalDay]] = [:]
        for day in p.restDays.sorted() {
            perWeek[day.weekStart, default: []].append(day)
        }
        return Set(perWeek.values.flatMap { $0.prefix(limit) })
    }

    // MARK: Weekly Together completion

    /// The Monday of every FULL Monday-to-Sunday week inside `startDay ... endDay`. A partial first or last week is
    /// never in the list (so it is never judged).
    public static func fullWeekStarts(startDay: LocalDay, endDay: LocalDay) -> [LocalDay] {
        var week = startDay.weekdayIndex == 0 ? startDay : startDay.weekStart.adding(days: 7)
        var weeks: [LocalDay] = []
        while week.adding(days: 6) <= endDay {
            weeks.append(week)
            week = week.adding(days: 7)
        }
        return weeks
    }

    /// Whether a WEEKLY Together commitment has completed (the rule behind "First one together" for a weekly target;
    /// migration 0028's `weekly_together_complete` is the same arithmetic):
    /// - its end day is over everywhere (`endDay <= closedThrough`), and
    /// - every full week that someone was expected on (`expectedWeeks`: not wholly rest days or pauses) reached the
    ///   shared weekly target, and
    /// - at least one such week exists.
    /// A week nobody was expected on is neutral. A week that fell short only means "not completed yet": nothing here
    /// is ever a miss, the commitment keeps showing as ongoing, and nothing is stored (it never closes contributions).
    public static func weeklyTogetherCompleted(
        startDay: LocalDay,
        endDay: LocalDay,
        weeklyTarget: Double,
        weeklyTotals: [LocalDay: Double],
        expectedWeeks: Set<LocalDay>,
        closedThrough: LocalDay
    ) -> Bool {
        guard weeklyTarget > 0, endDay <= closedThrough else { return false }
        var judged = 0
        for week in fullWeekStarts(startDay: startDay, endDay: endDay) where expectedWeeks.contains(week) {
            judged += 1
            if (weeklyTotals[week] ?? 0) < weeklyTarget {
                return false
            }
        }
        return judged >= 1
    }

    public static func progress(_ input: Input) -> CommitmentProgress {
        let commitment = input.commitment
        let now = input.now
        let visible = input.participations.filter {
            $0.commitmentID == commitment.id && $0.hasCounted && !input.hidden.contains($0.userID)
        }
        let byUser = Dictionary(visible.map { ($0.userID, $0) }, uniquingKeysWith: { first, _ in first })
        let counted = countable(input.contributions, commitment: commitment, participations: byUser, now: now)
        let isPersonal = commitment.metric.sharing == .personalOnly

        let viewerZone = byUser[input.viewer]?.timeZoneID ?? "UTC"
        let viewerToday = MemberCalendar.localDay(of: now, timeZoneID: viewerZone)
        let periodStart = viewerToday.weekStart

        // Each member's days.
        var contributionsByUser: [UserID: [LocalDay: CommitmentContribution]] = [:]
        for c in counted {
            contributionsByUser[c.userID, default: [:]][c.day] = c
        }

        struct Tally {
            var kept = 0
            var expected = 0
            var keptToday: Bool?
        }
        var tallies: [UserID: Tally] = [:]
        var groupKept = 0
        var groupExpected = 0
        var keptTodayCount = 0
        var expectedTodayCount = 0
        for p in visible {
            let days = contributionsByUser[p.userID] ?? [:]
            let rest = effectiveRestDays(p, limit: commitment.restDaysPerWeek)
            let today = p.today(now: now)
            let joinedDay = MemberCalendar.localDay(of: p.joinedAt, timeZoneID: p.timeZoneID)
            let first = max(commitment.startDay, joinedDay)
            var last = min(commitment.endDay, today.adding(days: -1))
            if let exit = p.exitDay {
                last = min(last, exit.adding(days: -1))
            }
            var tally = Tally()
            if first <= last {
                for ordinal in first.ordinal ... last.ordinal {
                    let day = LocalDay(ordinal: ordinal)
                    if rest.contains(day) || p.pauses.contains(where: { $0.contains(day) }) {
                        continue
                    }
                    tally.expected += 1
                    if let c = days[day], isKept(c, participation: p, commitment: commitment) {
                        tally.kept += 1
                    }
                }
            }
            if p.state == .joined, today >= commitment.startDay, today <= commitment.endDay, today >= joinedDay,
               !rest.contains(today), commitment.status(now: now) != .ended {
                let kept = days[today].map { isKept($0, participation: p, commitment: commitment) } ?? false
                tally.keptToday = kept
                expectedTodayCount += 1
                keptTodayCount += kept ? 1 : 0
            }
            tallies[p.userID] = tally
            groupKept += tally.kept
            groupExpected += tally.expected
        }
        let consistency: Double? = groupExpected > 0 ? Double(groupKept) / Double(groupExpected) : nil

        // Together: a shared total.
        var total: Double?
        var fraction = consistency ?? 0
        var instant: Date?
        var isComplete = commitment.completedAt != nil
        var milestones: [Int] = []
        if commitment.mode == .together {
            func weight(_ c: CommitmentContribution) -> Double {
                guard let p = byUser[c.userID] else { return 0 }
                if isPersonal {
                    return isKept(c, participation: p, commitment: commitment) ? 1 : 0
                }
                return c.value
            }
            let inPeriod = commitment.targetPeriod == .weekly ? counted.filter { $0.day.weekStart == periodStart } : counted
            let sum = input.aggregateTotal.map { max(0, $0) } ?? inPeriod.reduce(0) { $0 + weight($1) }
            total = sum
            fraction = commitment.sharedTarget > 0 ? min(1, sum / commitment.sharedTarget) : 0
            if commitment.targetPeriod == .overall, input.aggregateTotal != nil {
                instant = commitment.completedAt ?? (sum >= commitment.sharedTarget ? now : nil)
                isComplete = commitment.completedAt != nil || instant != nil
            } else if commitment.targetPeriod == .overall {
                var running = 0.0
                for c in counted {
                    running += weight(c)
                    if running >= commitment.sharedTarget {
                        instant = c.recordedAt
                        break
                    }
                }
                isComplete = commitment.completedAt != nil || instant != nil
            } else {
                isComplete = fraction >= 1
            }
            if isComplete {
                fraction = 1
            }
            milestones = milestonePercents.filter { fraction * 100 >= Double($0) - 0.0001 }
        }

        // Rows.
        var rows: [CommitmentMemberRow] = []
        var anonymous = 0
        let ordered = visible.filter { $0.state != .invited }.sorted {
            let lhsActive = $0.state == .joined || $0.state == .paused
            let rhsActive = $1.state == .joined || $1.state == .paused
            if lhsActive != rhsActive {
                return lhsActive
            }
            return ($0.joinedAt, $0.userID.description) < ($1.joinedAt, $1.userID.description)
        }
        for p in ordered {
            let isViewer = p.userID == input.viewer
            let hidesIdentity = p.hidesName && !isViewer
            let tally = tallies[p.userID] ?? Tally()
            let sums = (contributionsByUser[p.userID] ?? [:]).values.reduce(0) { $0 + $1.value }
            let showsAmount = !isPersonal && (isViewer || (p.settings.sharing == .amount && !hidesIdentity))
            if hidesIdentity {
                anonymous += 1
            }
            rows.append(CommitmentMemberRow(
                userID: hidesIdentity ? nil : p.userID,
                displayName: hidesIdentity ? nil : input.names[p.userID],
                isViewer: isViewer,
                state: p.state,
                daysKept: tally.kept,
                daysExpected: tally.expected,
                keptToday: tally.keptToday,
                amount: showsAmount ? sums : nil,
                anonymousIndex: hidesIdentity ? anonymous : nil
            ))
        }

        // Ranking: a competitive commitment on a rankable metric, among people who agreed to it.
        var ranking: [CommitmentRankRow]?
        if let token = commitment.competitiveMetric {
            let scores: [(userID: UserID, name: String?, score: Double)] = visible.compactMap { p in
                guard p.settings.competitiveConsent, p.state == .joined || p.state == .paused, !p.hidesName || p.userID == input.viewer
                else { return nil }
                let score = (contributionsByUser[p.userID] ?? [:]).values.reduce(0) { $0 + $1.value }
                return (p.userID, input.names[p.userID], score)
            }
            ranking = CompetitiveRanking.rank(token, scores: scores)
        }

        return CommitmentProgress(
            commitmentID: commitment.id,
            mode: commitment.mode,
            status: isComplete && commitment.mode == .together && commitment.targetPeriod == .overall ? .completed : commitment
                .status(now: now),
            total: total,
            totalCountsKeptDays: isPersonal,
            fraction: fraction,
            isComplete: isComplete,
            completionInstant: instant,
            members: rows,
            groupConsistency: consistency,
            keptToday: keptTodayCount,
            expectedToday: expectedTodayCount,
            ranking: ranking,
            milestones: milestones
        )
    }
}
