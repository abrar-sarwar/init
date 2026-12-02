import Foundation
import Testing
@testable import InItCore

/// Builders for the circle achievement tests. Day 0 is 1 January 2027 and the commitment is created three days
/// before it, so the 24-hour lead never hides a day unless a test asks it to.
enum CircleTestKit {
    static let circle = CircleID(UUID(uuidString: "20000000-0000-4000-8000-0000000000c1")!)
    static let commitmentID = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-0000000000d1")!)
    static let origin = LocalDay(year: 2027, month: 1, day: 1)
    static let people: [UserID] = (1 ... 6).map { UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000e\($0)")!) }

    static func day(_ n: Int) -> LocalDay {
        origin.adding(days: n)
    }

    static func createdAt(daysBeforeOrigin: Double = 3) -> Date {
        MemberCalendar.startOfDay(origin, timeZoneID: "UTC").addingTimeInterval(-daysBeforeOrigin * 86_400)
    }

    static func commitment(
        mode: CommitmentMode = .sideBySide, start: Int = 0, end: Int = 89, completedOn: Int? = nil, created: Date = createdAt(),
        id: GroupCommitmentID = commitmentID, weeklyTarget: Double? = nil, weeklyTotals: [Int: Double] = [:]
    ) -> CircleAchievementInput.Commitment {
        .init(
            id: id, mode: mode, startDay: day(start), endDay: day(end), createdAt: created, completedOn: completedOn.map(day),
            weeklyTarget: weeklyTarget, weeklyTotals: Dictionary(uniqueKeysWithValues: weeklyTotals.map { (day($0.key), $0.value) })
        )
    }

    static func member(
        _ index: Int, kept: some Sequence<Int>, joined: Int = 0, exit: Int? = nil, rest: [Int] = [], pauses: [DaySpan] = [],
        in id: GroupCommitmentID = commitmentID
    ) -> CircleAchievementInput.MemberDays {
        .init(
            commitmentID: id, userID: people[index], joinedDay: day(joined), exitDay: exit.map(day), restDays: Set(rest.map(day)),
            pauses: pauses, keptDays: Set(kept.map(day))
        )
    }

    /// `closed` is the last day that is over everywhere.
    static func input(
        _ members: [CircleAchievementInput.MemberDays], commitments: [CircleAchievementInput.Commitment]? = nil, closed: Int
    ) -> CircleAchievementInput {
        CircleAchievementInput(circleID: circle, commitments: commitments ?? [commitment()], members: members, closedThrough: day(closed))
    }

    static func result(_ id: AchievementID, _ input: CircleAchievementInput) -> CircleAchievementResult {
        CircleAchievementEvaluator.evaluate(input).first { $0.id == id }!
    }

    static func unlockedIDs(_ input: CircleAchievementInput) -> Set<AchievementID> {
        Set(CircleAchievementEvaluator.evaluate(input).filter(\.isUnlocked).map(\.id))
    }
}

@Suite("Circle achievements: the catalog")
struct CircleAchievementCatalogTests {
    @Test("Ids are unique and stable, ladders ascend, copy never shames")
    func catalog() {
        let ids = CircleAchievementCatalog.definitions.map(\.id.rawValue)
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { $0.hasPrefix("circle-") })
        let ladder = CircleAchievementCatalog.definitions.filter { $0.rule == .keptMemberDays }
        #expect(ladder.map(\.target) == [25, 100, 500, 1000])
        #expect(ladder.map(\.rarity) == ladder.map(\.rarity).sorted())
        let banned = ["miss", "fail", "lazy", "guilt", "behind", "streak lost", "broke", "disappoint"]
        for definition in CircleAchievementCatalog.definitions {
            let text = "\(definition.title) \(definition.detail) \(definition.miloLine)".lowercased()
            for word in banned {
                #expect(!text.contains(word), "\(definition.id) mentions \(word)")
            }
            #expect(definition.version >= 1 && definition.target > 0)
        }
    }

    @Test("Circle decoration rewards exist in the reward catalog as decorations")
    func rewards() {
        for definition in CircleAchievementCatalog.definitions {
            guard let reward = definition.rewardID else { continue }
            #expect(reward.hasPrefix("decoration:"))
        }
        #expect(CircleAchievementCatalog.definition(.circleSteadyWeek)?.rewardID == "decoration:fireflies")
        #expect(CircleAchievementCatalog.definition(.circleSteadyMonth)?.rewardID == "decoration:lanterns")
    }

    @Test("Every circle artwork has its own drawing")
    func artwork() {
        let art = CircleAchievementCatalog.definitions.map(\.artworkID)
        #expect(Set(art).count == art.count)
    }
}

@Suite("Circle achievements: steady runs (7 and 30 days)")
struct CircleSteadyRunTests {
    typealias K = CircleTestKit

    @Test("Six steady days is not a steady week; seven is, on the seventh day")
    func sevenBoundary() {
        let six = K.input([K.member(0, kept: 0 ... 5), K.member(1, kept: 0 ... 5)], closed: 6)
        let notYet = K.result(.circleSteadyWeek, six)
        #expect(!notYet.isUnlocked)
        #expect(notYet.progress == 6)
        let seven = K.input([K.member(0, kept: 0 ... 6), K.member(1, kept: 0 ... 6)], closed: 6)
        let done = K.result(.circleSteadyWeek, seven)
        #expect(done.unlockedOn == K.day(6))
        #expect(done.progress == 7)
        #expect(done.evidence?.memberCount == 2)
    }

