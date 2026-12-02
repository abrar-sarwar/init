import Foundation

/// What the evaluator reads: per-member, per-commitment days that have already been derived (a kept day is a
/// `Set<LocalDay>`), in each member's own calendar. No clock, no zone, no repository: the same input always gives
/// the same answer (migration 0023's `evaluate_circle_achievements` is the same arithmetic over SQL tables).
public struct CircleAchievementInput: Sendable, Hashable {
    public struct Commitment: Sendable, Hashable {
        public let id: GroupCommitmentID
        public let mode: CommitmentMode
        public let startDay: LocalDay
        public let endDay: LocalDay
        public let createdAt: Date
        /// Together only: the day the shared target was reached (the server's `completed_at`). `nil` while it is open.
        public let completedOn: LocalDay?
        /// A WEEKLY Together commitment only: the shared target for each week. `nil` for every other commitment.
        public let weeklyTarget: Double?
        /// A weekly Together commitment: what the group added in each week, keyed by the week's Monday (the server's
        /// `commitment_total_for(commitment, week, ...)`).
        public let weeklyTotals: [LocalDay: Double]

        public init(
            id: GroupCommitmentID,
            mode: CommitmentMode,
            startDay: LocalDay,
            endDay: LocalDay,
            createdAt: Date,
            completedOn: LocalDay? = nil,
            weeklyTarget: Double? = nil,
            weeklyTotals: [LocalDay: Double] = [:]
        ) {
            self.id = id
            self.mode = mode
            self.startDay = startDay
            self.endDay = endDay
            self.createdAt = createdAt
            self.completedOn = completedOn
            self.weeklyTarget = weeklyTarget
            self.weeklyTotals = weeklyTotals
        }
    }

    public struct MemberDays: Sendable, Hashable {
        public let commitmentID: GroupCommitmentID
        public let userID: UserID
        /// The member's own calendar day they joined on.
        public let joinedDay: LocalDay
        /// The member's day of leaving or removal; days from it on are not theirs.
        public let exitDay: LocalDay?
        /// Rest days that count (already limited to the commitment's days per week).
        public let restDays: Set<LocalDay>
        public let pauses: [DaySpan]
        /// Days the member kept (done, or at or over their daily target).
        public let keptDays: Set<LocalDay>

        public init(
            commitmentID: GroupCommitmentID,
            userID: UserID,
            joinedDay: LocalDay,
            exitDay: LocalDay? = nil,
            restDays: Set<LocalDay> = [],
            pauses: [DaySpan] = [],
            keptDays: Set<LocalDay>
        ) {
            self.commitmentID = commitmentID
            self.userID = userID
            self.joinedDay = joinedDay
            self.exitDay = exitDay
            self.restDays = restDays
            self.pauses = pauses
            self.keptDays = keptDays
        }
    }

    public let circleID: CircleID
    public let commitments: [Commitment]
    public let members: [MemberDays]
    /// The last day that is over everywhere (UTC-12 has passed it). Nothing later is judged.
    public let closedThrough: LocalDay

    public init(circleID: CircleID, commitments: [Commitment], members: [MemberDays], closedThrough: LocalDay) {
        self.circleID = circleID
        self.commitments = commitments
        self.members = members
        self.closedThrough = closedThrough
    }
}

public extension CircleAchievementInput {
    /// The last day over in every zone at `now` (the day before UTC-12's today).
    static func closedThrough(now: Date) -> LocalDay {
        MemberCalendar.localDay(of: now, timeZoneID: "Etc/GMT+12").adding(days: -1)
    }

