import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Challenges and leaderboards")
struct ChallengeTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2 // Monday
        return calendar
    }()

    /// Monday 2026-06-01 00:00 UTC.
    private var monday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
    }

    private func day(_ offset: Int, hour: Double = 10) -> Date {
        monday.addingTimeInterval(Double(offset) * 86_400 + hour * 3600)
    }

    private var engine: ChallengeEngine {
        ChallengeEngine(calendar: calendar)
    }

    private let admin = UserID()
    private let ana = UserID(UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!)
    private let ben = UserID(UUID(uuidString: "BBBBBBBB-0000-4000-8000-000000000002")!)
    private let cy = UserID(UUID(uuidString: "CCCCCCCC-0000-4000-8000-000000000003")!)

    private func circle(_ categories: [GoalCategory] = [.education]) -> Circle {
        Circle(name: "Test circle", ownerID: admin, focusCategories: categories)
    }

    private func challenge(
        _ kind: ChallengeKind,
        _ measure: ChallengeMeasure,
        target: Double = 0,
        categories: [GoalCategory] = [],
        days: Int = 14,
        rest: Int = 1,
        evidence: ChallengeEvidenceRule = .any,
        leaderboard: Bool = false,
        limit: Int? = nil,
        circleID: CircleID? = CircleID()
    ) -> Challenge {
        Challenge(
            circleID: circleID, creatorID: admin, title: "Test", startDate: monday, endDate: day(days, hour: 0), kind: kind,
            measure: measure,
            target: target, categories: categories, evidenceRule: evidence, memberLimit: limit, leaderboardEnabled: leaderboard,
            restDaysPerWeek: rest, createdAt: monday.addingTimeInterval(-86_400)
        )
    }

    private func goal(
        _ owner: UserID,
        _ metric: GoalMetric = .duration,
        target: Double = 1800,
        cadence: GoalCadence = .daily,
        category: GoalCategory = .education
    ) -> Goal {
        Goal(
            ownerID: owner,
            title: "Goal",
            category: category,
            target: GoalTarget(metric: metric, value: target, cadence: cadence),
            createdAt: monday.addingTimeInterval(-10 * 86_400)
        )
    }

    private func input(
        _ challenge: Challenge,
        _ goal: Goal,
        entries: [(Int, Double)],
        joined: Date? = nil,
        evidence: EvidenceClassification = .selfReported
    ) -> ChallengeEngine.Input {
        ChallengeEngine.Input(
            participant: ChallengeParticipant(
                challengeID: challenge.id, userID: goal.ownerID, joinedAt: joined ?? monday, commitments: [ChallengeCommitment(goal: goal)]
            ),
            entries: entries.map { ProgressEntry(goalID: goal.id, value: $0.1, recordedAt: day($0.0), evidence: evidence) }
        )
    }

    // MARK: Totals

    @Test("A collective challenge adds everyone's counted progress toward one target, with dated milestones")
    func collective() {
        let challenge = challenge(.collective, .duration, target: 4 * 3600, leaderboard: true)
        let inputs = [
            input(challenge, goal(ana), entries: [(0, 3600), (1, 1800)]),
            input(challenge, goal(ben), entries: [(1, 3600), (-3, 9999), (40, 9999)]), // before the start and after the end don't count
            input(challenge, goal(cy), entries: []),
        ]
        let progress = engine.progress(for: challenge, inputs: inputs, circle: circle(), now: day(3))
        #expect(progress.total == 9000)
        #expect(progress.fraction == 0.625)
        #expect(progress.milestones.map(\.isReached) == [true, true, false, false])
        #expect(progress.milestones[0].reachedAt == day(0), "25% was passed by the first hour")
        #expect(progress.milestones[1].reachedAt == day(1))
        #expect(progress.standing(of: ana)?.rank == 1 && progress.standing(of: ben)?.rank == 2)
        #expect(progress.standing(of: cy)?.rank == nil, "someone with nothing logged isn't shown at the bottom")
        #expect(progress.activity.contains { $0.kind == .milestone(fraction: 0.5) })
        // No leaderboard unless the admin asked for one.
        let quiet = self.challenge(.collective, .duration, target: 4 * 3600)
        #expect(engine.progress(for: quiet, inputs: inputs, circle: circle(), now: day(3)).standings.allSatisfy { $0.rank == nil })
    }

    @Test("Competitive scores are capped at the target, ties share a rank, and order is deterministic")
    func cappedAndTied() {
        let challenge = challenge(.competitive, .sessions(unitLabel: "sessions"), target: 5)
        let many = Array(repeating: 1.0, count: 40).enumerated().map { (0 + $0.offset % 3, $0.element) }
        let inputs = [
            input(challenge, goal(cy), entries: many), // 40 sessions, still only worth 5
            input(challenge, goal(ana), entries: (0 ..< 5).map { ($0 % 3, 1.0) }),
            input(challenge, goal(ben), entries: [(0, 1), (1, 1)]),
        ]
        let first = engine.progress(for: challenge, inputs: inputs, circle: circle(), now: day(3))
        #expect(first.standing(of: cy)?.contribution == 40)
        #expect(first.standing(of: cy)?.score == 5, "unlimited overachievement earns nothing extra")
        #expect(first.standing(of: cy)?.rank == 1 && first.standing(of: ana)?.rank == 1)
        #expect(first.standing(of: ben)?.rank == 3, "a tie for first means the next rank is third")
        let again = engine.progress(for: challenge, inputs: inputs.reversed(), circle: circle(), now: day(3))
        #expect(first.standings.map(\.userID) == again.standings.map(\.userID), "input order never changes the board")
        #expect(first.standings.map(\.userID) == [ana, cy, ben], "ties are ordered by id")
    }

    @Test("Evidence rules filter what counts in the challenge, not what counts for the person")
    func evidenceRule() {
        let challenge = challenge(.collective, .duration, target: 3600, evidence: .recorded)
        let timed = input(challenge, goal(ana), entries: [(0, 1200)], evidence: .deviceCorroborated)
        let manual = input(challenge, goal(ben), entries: [(0, 1200)], evidence: .selfReported)
        let progress = engine.progress(for: challenge, inputs: [timed, manual], circle: circle(), now: day(1))
        #expect(progress.total == 1200)
        #expect(EvidenceClassification.selfReported.progressWeight == 1)
    }

    @Test("Progress logged before someone joined doesn't count for them")
    func joinDate() {
        let challenge = challenge(.collective, .duration, target: 3600)
        let late = input(challenge, goal(ana), entries: [(0, 1000), (3, 500)], joined: day(2))
        #expect(engine.progress(for: challenge, inputs: [late], circle: circle(), now: day(4)).total == 500)
    }

    // MARK: Commitment ratio

    @Test("Completion ratio = completed scheduled units / planned scheduled units, capped per unit")
    func commitmentRatio() {
        let goal = goal(ana, target: 1800)
        let window = DateInterval(start: monday, end: day(14, hour: 0))
        func ratio(_ entries: [(Int, Double)], rest: Int = 0, now: Date) -> ChallengeEngine.Ratio {
            engine.commitmentRatio(
                commitments: [ChallengeCommitment(goal: goal)],
                entries: entries.map { ProgressEntry(goalID: goal.id, value: $0.1, recordedAt: day($0.0)) },
                window: window, restDaysPerWeek: rest, now: now
            )
        }
        // Four full days have passed (Mon–Thu); it is Friday morning with nothing logged yet today.
        let friday = day(4, hour: 8)
        let twoOfFour = ratio([(0, 1800), (1, 1800)], now: friday)
        #expect(twoOfFour.planned == 4 && twoOfFour.completed == 2)
        #expect(twoOfFour.value == 0.5)
        // Doing triple on Monday doesn't make up for Tuesday: each day is capped at 1.
        #expect(ratio([(0, 5400)], now: friday).value == 0.25)
        // Half a day earns half a unit.
        #expect(ratio([(0, 900), (1, 1800)], now: friday).completed == 1.5)
        // Today joins the plan only once it's met.
        #expect(ratio([(0, 1800), (1, 1800), (4, 1800)], now: day(4, hour: 12)).planned == 5)
        #expect(ratio([(0, 1800), (1, 1800), (4, 600)], now: day(4, hour: 12)).planned == 4)
        // Nothing planned yet means no score rather than a zero.
        #expect(ratio([], now: monday.addingTimeInterval(3600)).value == nil)
    }

    @Test("Rest days never count against anyone: the weakest days of each week are dropped from the plan")
    func restDays() {
        let goal = goal(ana, target: 1800)
        let window = DateInterval(start: monday, end: day(14, hour: 0))
        // A full first week with five met days out of seven.
        let entries = [0, 1, 2, 3, 4].map { ProgressEntry(goalID: goal.id, value: 1800, recordedAt: day($0)) }
        func ratio(rest: Int) -> ChallengeEngine.Ratio {
            engine.commitmentRatio(
                commitments: [ChallengeCommitment(goal: goal)],
                entries: entries,
                window: window,
                restDaysPerWeek: rest,
                now: day(7, hour: 1)
            )
        }
        #expect(ratio(rest: 0).value == 5.0 / 7.0)
        #expect(ratio(rest: 1).planned == 6 && ratio(rest: 1).completed == 5)
        #expect(ratio(rest: 2).value == 1, "two rest days turn five of seven into a perfect week")
        #expect(ratio(rest: 3).value == 1, "extra days never push a score above 1")
    }

    @Test("Weekly and one-off commitments are scheduled units too")
    func otherCadences() {
        let weekly = goal(ana, .count(unitLabel: "runs"), target: 3, cadence: .weekly, category: .fitness)
        let total = goal(ana, .quantity(unitLabel: "pages"), target: 200, cadence: .total(deadline: nil), category: .reading)
        let window = DateInterval(start: monday, end: day(14, hour: 0))
        let entries = [
            ProgressEntry(goalID: weekly.id, value: 3, recordedAt: day(2)),
            ProgressEntry(goalID: weekly.id, value: 1, recordedAt: day(8)),
            ProgressEntry(goalID: total.id, value: 50, recordedAt: day(3)),
        ]
        let ratio = engine.commitmentRatio(
            commitments: [ChallengeCommitment(goal: weekly), ChallengeCommitment(goal: total)],
            entries: entries, window: window, restDaysPerWeek: 1, now: day(9)
        )
        // Week one met (1), week two unfinished and not over (not planned), one-off at 25%.
        #expect(ratio.planned == 2)
        #expect(ratio.completed == 1.25)
    }

    @Test("Lowering a goal after joining can't improve a ranking: scoring uses the frozen commitment")
    func frozenTargets() {
        let challenge = challenge(.competitive, .commitment)
        var goal = goal(ana, target: 3600)
        let frozen = ChallengeCommitment(goal: goal)
        goal.target.value = 60 // edited down after joining
        let input = ChallengeEngine.Input(
            participant: ChallengeParticipant(challengeID: challenge.id, userID: ana, joinedAt: monday, commitments: [frozen]),
            entries: [
                ProgressEntry(goalID: goal.id, value: 900, recordedAt: day(0)),
                ProgressEntry(goalID: goal.id, value: 900, recordedAt: day(1))
            ]
        )
        let standing = engine.progress(for: challenge, inputs: [input], circle: circle(), now: day(2, hour: 1)).standing(of: ana)
        #expect(standing?.contribution == 0.25, "two quarter-days against the original hour, not two perfect days against a minute")
    }

    @Test("Different goals compete on the same footing: who kept their own commitment best")
    func mixedGoals() {
        let challenge = challenge(.competitive, .commitment, rest: 0)
        let reader = goal(ana, .quantity(unitLabel: "pages"), target: 10, category: .reading)
        let coder = goal(ben, .duration, target: 7200, category: .programming)
        let inputs = [
            input(challenge, reader, entries: [(0, 10), (1, 10), (2, 10)]),
            input(challenge, coder, entries: [(0, 7200), (1, 3600)]),
        ]
        let progress = engine.progress(for: challenge, inputs: inputs, circle: circle(), now: day(3, hour: 1))
        #expect(progress.standing(of: ana)?.contribution == 1)
        #expect(progress.standing(of: ben)?.contribution == 0.5)
        #expect(progress.standing(of: ana)?.rank == 1)
        #expect(progress.total == 0.75, "the group number is the average ratio, never a sum of pages and seconds")
    }

    // MARK: Safety

    @Test("Sensitive goals and circles can never be ranked")
    func sensitive() throws {
        for category in [GoalCategory.finance, .recovery, .habitReduction, .wellness, .sleep] {
            #expect(!ChallengePolicy.allowsRanking(categories: [category], circle: nil))
            #expect(throws: ChallengeError.sensitiveCompetition) {
                try ChallengePolicy.validate(challenge(.competitive, .commitment, categories: [category]), circle: circle())
            }
        }
        #expect(throws: ChallengeError.sensitiveCompetition) {
            try ChallengePolicy.validate(challenge(.competitive, .commitment), circle: circle([.recovery]))
        }
        // The supportive forms are fine, and a requested contributor board is switched off.
        let support = challenge(.collective, .sessions(unitLabel: "check-ins"), target: 100, categories: [.recovery], leaderboard: true)
        try ChallengePolicy.validate(support, circle: circle([.recovery]))
        #expect(!ChallengePolicy.showsLeaderboard(support, circle: circle([.recovery])))
        var book = ChallengeBook()
        try book.create(support, actor: admin, role: .owner, circle: circle([.recovery]))
        #expect(book.challenges[0].leaderboardEnabled == false)
        let progress = engine.progress(
            for: support,
            inputs: [input(support, goal(ana, .completion, target: 1, category: .recovery), entries: [(0, 1)])],
            circle: circle([.recovery]),
            now: day(1)
        )
        #expect(!progress.isRanked && progress.standings.allSatisfy { $0.rank == nil })
        // A sensitive goal can't be brought into an ordinary competition either.
        let open = challenge(.competitive, .commitment)
        let goals = [goal(ana, category: .finance), goal(ana, category: .education)]
        #expect(ChallengePolicy.eligibleGoals(goals, for: open, circle: circle()).map(\.category) == [.education])
        #expect(
            ChallengePolicy.eligibleGoals(goals, for: challenge(.parallel, .commitment), circle: circle()).count == 2,
            "side by side is fine"
        )
    }

    @Test("A sensitive goal that got in before a board was enabled still never feeds the board")
    func sensitiveAtScoringTime() {
        // Uncategorised collective challenge; the contributor board is switched on after people joined.
        let challenge = challenge(.collective, .sessions(unitLabel: "check-ins"), target: 10, leaderboard: true)
        let money = goal(ana, .quantity(unitLabel: "dollars"), target: 10, category: .finance)
        let study = goal(ben)
        let progress = engine.progress(
            for: challenge,
            inputs: [input(challenge, money, entries: [(0, 5), (1, 5)]), input(challenge, study, entries: [(0, 1800)])],
            circle: circle(), now: day(2)
        )
        #expect(progress.standing(of: ana)?.rank == nil && progress.standing(of: ana)?.contribution == 0)
        #expect(progress.standing(of: ben)?.rank == 1)
        // And where sensitive goals take part without a board, nobody's individual activity is listed.
        let quiet = self.challenge(.collective, .sessions(unitLabel: "check-ins"), target: 10, categories: [.sleep])
        let sleep = goal(ana, .duration, target: 8 * 3600, category: .sleep)
        let supportive = engine.progress(for: quiet, inputs: [input(quiet, sleep, entries: [(0, 7 * 3600)])], circle: circle(), now: day(1))
        #expect(supportive.total == 1 && !supportive.showsIndividuals)
        #expect(!supportive.activity.contains {
            if case .contributed = $0.kind {
                true
            } else {
                false
            }
        })
    }

    @Test("Near-ties are ranked consistently and the last partial day of a challenge still counts")
    func edges() {
        let ids = [ana, ben, cy]
        let scores: [(userID: UserID, score: Double)] = [(ana, 0), (ben, 0.000_000_75), (cy, 0.000_001_5)]
        var orders = Set<[UserID]>()
        for rotation in 0 ..< 3 {
            let rotated = Array(scores[rotation...] + scores[..<rotation])
            orders.insert(ChallengeEngine.rank(rotated).map(\.userID))
        }
        #expect(orders.count == 1, "the same scores give the same order whatever order they arrive in")
        #expect(ids.count == 3)

        // A challenge that ends at midday Wednesday: Wednesday's half day is a unit once the challenge is over.
        let goal = goal(ana, target: 1800)
        let window = DateInterval(start: monday, end: day(2, hour: 12))
        let ratio = engine.commitmentRatio(
            commitments: [ChallengeCommitment(goal: goal)],
            entries: [
                ProgressEntry(goalID: goal.id, value: 1800, recordedAt: day(0)),
                ProgressEntry(goalID: goal.id, value: 1800, recordedAt: day(1))
            ],
            window: window, restDaysPerWeek: 0, now: day(5)
        )
        #expect(ratio.planned == 3 && ratio.completed == 2)
        // A one-day stub of a week gets no rest allowance, so a met day is never thrown away.
        let stub = engine.commitmentRatio(
            commitments: [ChallengeCommitment(goal: goal)],
            entries: [ProgressEntry(goalID: goal.id, value: 1800, recordedAt: day(0))],
            window: DateInterval(start: monday, end: day(1, hour: 0)), restDaysPerWeek: 1, now: day(3)
        )
        #expect(stub.planned == 1 && stub.completed == 1)
    }

    @Test("Only goals that measure the same thing are eligible")
    func eligibility() {
        let steps = challenge(.collective, .count(unitLabel: "steps"), target: 1_000_000)
        let goals = [
            goal(ana, .count(unitLabel: "Steps"), target: 8000, category: .fitness),
            goal(ana, .count(unitLabel: "pages"), target: 20, category: .reading),
            goal(ana, .duration, target: 1200),
        ]
        #expect(ChallengePolicy.eligibleGoals(goals, for: steps, circle: nil).count == 1)
        #expect(ChallengePolicy.eligibleGoals(
            goals,
            for: challenge(.collective, .duration, target: 3600, categories: [.reading]),
            circle: nil
        ).isEmpty)
        #expect(ChallengePolicy.eligibleGoals(goals, for: challenge(.collective, .duration, target: 3600), circle: nil).count == 1)
    }

    // MARK: Permissions and persistence

    @Test("Only circle admins create, edit and delete; scoring is locked once a challenge starts")
    func permissions() throws {
        var book = ChallengeBook()
        let challenge = challenge(.collective, .duration, target: 3600)
        #expect(throws: ChallengeError.notAllowed) { try book.create(challenge, actor: admin, role: .member, circle: circle()) }
        #expect(throws: ChallengeError.notAllowed) { try book.create(challenge, actor: admin, role: nil, circle: circle()) }
        #expect(throws: ChallengeError.notAllowed) { try book.create(
            challenge,
            actor: ana,
            role: .owner,
            circle: circle()
        ) } // not the stated creator
        try book.create(challenge, actor: admin, role: .admin, circle: circle())
        var edited = challenge
        edited.title = "Renamed"
        #expect(throws: ChallengeError.notAllowed) { try book.update(edited, actor: ana, role: .member, circle: circle(), now: day(-1)) }
        try book.update(edited, actor: ana, role: .admin, circle: circle(), now: day(1)) // cosmetic edits are fine after the start
        edited.target = 60
        #expect(throws: ChallengeError.lockedAfterStart) {
            try book.update(edited, actor: admin, role: .owner, circle: circle(), now: day(1))
        }
        try book.update(edited, actor: admin, role: .owner, circle: circle(), now: day(-1))
        var moved = edited
        moved.circleID = CircleID()
        #expect(throws: ChallengeError.notAllowed) { try book.update(moved, actor: admin, role: .owner, circle: circle(), now: day(-1)) }
        #expect(throws: ChallengeError.notAllowed) { try book.delete(challenge.id, actor: ana, role: .member) }
        try book.delete(challenge.id, actor: admin, role: .owner)
        #expect(book.challenges.isEmpty)
    }

    @Test("Joining is idempotent, respects limits and membership, and needs a goal")
    func joining() throws {
        var book = ChallengeBook()
        let challenge = challenge(.collective, .duration, target: 3600, limit: 1)
        try book.create(challenge, actor: admin, role: .owner, circle: circle())
        let commitment = [ChallengeCommitment(goal: goal(ana))]
        #expect(throws: ChallengeError.notMember) { try book.join(
            challenge.id,
            userID: ana,
            commitments: commitment,
            isCircleMember: false,
            now: day(1)
        ) }
        #expect(throws: ChallengeError.noEligibleGoals) { try book.join(
            challenge.id,
            userID: ana,
            commitments: [],
            isCircleMember: true,
            now: day(1)
        ) }
        try book.join(challenge.id, userID: ana, commitments: commitment, isCircleMember: true, now: day(1))
        try book.join(challenge.id, userID: ana, commitments: [], isCircleMember: true, now: day(5))
        #expect(book.participants.count == 1 && book.participants[0].joinedAt == day(1), "the second join changed nothing")
        #expect(throws: ChallengeError.full) { try book.join(
            challenge.id,
            userID: ben,
            commitments: commitment,
            isCircleMember: true,
            now: day(1)
        ) }
        // Leaving keeps the enrolment: coming back restores the original join date and commitments,
        // so nobody resets a score by leaving and rejoining with an easier goal.
        book.leave(challenge.id, userID: ana, now: day(6))
        #expect(book.participants(of: challenge.id).isEmpty)
        let easier = [ChallengeCommitment(goalID: GoalID(), category: .education, metric: .duration, cadence: .daily, targetValue: 1)]
        try book.join(challenge.id, userID: ana, commitments: easier, isCircleMember: true, now: day(10))
        #expect(book.participants(of: challenge.id).first?.joinedAt == day(1))
        #expect(book.participants(of: challenge.id).first?.commitments == commitment)
        book.leave(challenge.id, userID: ana, now: day(11))
        // The same goal twice is one commitment, and a competition takes at most three goals.
        var contest = self.challenge(.competitive, .commitment)
        contest.title = "Contest"
        try book.create(contest, actor: admin, role: .owner, circle: circle())
        let four = (0 ..< 4).map { _ in ChallengeCommitment(goal: goal(ben)) }
        #expect(throws: ChallengeError.tooManyGoals) { try book.join(
            contest.id,
            userID: ben,
            commitments: four,
            isCircleMember: true,
            now: day(1)
        ) }
        try book.join(contest.id, userID: ben, commitments: [four[0], four[0], four[1]], isCircleMember: true, now: day(1))
        #expect(book.participants(of: contest.id).first?.commitments.count == 2)
        #expect(throws: ChallengeError.ended) { try book.join(
            challenge.id,
            userID: ben,
            commitments: commitment,
            isCircleMember: true,
            now: day(30)
        ) }
        #expect(throws: ChallengeError.invalidLimit) { try ChallengePolicy.validate(challenge, circle: circle(), participantCount: 3) }
    }

    @Test("Saved boards give rank changes, final results are immutable, and the book round-trips")
    func history() throws {
        let scope = LeaderboardScope.challenge(ChallengeID())
        let yesterday = LeaderboardSnapshot(
            scope: scope,
            day: day(0, hour: 0),
            rows: [.init(userID: ana, rank: 1, score: 0.9), .init(userID: ben, rank: 2, score: 0.5)],
            isFinal: false
        )
        let today = LeaderboardSnapshot(
            scope: scope,
            day: day(1, hour: 0),
            rows: [
                .init(userID: ben, rank: 1, score: 0.95),
                .init(userID: ana, rank: 2, score: 0.9),
                .init(userID: cy, rank: 3, score: 0.1)
            ],
            isFinal: true
        )
        #expect(today.changes(since: yesterday) == [ben: 1, ana: -1], "a newcomer has no change")
        #expect(today.changes(since: nil).isEmpty)
        var book = ChallengeBook()
        book.save(yesterday)
        book.save(today)
        book.save(LeaderboardSnapshot(scope: scope, day: day(1, hour: 0), rows: [], isFinal: false))
        #expect(book.snapshots(for: scope).last?.rows.count == 3, "a final board is never overwritten")
        let decoded = try JSONDecoder().decode(ChallengeBook.self, from: JSONEncoder().encode(book))
        #expect(decoded == book)
        #expect(try JSONDecoder().decode(ChallengeBook.self, from: Data("{}".utf8)).challenges.isEmpty)
    }

    @Test("Circle boards rank shared, non-sensitive commitments over the period")
    func circleBoard() {
        let week = DateInterval(start: monday, end: day(7, hour: 0))
        let anaGoal = goal(ana)
        let benGoal = goal(ben)
        let money = goal(cy, .quantity(unitLabel: "dollars"), target: 10, category: .finance)
        let rows = engine.circleRanking(
            members: [
                (ana, [anaGoal], (0 ..< 6).map { ProgressEntry(goalID: anaGoal.id, value: 1800, recordedAt: day($0)) }),
                (ben, [benGoal], (0 ..< 3).map { ProgressEntry(goalID: benGoal.id, value: 1800, recordedAt: day($0)) }),
                (cy, [money], [ProgressEntry(goalID: money.id, value: 10, recordedAt: day(0))]),
            ],
            period: week, now: day(8)
        )
        #expect(rows.map(\.userID) == [ana, ben], "a member with only sensitive goals is left off, not ranked last")
        #expect(rows[0].score == 1 && rows[1].score == 0.5)
    }

    @Test("The ledger enforces the same rules through storage and survives a reload")
    func ledger() async throws {
        let circle = circle()
        let stored = Stored()
        let access: ChallengeLedger.AccessProvider = { [admin, ana] user, _ in
            ChallengeLedger.CircleAccess(circle: circle, role: user == admin ? .owner : (user == ana ? .member : nil))
        }
        func makeLedger() -> ChallengeLedger {
            ChallengeLedger(access: access, load: { await stored.value }, save: { await stored.set($0) })
        }
        var challenge = challenge(.collective, .duration, target: 3600, circleID: circle.id)
        let ledger = makeLedger()
        await #expect(throws: ChallengeError.notAllowed) { try await ledger.create(challenge, by: ana) }
        try await ledger.create(challenge, by: admin)
        challenge.title = "Hijacked"
        await #expect(throws: ChallengeError.notAllowed) { try await ledger.update(challenge, by: ana, now: day(-1)) }
        await #expect(throws: ChallengeError.notAllowed) { try await ledger.delete(challenge.id, by: ana) }
        await #expect(throws: ChallengeError.notMember) {
            try await ledger.join(challenge.id, userID: ben, commitments: [ChallengeCommitment(goal: goal(ben))], now: day(1))
        }
        try await ledger.join(challenge.id, userID: ana, commitments: [ChallengeCommitment(goal: goal(ana))], now: day(1))
        // A new ledger over the same storage is what a relaunch looks like.
        let reopened = makeLedger()
        #expect(try await reopened.challenge(id: challenge.id).title == "Test")
        #expect(await reopened.participants(of: challenge.id).map(\.userID) == [ana])
        #expect(await reopened.challenges(joinedBy: ana).count == 1)
    }
}

private actor Stored {
    var value: ChallengeBook?
    func set(_ new: ChallengeBook) {
        value = new
    }
}