    @Test("Twenty-nine days is not a month; thirty is, and it needs three people")
    func thirtyBoundary() {
        let two29 = K.input([K.member(0, kept: 0 ... 28), K.member(1, kept: 0 ... 28)], closed: 29)
        #expect(!K.result(.circleSteadyMonth, two29).isUnlocked)
        let two30 = K.input([K.member(0, kept: 0 ... 29), K.member(1, kept: 0 ... 29)], closed: 29)
        #expect(!K.result(.circleSteadyMonth, two30).isUnlocked, "two real members are not enough for thirty days")
        #expect(K.result(.circleSteadyWeek, two30).isUnlocked)
        let three29 = K.input((0 ..< 3).map { K.member($0, kept: 0 ... 28) }, closed: 29)
        #expect(!K.result(.circleSteadyMonth, three29).isUnlocked)
        let three30 = K.input((0 ..< 3).map { K.member($0, kept: 0 ... 29) }, closed: 29)
        #expect(K.result(.circleSteadyMonth, three30).unlockedOn == K.day(29))
    }

    @Test("The threshold is 60% of the people expected: 3 of 5 is steady, 2 of 5 is not")
    func thresholdBoundary() {
        #expect(CircleAchievementThresholds.isSteady(kept: 3, expected: 5))
        #expect(!CircleAchievementThresholds.isSteady(kept: 2, expected: 5))
        #expect(CircleAchievementThresholds.isSteady(kept: 2, expected: 3))
        #expect(!CircleAchievementThresholds.isSteady(kept: 1, expected: 2))
        #expect(CircleAchievementThresholds.isSteady(kept: 2, expected: 2))
        #expect(!CircleAchievementThresholds.isSteady(kept: 0, expected: 0))
        // Three of five keep every day for a week: steady. Two of five do not.
        let steady = K.input([0, 1, 2].map { K.member($0, kept: 0 ... 6) } + [3, 4].map { K.member($0, kept: [0, 1, 2]) }, closed: 6)
        // Days 3..6: members 3 and 4 missed, 3 of 5 kept. Steady every day.
        #expect(K.result(.circleSteadyWeek, steady).unlockedOn == K.day(6))
        let weak = K.input([0, 1].map { K.member($0, kept: 0 ... 6) } + [2, 3, 4].map { K.member($0, kept: [0, 1, 2]) }, closed: 6)
        // Days 3..6: 2 of 5 kept: not steady, so the run is only three days long.
        #expect(!K.result(.circleSteadyWeek, weak).isUnlocked)
        #expect(K.result(.circleSteadyWeek, weak).progress == 3)
    }

    @Test("A rest day for everyone is neutral: it neither counts nor breaks the run")
    func restDaysNeutral() {
        let kept = [0, 1, 2, 4, 5, 6, 7]
        let input = K.input([K.member(0, kept: kept, rest: [3]), K.member(1, kept: kept, rest: [3])], closed: 7)
        let result = K.result(.circleSteadyWeek, input)
        #expect(result.unlockedOn == K.day(7), "seven steady days, with the rest day skipped")
        let sixOnly = K.input(
            [K.member(0, kept: [0, 1, 2, 4, 5, 6], rest: [3]), K.member(1, kept: [0, 1, 2, 4, 5, 6], rest: [3])], closed: 6
        )
        #expect(!K.result(.circleSteadyWeek, sixOnly).isUnlocked)
        #expect(K.result(.circleSteadyWeek, sixOnly).progress == 6)
    }

    @Test("A pause is neutral: with one person paused and one expected the day is not judged")
    func pausesNeutral() {
        let kept = [0, 1, 2, 4, 5, 6, 7]
        let pause = [DaySpan(from: K.day(3), through: K.day(3))]
        // Member 1 is paused on day 3 and does not keep it; member 0 keeps it. One person expected: neutral.
        let input = K.input([K.member(0, kept: kept + [3]), K.member(1, kept: kept, pauses: pause)], closed: 7)
        #expect(K.result(.circleSteadyWeek, input).unlockedOn == K.day(7))
        // Without the pause, day 3 is 1 of 2: broken, and the run starts again.
        let noPause = K.input([K.member(0, kept: kept + [3]), K.member(1, kept: kept)], closed: 7)
        #expect(!K.result(.circleSteadyWeek, noPause).isUnlocked)
    }

    @Test("Days that are not over everywhere yet are never judged")
    func openDays() {
        let input = K.input([K.member(0, kept: 0 ... 6), K.member(1, kept: 0 ... 6)], closed: 5)
        #expect(!K.result(.circleSteadyWeek, input).isUnlocked)
        #expect(K.result(.circleSteadyWeek, input).progress == 6)
    }

    @Test("Evaluating again, or later, gives the same unlock day (idempotent, never earlier or lost)")
    func idempotent() {
        let early = K.input([K.member(0, kept: 0 ... 6), K.member(1, kept: 0 ... 6)], closed: 6)
        let later = K.input([K.member(0, kept: 0 ... 12), K.member(1, kept: 0 ... 12)], closed: 12)
        #expect(CircleAchievementEvaluator.evaluate(early) == CircleAchievementEvaluator.evaluate(early))
        #expect(K.result(.circleSteadyWeek, early).unlockedOn == K.result(.circleSteadyWeek, later).unlockedOn)
        // A later broken stretch does not take an unlock away.
        let broken = K.input([K.member(0, kept: 0 ... 6), K.member(1, kept: 0 ... 6)], closed: 20)
        #expect(K.result(.circleSteadyWeek, broken).unlockedOn == K.day(6))
    }
}