    /// Derives the input from the commitments' own types. Blocked people (`hidden`) and deleted accounts are
    /// left out entirely, whatever they did. Contributions are filtered by `CommitmentEngine.countable`, so late,
    /// out-of-window and after-exit contributions never count here either.
    static func derive(
        circleID: CircleID,
        snapshots: [CommitmentSnapshot],
        hidden: Set<UserID>,
        now: Date
    ) -> CircleAchievementInput {
        var commitments: [Commitment] = []
        var members: [MemberDays] = []
        for snapshot in snapshots where snapshot.commitment.circleID == circleID {
            let commitment = snapshot.commitment
            let people = snapshot.participations.filter {
                $0.commitmentID == commitment.id && $0.hasCounted && !$0.accountDeleted && !hidden.contains($0.userID)
            }
            let byUser = Dictionary(people.map { ($0.userID, $0) }, uniquingKeysWith: { first, _ in first })
            let counted = CommitmentEngine.countable(snapshot.contributions, commitment: commitment, participations: byUser, now: now)
            let weekly = commitment.mode == .together && commitment.targetPeriod == .weekly
            commitments.append(Commitment(
                id: commitment.id,
                mode: commitment.mode,
                startDay: commitment.startDay,
                endDay: commitment.endDay,
                createdAt: commitment.createdAt,
                completedOn: commitment.completedAt.map { MemberCalendar.localDay(of: $0, timeZoneID: "UTC") },
                weeklyTarget: weekly ? commitment.sharedTarget : nil,
                weeklyTotals: weekly ? weeklyTotals(counted, byUser: byUser, commitment: commitment) : [:]
            ))
            for person in people {
                let own = counted.filter { $0.userID == person.userID }
                let kept = Set(own.filter { CommitmentEngine.isKept($0, participation: person, commitment: commitment) }.map(\.day))
                members.append(MemberDays(
                    commitmentID: commitment.id,
                    userID: person.userID,
                    joinedDay: MemberCalendar.localDay(of: person.joinedAt, timeZoneID: person.timeZoneID),
                    exitDay: person.exitDay,
                    restDays: CommitmentEngine.effectiveRestDays(person, limit: commitment.restDaysPerWeek),
                    pauses: person.pauses,
                    keptDays: kept
                ))
            }
        }
        return CircleAchievementInput(
            circleID: circleID,
            commitments: commitments,
            members: members,
            closedThrough: closedThrough(now: now)
        )
    }

    /// A weekly Together commitment's group total for each week (keyed by Monday): kept days for a personal-only
    /// metric, amounts otherwise. The same sum the server's `commitment_total_for(commitment, week, true)` makes.
    private static func weeklyTotals(
        _ counted: [CommitmentContribution],
        byUser: [UserID: CommitmentParticipation],
        commitment: GroupCommitment
    ) -> [LocalDay: Double] {
        var totals: [LocalDay: Double] = [:]
        let isPersonal = commitment.metric.sharing == .personalOnly
        for contribution in counted {
            guard let person = byUser[contribution.userID] else { continue }
            let weight = isPersonal
                ? (CommitmentEngine.isKept(contribution, participation: person, commitment: commitment) ? 1.0 : 0.0)
                : contribution.value
            totals[contribution.day.weekStart, default: 0] += weight
        }
        return totals
    }
}

/// What an unlock is based on: counts only. No user id, no amount, no health value, no name.
public struct CircleAchievementEvidence: Sendable, Codable, Hashable {
    public let memberCount: Int
    public let daySpan: Int
    public let version: Int

    public init(memberCount: Int, daySpan: Int, version: Int) {
        self.memberCount = memberCount
        self.daySpan = daySpan
        self.version = version
    }
}

public struct CircleAchievementResult: Sendable, Hashable, Identifiable {
    public let id: AchievementID
    /// The circle day the rule was first satisfied on. `nil` while not unlocked.
    public let unlockedOn: LocalDay?
    /// 0...target, toward this achievement. Never goes down.
    public let progress: Int
    public let target: Int
    public let evidence: CircleAchievementEvidence?
    /// The commitment an unlock is about (only "First one together").
    public let commitmentID: GroupCommitmentID?

    public var isUnlocked: Bool {
        unlockedOn != nil
    }
}

/// The circle rules as a pure function. Deterministic and idempotent: evaluating the same input twice, or after
/// more days were added, never loses an unlock and never moves it earlier than the day it was first met.
///
/// Counting rules (each is pinned at its n-1 / n boundary in `CircleAchievementEvaluatorTests`):
/// - **Countable day** of a commitment: inside its dates, over everywhere (`closedThrough`), and starting at least
///   24 hours after the commitment was created (measured from UTC+14, the earliest zone).
/// - **A member's days** run from their own joining day up to, not including, the day they left or were removed.
///   Nobody is ever ignored for how large a day was: the server clamps a day to its ceiling and counts it (0028).
/// - **Member-day** states: kept (done, or at or over their target; a kept rest day still counts as kept),
///   missed (expected and not kept), neutral (present on a rest day or in a pause). Neutral is never a miss.
/// - **Qualifying member**: kept a commitment on 3 or more distinct countable days. **Qualifying commitment**: 2 or
///   more qualifying members. Commitments that do not qualify count for nothing (a person alone with their own
///   commitment, however many days, unlocks nothing).
/// - **Real members** of a circle: the distinct qualifying members of its qualifying commitments (in the modes the
///   rule reads). Each definition needs `minimumMembers` of them.
/// - **Steady**: kept * 5 >= expected * 3, over the people expected (kept or missed), when at least 2 were expected.
public enum CircleAchievementEvaluator {
    private struct PersonDay: Hashable {
        let user: UserID
        let day: LocalDay
    }