@Suite("Circle achievements: collective milestones")
struct CircleMilestoneTests {
    typealias K = CircleTestKit

    @Test("24 kept member-days is not 25; 25 is")
    func twentyFive() {
        let n1 = K.input([K.member(0, kept: 0 ..< 12), K.member(1, kept: 0 ..< 12)], closed: 40)
        #expect(!K.result(.circleDays25, n1).isUnlocked)
        #expect(K.result(.circleDays25, n1).progress == 24)
        let n = K.input([K.member(0, kept: 0 ..< 13), K.member(1, kept: 0 ..< 12)], closed: 40)
        #expect(K.result(.circleDays25, n).unlockedOn == K.day(12), "the day the running total reached 25")
        #expect(K.result(.circleDays25, n).evidence?.memberCount == 2)
    }

    @Test("The ladder is 25, 100, 500 and 1000, each reached on its own day")
    func ladder() {
        // Three members keep every day for 90 days: 270 member-days.
        let input = K.input((0 ..< 3).map { K.member($0, kept: 0 ..< 90) }, closed: 89)
        #expect(K.result(.circleDays25, input).unlockedOn == K.day(8)) // 9 days * 3 = 27 >= 25; 8 days = 24
        #expect(K.result(.circleDays100, input).unlockedOn == K.day(33)) // 34 * 3 = 102; 33 * 3 = 99
        #expect(!K.result(.circleDays500, input).isUnlocked)
        #expect(K.result(.circleDays500, input).progress == 270)
        #expect(!K.result(.circleDays1000, input).isUnlocked)
    }

    @Test("Two commitments on one day count a person once")
    func distinctMemberDays() throws {
        let other = try GroupCommitmentID(#require(UUID(uuidString: "40000000-0000-4000-8000-0000000000d2")))
        let commitments = [K.commitment(), K.commitment(id: other)]
        let members = [
            K.member(0, kept: 0 ..< 10), K.member(1, kept: 0 ..< 10),
            K.member(0, kept: 0 ..< 10, in: other), K.member(1, kept: 0 ..< 10, in: other),
        ]
        let input = K.input(members, commitments: commitments, closed: 30)
        #expect(K.result(.circleDays25, input).progress == 20)
    }

    @Test("Friendly competition does not feed the day ladder")
    func competitionExcluded() {
        let input = K.input(
            [K.member(0, kept: 0 ..< 20), K.member(1, kept: 0 ..< 20)], commitments: [K.commitment(mode: .competitive)], closed: 40
        )
        #expect(!K.result(.circleDays25, input).isUnlocked)
        #expect(K.result(.circleDays25, input).progress == 0)
    }
}

@Suite("Circle achievements: first commitment, everyone, comeback")
struct CircleMomentTests {
    typealias K = CircleTestKit

    @Test("Together: unlocked when the target was reached, not before")
    func togetherCompletion() {
        let members = [K.member(0, kept: 0 ..< 4), K.member(1, kept: 0 ..< 4)]
        let open = K.input(members, commitments: [K.commitment(mode: .together)], closed: 10)
        #expect(!K.result(.circleFirstCommitment, open).isUnlocked)
        let done = K.input(members, commitments: [K.commitment(mode: .together, completedOn: 4)], closed: 10)
        let result = K.result(.circleFirstCommitment, done)
        #expect(result.unlockedOn == K.day(4))
        #expect(result.commitmentID == K.commitmentID)
    }

    @Test("Together reached by one person alone is nothing: it needs two with three kept days each")
    func togetherAlone() {
        let alone = K.input(
            [K.member(0, kept: 0 ..< 10)], commitments: [K.commitment(mode: .together, completedOn: 9)], closed: 12
        )
        #expect(CircleTestKit.unlockedIDs(alone).isEmpty)
        // A second person with only two real days is not a real member either (n-1 of the three).
        let almost = K.input(
            [K.member(0, kept: 0 ..< 10), K.member(1, kept: 0 ..< 2)], commitments: [K.commitment(mode: .together, completedOn: 9)],
            closed: 12
        )
        #expect(!K.result(.circleFirstCommitment, almost).isUnlocked)
        let enough = K.input(
            [K.member(0, kept: 0 ..< 10), K.member(1, kept: 0 ..< 3)], commitments: [K.commitment(mode: .together, completedOn: 9)],
            closed: 12
        )
        #expect(K.result(.circleFirstCommitment, enough).isUnlocked)
    }

    @Test("Side by side: the window must be over and the group steady across it")
    func sideBySide() {
        let members = [K.member(0, kept: 0 ..< 10), K.member(1, kept: 0 ..< 10)]
        let commitments = [K.commitment(end: 9)]
        let stillOpen = K.input(members, commitments: commitments, closed: 8)
        #expect(!K.result(.circleFirstCommitment, stillOpen).isUnlocked)
        let over = K.input(members, commitments: commitments, closed: 9)
        #expect(K.result(.circleFirstCommitment, over).unlockedOn == K.day(9))
        // 12 of 20 member-days kept is exactly 60%: unlocked. 11 of 20 is not.
        let exact = K.input([K.member(0, kept: 0 ..< 6), K.member(1, kept: 0 ..< 6)], commitments: commitments, closed: 9)
        #expect(K.result(.circleFirstCommitment, exact).isUnlocked)
        let under = K.input([K.member(0, kept: 0 ..< 6), K.member(1, kept: 0 ..< 5)], commitments: commitments, closed: 9)
        #expect(!K.result(.circleFirstCommitment, under).isUnlocked)
    }

    @Test("A commitment made the day it starts gives its first day a 24-hour lead: earlier days do not count")
    func creationLead() {
        // Created at 12:00 UTC on day 0, so day 0 (which began 14 hours before UTC) and day 1 for UTC+14 (starting at
        // 10:00 UTC the day before day 1... measured from UTC+14) are inside the first 24 hours.
        let created = MemberCalendar.startOfDay(K.origin, timeZoneID: "UTC").addingTimeInterval(12 * 3600)
        let commitments = [K.commitment(end: 9, created: created)]
        // Only days 0 and 1 are kept, by both: day 0 starts at 10:00 UTC the day before (before creation + 24h) and day 1
        // starts at 10:00 UTC on day 0 (before creation + 24h). Neither counts, so there is nothing real.
        let tooEarly = K.input([K.member(0, kept: [0, 1, 2]), K.member(1, kept: [0, 1, 2])], commitments: commitments, closed: 9)
        #expect(!K.result(.circleFirstCommitment, tooEarly).isUnlocked)
        // Day 2 starts at 10:00 UTC on day 1, 22 hours after creation, still inside the lead. Day 3 is the first that counts.
        let fine = K.input([K.member(0, kept: [3, 4, 5]), K.member(1, kept: [3, 4, 5])], commitments: commitments, closed: 9)
        #expect(K.result(.circleDays25, fine).progress == 6)
    }

    @Test("Everyone in: three expected, all kept; two people, or one short, is not")
    func everyone() {
        // Three members; on day 5 all keep. Everyone also keeps days 3 and 4... only for A and B, so day 5 is the first.
        let three = K.input(
            [K.member(0, kept: [3, 4, 5]), K.member(1, kept: [3, 4, 5]), K.member(2, kept: [5, 6, 7])], closed: 9
        )
        #expect(K.result(.circleEveryoneIn, three).unlockedOn == K.day(5))
        // One short on every shared day: A and B keep 3...5, C keeps 6...8: never all three on a day.
        let short = K.input([K.member(0, kept: [3, 4, 5]), K.member(1, kept: [3, 4, 5]), K.member(2, kept: [6, 7, 8])], closed: 9)
        #expect(!K.result(.circleEveryoneIn, short).isUnlocked)
        // Two members never qualify, however perfect.
        let two = K.input([K.member(0, kept: 0 ..< 10), K.member(1, kept: 0 ..< 10)], closed: 9)
        #expect(!K.result(.circleEveryoneIn, two).isUnlocked)
    }

    @Test("Everyone in: a member on a rest day or in a pause is not expected")
    func everyoneRestAndPause() {
        // Four members. On day 5 member 3 rests and the other three keep it: unlocked on day 5.
        var members = (0 ..< 3).map { K.member($0, kept: [4, 5, 6]) }
        members.append(K.member(3, kept: [0, 1, 2], rest: [5]))
        #expect(K.result(.circleEveryoneIn, K.input(members, closed: 9)).unlockedOn == K.day(5))
        // Three members, one paused on day 5: only two expected, so day 5 cannot be the day.
        let paused = [
            K.member(0, kept: [3, 4, 5]), K.member(1, kept: [3, 4, 5]),
            K.member(2, kept: [0, 1, 2], pauses: [DaySpan(from: K.day(3), through: K.day(5))]),
        ]
        let result = K.result(.circleEveryoneIn, K.input(paused, closed: 9))
        #expect(!result.isUnlocked)
    }

    @Test("Found your rhythm: four quiet days do not make a gap, five do")
    func rhythm() {
        // Everyone keeps days 0...3, is quiet, then returns. Quiet days 4...7 is four days; return on day 8.
        let four = K.input([K.member(0, kept: Array(0 ... 3) + [8, 9]), K.member(1, kept: Array(0 ... 3) + [8, 9])], closed: 12)
        #expect(!K.result(.circleFoundRhythm, four).isUnlocked)
        // Quiet days 4...8 is five days; return on day 9.
        let five = K.input([K.member(0, kept: Array(0 ... 3) + [9, 10]), K.member(1, kept: Array(0 ... 3) + [9, 10])], closed: 12)
        #expect(K.result(.circleFoundRhythm, five).unlockedOn == K.day(9))
    }