    private struct CommitmentDay {
        let kept: Bool
        let expected: Bool
    }

    /// Where and when a rule was first satisfied, with the counts the evidence keeps.
    private struct Unlocked {
        let day: LocalDay
        let commitmentID: GroupCommitmentID?
        let members: Int
        let span: Int
    }

    private struct Prepared {
        let commitment: CircleAchievementInput.Commitment
        /// member -> day -> state, countable days only, for members who are not ignored.
        let days: [UserID: [LocalDay: CommitmentDay]]
        let qualifyingMembers: Set<UserID>
        /// Mondays of the weeks in which at least one member was expected on some day (not wholly rest days or pauses).
        let expectedWeeks: Set<LocalDay>
        var qualifies: Bool {
            qualifyingMembers.count >= CircleAchievementThresholds.minimumMembersPerCommitment
        }
    }

    private static let earliestZone = "Etc/GMT-14"

    public static func evaluate(_ input: CircleAchievementInput) -> [CircleAchievementResult] {
        let prepared = input.commitments.map { prepare($0, input: input) }
        let qualifying = prepared.filter(\.qualifies)
        // Day rules read Together and Side by side only: ranking is not "doing it together".
        let daily = qualifying.filter { $0.commitment.mode != .competitive }
        let dailyMembers = Set(daily.flatMap(\.qualifyingMembers))

        let grid = circleGrid(daily)
        let steady = steadyRun(grid: grid, closedThrough: input.closedThrough)
        let cumulative = cumulativeKept(grid)
        let rhythm = foundRhythm(grid: grid, closedThrough: input.closedThrough)
        let everyone = everyoneDay(daily)
        let first = firstCommitment(qualifying, closedThrough: input.closedThrough)

        return CircleAchievementCatalog.definitions.map { definition in
            result(
                definition, dailyMembers: dailyMembers, first: first, everyone: everyone, steady: steady,
                cumulative: cumulative, rhythm: rhythm, grid: grid
            )
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func result(
        _ definition: CircleAchievementDefinition,
        dailyMembers: Set<UserID>,
        first: Unlocked?,
        everyone: Unlocked?,
        steady: (best: Int, reached: [Int: LocalDay]),
        cumulative: [Int: LocalDay],
        rhythm: LocalDay?,
        grid: [LocalDay: DayTally]
    ) -> CircleAchievementResult {
        let enough = dailyMembers.count >= definition.minimumMembers
        var day: LocalDay?
        var progress = 0
        var commitmentID: GroupCommitmentID?
        var members = dailyMembers.count
        var span = 1
        switch definition.rule {
        case .firstCommitmentCompleted:
            if let first {
                day = first.day
                commitmentID = first.commitmentID
                members = first.members
                span = first.span
            }
        case .everyoneKeptADay:
            if enough, let everyone {
                day = everyone.day
                members = everyone.members
                span = everyone.span
            }
        case .steadyRun:
            progress = enough ? min(steady.best, definition.target) : 0
            if enough {
                day = steady.reached[definition.target]
            }
            span = definition.target
        case .keptMemberDays:
            let total = grid.values.reduce(0) { $0 + $1.kept }
            progress = enough ? min(total, definition.target) : 0
            if enough {
                day = cumulative[definition.target]
            }
            span = grid.count
        case .foundRhythmAgain:
            if enough {
                day = rhythm
            }
        }
        if day != nil {
            progress = definition.target
        }
        return CircleAchievementResult(
            id: definition.id,
            unlockedOn: day,
            progress: progress,
            target: definition.target,
            evidence: day.map { _ in CircleAchievementEvidence(memberCount: members, daySpan: max(span, 1), version: definition.version) },
            commitmentID: commitmentID
        )
    }

    // MARK: Preparing a commitment

    private static func prepare(_ commitment: CircleAchievementInput.Commitment, input: CircleAchievementInput) -> Prepared {
        let leadSeconds = TimeInterval(CircleAchievementThresholds.creationLeadHours) * 3600
        let firstAllowed = commitment.createdAt.addingTimeInterval(leadSeconds)
        var days: [UserID: [LocalDay: CommitmentDay]] = [:]
        var qualifying: Set<UserID> = []
        var expectedWeeks: Set<LocalDay> = []
        for member in input.members where member.commitmentID == commitment.id {
            var last = min(commitment.endDay, input.closedThrough)
            if let exit = member.exitDay {
                last = min(last, exit.adding(days: -1))
            }
            let first = max(commitment.startDay, member.joinedDay)
            var own: [LocalDay: CommitmentDay] = [:]
            var keptCount = 0
            if first <= last {
                for ordinal in first.ordinal ... last.ordinal {
                    let day = LocalDay(ordinal: ordinal)
                    guard MemberCalendar.startOfDay(day, timeZoneID: earliestZone) >= firstAllowed else { continue }
                    let kept = member.keptDays.contains(day)
                    let neutral = member.restDays.contains(day) || member.pauses.contains { $0.contains(day) }
                    own[day] = CommitmentDay(kept: kept, expected: !neutral)
                    keptCount += kept ? 1 : 0
                }
            }
            days[member.userID] = own
            for (day, state) in own where state.expected {
                expectedWeeks.insert(day.weekStart)
            }
            if keptCount >= CircleAchievementThresholds.minimumKeptDaysPerMember {
                qualifying.insert(member.userID)
            }
        }
        return Prepared(commitment: commitment, days: days, qualifyingMembers: qualifying, expectedWeeks: expectedWeeks)
    }

    // MARK: (a) First group commitment completed

    private static func firstCommitment(
        _ commitments: [Prepared],
        closedThrough: LocalDay
    ) -> Unlocked? {
        var best: Unlocked?
        for item in commitments {
            let commitment = item.commitment
            let done: LocalDay?
            switch commitment.mode {
            case .together:
                if let completedOn = commitment.completedOn {
                    done = completedOn
                } else if let target = commitment.weeklyTarget,
                          CommitmentEngine.weeklyTogetherCompleted(
                              startDay: commitment.startDay, endDay: commitment.endDay, weeklyTarget: target,
                              weeklyTotals: commitment.weeklyTotals, expectedWeeks: item.expectedWeeks, closedThrough: closedThrough
                          ) {
                    // A weekly target completes once every judged full week met it: on the commitment's last day.
                    done = commitment.endDay
                } else {
                    done = nil
                }
            case .sideBySide, .competitive:
                // The window ended and the group was steady across it.
                guard commitment.endDay <= closedThrough else { continue }
                var kept = 0
                var participating = 0
                for states in item.days.values {
                    for state in states.values where state.kept || state.expected {
                        participating += 1
                        kept += state.kept ? 1 : 0
                    }
                }
                done = CircleAchievementThresholds.isSteady(kept: kept, expected: participating) ? commitment.endDay : nil
            }
            guard let done else { continue }
            let candidate = Unlocked(
                day: done,
                commitmentID: commitment.id,
                members: item.qualifyingMembers.count,
                span: max(done.days(since: commitment.startDay) + 1, 1)
            )
            if let current = best, (candidate.day, commitment.id.description) >= (current.day, current.commitmentID?.description ?? "") {
                continue
            }
            best = candidate
        }
        return best
    }

    // MARK: (b) Everyone completes their daily goal

    /// A day on which every member expected in a commitment kept it, with at least three expected. The earliest wins.
    private static func everyoneDay(_ commitments: [Prepared]) -> Unlocked? {
        var best: Unlocked?
        var bestCommitment = ""
        for item in commitments {
            var byDay: [LocalDay: (expected: Int, kept: Int)] = [:]
            for states in item.days.values {
                for (day, state) in states where state.expected {
                    var tally = byDay[day] ?? (0, 0)
                    tally.expected += 1
                    tally.kept += state.kept ? 1 : 0
                    byDay[day] = tally
                }
            }
            for (day, tally) in byDay
                where tally.expected >= CircleAchievementThresholds.minimumMembersForBigRules && tally.kept == tally.expected {
                // The earliest day wins; a tie goes to the smallest commitment id (the SQL's `order by day, challenge_id`).
                if let current = best, (day, item.commitment.id.description) >= (current.day, bestCommitment) {
                    continue
                }
                bestCommitment = item.commitment.id.description
                best = Unlocked(
                    day: day,
                    commitmentID: nil,
                    members: tally.expected,
                    span: max(day.days(since: item.commitment.startDay) + 1, 1)
                )
            }
        }
        return best
    }

    // MARK: Circle days

    struct DayTally {
        /// People present in some counted commitment that day.
        var present = 0
        /// People expected (kept or missed) in some commitment.
        var participating = 0
        var kept = 0
    }

    /// One tally per circle day, merging a person's commitments (kept in any is kept; a day off in one and expected in
    /// another is expected).
    private static func circleGrid(_ commitments: [Prepared]) -> [LocalDay: DayTally] {
        var perPerson: [PersonDay: (kept: Bool, expected: Bool)] = [:]
        for item in commitments {
            for (user, states) in item.days {
                for (day, state) in states {
                    let key = PersonDay(user: user, day: day)
                    let old = perPerson[key] ?? (false, false)
                    perPerson[key] = (old.kept || state.kept, old.expected || state.expected || state.kept)
                }
            }
        }
        var grid: [LocalDay: DayTally] = [:]
        for (key, state) in perPerson {
            var tally = grid[key.day] ?? DayTally()
            tally.present += 1
            tally.participating += state.expected ? 1 : 0
            tally.kept += state.kept ? 1 : 0
            grid[key.day] = tally
        }
        return grid
    }

    private enum DayKind {
        /// Fewer than two people present: not a circle day at all, and it ends a run quietly.
        case idle
        /// Present people are resting or paused (fewer than two expected): neither counts nor breaks.
        case neutral
        case steady
        case broken
    }

    private static func kind(_ tally: DayTally?) -> DayKind {
        guard let tally, tally.present >= 2 else { return .idle }
        guard tally.participating >= 2 else { return .neutral }
        return CircleAchievementThresholds.isSteady(kept: tally.kept, expected: tally.participating) ? .steady : .broken
    }

    // MARK: (c, d) Steady runs

    /// The best run of steady days so far and the day it first reached each length. Neutral days are skipped;
    /// an idle or broken day starts again from zero (silently: nothing is said about it).
    private static func steadyRun(grid: [LocalDay: DayTally], closedThrough: LocalDay) -> (best: Int, reached: [Int: LocalDay]) {
        guard let first = grid.keys.min() else { return (0, [:]) }
        var run = 0
        var best = 0
        var reached: [Int: LocalDay] = [:]
        guard first <= closedThrough else { return (0, [:]) }
        for ordinal in first.ordinal ... closedThrough.ordinal {
            let day = LocalDay(ordinal: ordinal)
            switch kind(grid[day]) {
            case .steady:
                run += 1
                best = max(best, run)
                if reached[run] == nil {
                    reached[run] = day
                }
            case .neutral:
                break
            case .idle, .broken:
                run = 0
            }
        }
        return (best, reached)
    }

    // MARK: (e) Collective milestones

    /// The day each running total of kept member-days was first reached.
    private static func cumulativeKept(_ grid: [LocalDay: DayTally]) -> [Int: LocalDay] {
        var reached: [Int: LocalDay] = [:]
        var total = 0
        let targets = CircleAchievementCatalog.definitions.filter { $0.rule == .keptMemberDays }.map(\.target)
        for day in grid.keys.sorted() {
            total += grid[day]?.kept ?? 0
            for target in targets where total >= target && reached[target] == nil {
                reached[target] = day
            }
        }
        return reached
    }

    // MARK: (f) Group comeback

    /// After five or more days with nothing kept by anyone (and something kept before), the first kept day starts a
    /// three-day window; the first day in it that at least half of the present members kept (and at least two) is the
    /// unlock. The circle is only ever told it found its rhythm again.
    private static func foundRhythm(grid: [LocalDay: DayTally], closedThrough: LocalDay) -> LocalDay? {
        guard let first = grid.filter({ $0.value.kept > 0 }).keys.min(), first <= closedThrough else { return nil }
        var quiet = 0
        var windowStart: LocalDay?
        for ordinal in first.ordinal ... closedThrough.ordinal {
            let day = LocalDay(ordinal: ordinal)
            let tally = grid[day]
            if (tally?.kept ?? 0) == 0 {
                quiet += 1
                continue
            }
            if quiet >= CircleAchievementThresholds.quietGapDays {
                windowStart = day
            }
            quiet = 0
            if let start = windowStart {
                if day.days(since: start) < CircleAchievementThresholds.returnWindowDays {
                    if let tally, tally.kept >= 2, tally.kept * 2 >= tally.present {
                        return day
                    }
                } else {
                    windowStart = nil
                }
            }
        }
        // A window that is still open (quiet days follow it) can only be satisfied by the days already looked at.
        return nil
    }
}