    @Test("Found your rhythm: half the present members must be back, within three days")
    func rhythmHalf() {
        // Four members. After the gap only one returns on the first day: not enough (needs two, at least half).
        let members = [
            K.member(0, kept: Array(0 ... 3) + [9, 10]), K.member(1, kept: Array(0 ... 3) + [10]),
            K.member(2, kept: Array(0 ... 3)), K.member(3, kept: Array(0 ... 3)),
        ]
        // Day 9: 1 of 4. Day 10: 2 of 4 (half): unlocked on day 10, the second day of the window.
        #expect(K.result(.circleFoundRhythm, K.input(members, closed: 14)).unlockedOn == K.day(10))
        // Window is three days (9, 10, 11): day 12 is too late.
        let late = [
            K.member(0, kept: Array(0 ... 3) + [9, 12]), K.member(1, kept: Array(0 ... 3) + [12]),
            K.member(2, kept: Array(0 ... 3)), K.member(3, kept: Array(0 ... 3)),
        ]
        #expect(!K.result(.circleFoundRhythm, K.input(late, closed: 14)).isUnlocked)
        // Day 11 is the last day inside the window.
        let last = [
            K.member(0, kept: Array(0 ... 3) + [9, 11]), K.member(1, kept: Array(0 ... 3) + [11]),
            K.member(2, kept: Array(0 ... 3)), K.member(3, kept: Array(0 ... 3)),
        ]
        #expect(K.result(.circleFoundRhythm, K.input(last, closed: 14)).unlockedOn == K.day(11))
    }

    @Test("Copy for the comeback never talks about what was missed")
    func rhythmCopy() throws {
        let definition = try #require(CircleAchievementCatalog.definition(.circleFoundRhythm))
        #expect(definition.miloLine == "You found your rhythm again.")
    }
}

@Suite("Circle achievements: who counts")
struct CircleMembershipTests {
    typealias K = CircleTestKit

    @Test("A solo circle, however busy, unlocks nothing")
    func solo() {
        let input = K.input([K.member(0, kept: 0 ..< 60)], closed: 59)
        #expect(K.unlockedIDs(input).isEmpty)
    }

    @Test("Two accounts that both keep days can unlock: the residual risk the server note describes")
    func twoAccounts() {
        let input = K.input([K.member(0, kept: 0 ..< 8), K.member(1, kept: 0 ..< 8)], closed: 9)
        #expect(K.unlockedIDs(input).contains(.circleSteadyWeek))
    }

    @Test("A member who leaves: their days stop at the day they left, and later kept days are ignored")
    func leaving() {
        // B leaves on day 3; kept days after that are not counted. A keeps 0...9.
        let input = K.input([K.member(0, kept: 0 ... 9), K.member(1, kept: 0 ... 9, exit: 3)], closed: 9)
        let result = K.result(.circleSteadyWeek, input)
        // Days 0...2 steady (2 of 2); from day 3 only A is present: idle, run is only three days.
        #expect(!result.isUnlocked)
        #expect(result.progress == 3)
    }

    @Test("A member who joins mid-window is not expected before their first day")
    func joiningLate() {
        // B joins on day 4; A keeps every day. Days 0...3: only A (idle). Days 4...10 steady: seven days.
        let input = K.input([K.member(0, kept: 0 ... 10), K.member(1, kept: 4 ... 10, joined: 4)], closed: 10)
        #expect(K.result(.circleSteadyWeek, input).unlockedOn == K.day(10))
        let earlier = K.input([K.member(0, kept: 0 ... 9), K.member(1, kept: 4 ... 9, joined: 4)], closed: 9)
        #expect(!K.result(.circleSteadyWeek, earlier).isUnlocked)
    }

    @Test("There is no ceiling guard: a member who sat at the per-day ceiling is never ignored (0028)")
    func noCeilingGuard() {
        // 0023 ignored a member at 10x the target on 3 days (so the only other member was "ignored" and the commitment
        // was solo). Evidence never discounts progress: there is no such input any more, both members are real.
        let input = K.input([K.member(0, kept: 0 ..< 10), K.member(1, kept: 0 ..< 10)], closed: 12)
        #expect(K.unlockedIDs(input).contains(.circleSteadyWeek))
        #expect(K.result(.circleDays25, input).progress == 20)
    }

    @Test("A commitment the circle's creator made and kept alone does not feed another commitment's totals")
    func soloCommitmentIgnored() throws {
        let other = try GroupCommitmentID(#require(UUID(uuidString: "40000000-0000-4000-8000-0000000000d3")))
        let commitments = [K.commitment(), K.commitment(id: other)]
        // Commitment 1 is real (two people). Commitment 2 is person 0 alone, 50 days: ignored entirely.
        let members = [K.member(0, kept: 0 ..< 3), K.member(1, kept: 0 ..< 3), K.member(0, kept: 0 ..< 50, in: other)]
        let input = K.input(members, commitments: commitments, closed: 60)
        #expect(K.result(.circleDays25, input).progress == 6)
    }
}

@Suite("Circle achievements: derived from commitments (zones, blocks, deleted accounts)")
struct CircleDerivationTests {
    typealias T = CommitmentTestKit

    private func snapshot(
        _ people: [(UserID, String)], kept: [UserID: [Int]], hidden: Set<UserID> = [], deleted: Set<UserID> = []
    ) throws -> CommitmentSnapshot {
        let commitment = try T.commitment(
            mode: .sideBySide,
            metric: T.reading,
            daily: 1,
            rest: 0,
            start: T.monday,
            end: T.monday.adding(days: 59)
        )
        let participations = people.map { user, zone in
            T.person(user, in: commitment, zone: zone, deleted: deleted.contains(user))
        }
        var contributions: [CommitmentContribution] = []
        for (user, days) in kept {
            for offset in days {
                contributions.append(T.contribution(commitment, user, T.monday.adding(days: offset), 0, done: true))
            }
        }
        return CommitmentSnapshot(
            commitment: commitment, participations: participations, contributions: contributions, names: [:], viewerRole: .member,
            hidden: hidden
        )
    }

    @Test("The closed day is the day before UTC-12's today")
    func closed() {
        // 2027-01-05 10:00 UTC is 2027-01-04 22:00 in UTC-12: today there is the 4th, so the 3rd is the last over everywhere.
        let ten = MemberCalendar.startOfDay(LocalDay(year: 2027, month: 1, day: 5), timeZoneID: "UTC").addingTimeInterval(10 * 3600)
        #expect(MemberCalendar.localDay(of: ten, timeZoneID: "UTC") == LocalDay(year: 2027, month: 1, day: 5))
        #expect(CircleAchievementInput.closedThrough(now: ten) == LocalDay(year: 2027, month: 1, day: 3))
        // Two hours later UTC-12 reaches the 5th: the 4th is over everywhere.
        #expect(CircleAchievementInput.closedThrough(now: ten.addingTimeInterval(2 * 3600)) == LocalDay(year: 2027, month: 1, day: 4))
    }

    @Test("Derived input: a blocked member and a deleted account never count")
    func blockedAndDeleted() throws {
        let people: [(UserID, String)] = [(T.ana, "UTC"), (T.ben, "UTC"), (T.cy, "UTC")]
        let kept = [T.ana: Array(0 ..< 10), T.ben: Array(0 ..< 10), T.cy: Array(0 ..< 10)]
        // Pretend these 10 days are in the past (the reference date is 3 December 2026).
        let now = T.monday.adding(days: 20)
        let at = MemberCalendar.startOfDay(now, timeZoneID: "UTC").addingTimeInterval(9 * 3600)
        let all = try snapshot(people, kept: kept)
        let input = CircleAchievementInput.derive(circleID: T.circleID, snapshots: [all], hidden: [], now: at)
        #expect(Set(input.members.map(\.userID)) == [T.ana, T.ben, T.cy])
        let blocked = CircleAchievementInput.derive(circleID: T.circleID, snapshots: [all], hidden: [T.ben], now: at)
        #expect(!blocked.members.contains { $0.userID == T.ben })
        let deletedOne = try snapshot(people, kept: kept, deleted: [T.cy])
        let gone = CircleAchievementInput.derive(circleID: T.circleID, snapshots: [deletedOne], hidden: [], now: at)
        #expect(!gone.members.contains { $0.userID == T.cy })
        // With both gone only one person is left: nothing unlocks.
        let solo = CircleAchievementInput.derive(circleID: T.circleID, snapshots: [deletedOne], hidden: [T.ben], now: at)
        #expect(CircleTestKit.unlockedIDs(solo).isEmpty)
        #expect(!CircleTestKit.unlockedIDs(input).isEmpty)
    }

    @Test("Member-local days: a member in UTC+13 and one in UTC-10 each keep their own date")
    func timeZones() throws {
        let people: [(UserID, String)] = [(T.ana, "Pacific/Auckland"), (T.ben, "Pacific/Honolulu")]
        let all = try snapshot(people, kept: [T.ana: Array(0 ..< 8), T.ben: Array(0 ..< 8)])
        let now = T.monday.adding(days: 30)
        let at = MemberCalendar.startOfDay(now, timeZoneID: "UTC").addingTimeInterval(9 * 3600)
        let input = CircleAchievementInput.derive(circleID: T.circleID, snapshots: [all], hidden: [], now: at)
        // Joined at start of Monday in UTC: Auckland is already on Monday (UTC+13), Honolulu is still on Sunday (UTC-10).
        let joined = Dictionary(uniqueKeysWithValues: input.members.map { ($0.userID, $0.joinedDay) })
        #expect(joined[T.ana] == T.monday)
        #expect(joined[T.ben] == T.monday.adding(days: -1))
        #expect(CircleTestKit.unlockedIDs(input).contains(.circleSteadyWeek))
    }
}

@Suite("Circle achievements: 'Everyone in' tie-break, over-achievers, weekly Together")
struct CircleReviewFixTests {
    typealias K = CircleTestKit
    typealias T = CommitmentTestKit

    private static let small = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-0000000000d1")!)
    private static let large = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-0000000000d9")!)

    @Test("'Everyone in' on a tied day goes to the smallest commitment id, whatever the order of the input (as the SQL does)")
    func everyoneTieBreak() {
        // Both commitments have their first all-kept day on day 5. The smaller id began on day 3 (span 3), the larger on day 0 (span 6).
        let smallMembers = (0 ... 2).map { K.member($0, kept: 5 ... 10, in: Self.small) }
        let largeMembers = (0 ... 2).map { K.member($0, kept: 5 ... 10, in: Self.large) }
        let smallCommitment = K.commitment(start: 3, end: 20, id: Self.small)
        let largeCommitment = K.commitment(start: 0, end: 20, id: Self.large)
        for flipped in [false, true] {
            let commitments = flipped ? [largeCommitment, smallCommitment] : [smallCommitment, largeCommitment]
            let members = flipped ? largeMembers + smallMembers : smallMembers + largeMembers
            let result = K.result(.circleEveryoneIn, K.input(members, commitments: commitments, closed: 20))
            #expect(result.unlockedOn == K.day(5))
            #expect(result.evidence?.daySpan == 3, "the smaller id decides (span 3), flipped: \(flipped)")
        }
    }

    @Test("A day at twelve times the target still counts: derived over-achievers are real members")
    func overAchiever() throws {
        let commitment = try T.commitment(
            mode: .sideBySide,
            metric: T.steps,
            daily: 10,
            rest: 0,
            start: T.monday,
            end: T.monday.adding(days: 59)
        )
        let people = [T.person(T.ana, in: commitment), T.person(T.ben, in: commitment)]
        var items: [CommitmentContribution] = []
        for offset in 0 ..< 10 {
            // Ben runs 12x his target every day (the server stores the ceiling; either way the day is kept).
            items.append(T.contribution(commitment, T.ana, T.monday.adding(days: offset), 10))
            items.append(T.contribution(commitment, T.ben, T.monday.adding(days: offset), 120))
        }
        let snapshot = CommitmentSnapshot(
            commitment: commitment, participations: people, contributions: items, names: [:], viewerRole: .member, hidden: []
        )
        let at = MemberCalendar.startOfDay(T.monday.adding(days: 30), timeZoneID: "UTC").addingTimeInterval(9 * 3600)
        let input = CircleAchievementInput.derive(circleID: T.circleID, snapshots: [snapshot], hidden: [], now: at)
        #expect(K.unlockedIDs(input).contains(.circleSteadyWeek), "the over-achiever is not ignored")
        #expect(K.result(.circleDays25, input).progress == 20)
    }

    // MARK: Weekly Together. Day 3 (Monday 4 January 2027) is a Monday: full weeks start on 3, 10, 17, 24.

    private func weekly(
        end: Int = 30, start: Int = 3, totals: [Int: Double], closed: Int = 40, target: Double = 10,
        members: [CircleAchievementInput.MemberDays]? = nil
    ) -> CircleAchievementInput {
        let commitment = K.commitment(mode: .together, start: start, end: end, weeklyTarget: target, weeklyTotals: totals)
        let kept = members ?? [K.member(0, kept: start ... end), K.member(1, kept: start ... end)]
        return K.input(kept, commitments: [commitment], closed: closed)
    }

    private static let allMet: [Int: Double] = [3: 14, 10: 14, 17: 14, 24: 14]

    @Test("Every full week met: First one together unlocks on the last day, with the commitment id")
    func weeklyComplete() {
        let result = K.result(.circleFirstCommitment, weekly(totals: Self.allMet))
        #expect(result.unlockedOn == K.day(30))
        #expect(result.commitmentID == K.commitmentID)
    }

    @Test("n-1 of n weeks met is not completed; exactly the target is met")
    func weeklyBoundary() {
        var short = Self.allMet
        short[17] = 9.99
        #expect(!K.result(.circleFirstCommitment, weekly(totals: short)).isUnlocked)
        var exact = Self.allMet
        exact[17] = 10
        #expect(K.result(.circleFirstCommitment, weekly(totals: exact)).isUnlocked)
        var missing = Self.allMet
        missing[24] = nil
        #expect(!K.result(.circleFirstCommitment, weekly(totals: missing)).isUnlocked, "a week with no total at all fell short")
    }

    @Test("A partial first or last week is never judged")
    func partialWeeks() {
        // Starts on Friday day 0 (partial 0...2) and ends on Wednesday day 33 (partial 31...33): totals only for full weeks.
        #expect(K.result(.circleFirstCommitment, weekly(end: 33, start: 0, totals: Self.allMet)).isUnlocked)
        // Ends on the Saturday before the last Sunday: the last week is partial too.
        #expect(K.result(.circleFirstCommitment, weekly(end: 29, totals: [3: 14, 10: 14, 17: 14])).isUnlocked)
    }

    @Test("Not before the end day is over everywhere, and never without a full week")
    func weeklyTiming() {
        #expect(!K.result(.circleFirstCommitment, weekly(totals: Self.allMet, closed: 29)).isUnlocked)
        #expect(K.result(.circleFirstCommitment, weekly(totals: Self.allMet, closed: 30)).isUnlocked)
        #expect(!K.result(.circleFirstCommitment, weekly(end: 11, start: 5, totals: [:])).isUnlocked, "Wed to Tue holds no full week")
        #expect(!K.result(.circleFirstCommitment, weekly(totals: Self.allMet, target: 0)).isUnlocked)
    }

    @Test("A week everybody paused is neutral; one paused member does not make it neutral")
    func weeklyPausedWeek() {
        let pause = [DaySpan(from: K.day(10), through: K.day(16))]
        let away = Array(3 ... 9) + Array(17 ... 30)
        var totals = Self.allMet
        totals[10] = 0
        let both = [K.member(0, kept: away, pauses: pause), K.member(1, kept: away, pauses: pause)]
        #expect(K.result(.circleFirstCommitment, weekly(totals: totals, members: both)).isUnlocked, "nobody expected: not judged")
        // Only B paused: A is expected that week, so it is judged, and a total of 0 falls short; met when A carried it.
        let onePaused = [K.member(0, kept: 3 ... 30), K.member(1, kept: away, pauses: pause)]
        #expect(!K.result(.circleFirstCommitment, weekly(totals: totals, members: onePaused)).isUnlocked)
        #expect(K.result(.circleFirstCommitment, weekly(totals: Self.allMet, members: onePaused)).isUnlocked)
    }

    @Test("Rest days stay inside a judged week: it is still judged on its total")
    func weeklyRestDays() {
        let rest = [5, 6, 12, 13, 19, 20, 26, 27]
        let members = [K.member(0, kept: 3 ... 30, rest: rest), K.member(1, kept: 3 ... 30, rest: rest)]
        #expect(K.result(.circleFirstCommitment, weekly(totals: Self.allMet, members: members)).isUnlocked)
        var short = Self.allMet
        short[10] = 9
        #expect(!K.result(.circleFirstCommitment, weekly(totals: short, members: members)).isUnlocked)
    }

    @Test("A member who joins mid-way does not change the bar; a solo weekly commitment unlocks nothing")
    func weeklyJoiningAndSolo() {
        let joining = [K.member(0, kept: 3 ... 30), K.member(1, kept: 17 ... 30, joined: 17)]
        #expect(K.result(.circleFirstCommitment, weekly(totals: Self.allMet, members: joining)).isUnlocked)
        #expect(!K.result(.circleFirstCommitment, weekly(totals: Self.allMet, members: [K.member(0, kept: 3 ... 30)])).isUnlocked)
    }

    @Test("Derived: a weekly Together commitment's totals come from the contributions, and a short week leaves it unfinished")
    func weeklyDerived() throws {
        let commitment = try T.commitment(
            mode: .together, metric: T.steps, target: 100, period: .weekly, daily: 10, rest: 0, start: T.monday,
            end: T.monday.adding(days: 27)
        )
        let people = [T.person(T.ana, in: commitment), T.person(T.ben, in: commitment)]
        let at = MemberCalendar.startOfDay(T.monday.adding(days: 40), timeZoneID: "UTC").addingTimeInterval(9 * 3600)
        func input(weekThree value: Double) -> CircleAchievementInput {
            var items: [CommitmentContribution] = []
            for offset in 0 ..< 28 {
                let amount: Double = (14 ..< 21).contains(offset) ? value : 10
                items.append(T.contribution(commitment, T.ana, T.monday.adding(days: offset), amount))
                items.append(T.contribution(commitment, T.ben, T.monday.adding(days: offset), amount))
            }
            let snapshot = CommitmentSnapshot(
                commitment: commitment, participations: people, contributions: items, names: [:], viewerRole: .member, hidden: []
            )
            return CircleAchievementInput.derive(circleID: T.circleID, snapshots: [snapshot], hidden: [], now: at)
        }
        let met = input(weekThree: 10)
        #expect(met.commitments.first?.weeklyTarget == 100)
        #expect(met.commitments.first?.weeklyTotals[T.monday.adding(days: 14)] == 140)
        #expect(K.result(.circleFirstCommitment, met).isUnlocked)
        // Week three below target (2 people x 7 days x 7 = 98): not completed yet, the others unaffected.
        let short = input(weekThree: 7)
        #expect(short.commitments.first?.weeklyTotals[T.monday.adding(days: 14)] == 98)
        #expect(!K.result(.circleFirstCommitment, short).isUnlocked)
    }
}

@Suite("Commitment engine: weekly Together completion")
struct WeeklyTogetherCompletionTests {
    private let monday = LocalDay(year: 2026, month: 11, day: 30)

    @Test("Full weeks are whole Monday-to-Sunday weeks inside the window")
    func fullWeeks() {
        #expect(CommitmentEngine.fullWeekStarts(startDay: monday, endDay: monday.adding(days: 27)) == (0 ..< 4)
            .map { monday.adding(days: 7 * $0) })
        // Wednesday start: the first full week is the next Monday; a Saturday end drops the last week.
        #expect(CommitmentEngine
            .fullWeekStarts(startDay: monday.adding(days: 2), endDay: monday.adding(days: 19)) == [monday.adding(days: 7)])
        #expect(CommitmentEngine.fullWeekStarts(startDay: monday, endDay: monday.adding(days: 5)).isEmpty)
        #expect(CommitmentEngine.fullWeekStarts(startDay: monday, endDay: monday.adding(days: 6)) == [monday])
    }

    @Test("The same boundaries as the SQL: end over, every judged week met, at least one week")
    func completion() {
        let weeks = Set((0 ..< 4).map { monday.adding(days: 7 * $0) })
        let met = Dictionary(uniqueKeysWithValues: weeks.map { ($0, 10.0) })
        let end = monday.adding(days: 27)
        func done(_ totals: [LocalDay: Double], expected: Set<LocalDay> = weeks, closed: LocalDay = monday.adding(days: 27)) -> Bool {
            CommitmentEngine.weeklyTogetherCompleted(
                startDay: monday, endDay: end, weeklyTarget: 10, weeklyTotals: totals, expectedWeeks: expected, closedThrough: closed
            )
        }
        #expect(done(met))
        var short = met
        short[monday.adding(days: 14)] = 9
        #expect(!done(short))
        #expect(!done(met, closed: monday.adding(days: 26)))
        #expect(done(short, expected: weeks.subtracting([monday.adding(days: 14)])), "a week nobody was expected on is neutral")
        #expect(!done(met, expected: []), "with no judged week there is nothing to complete")
    }
}
