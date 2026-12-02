import Foundation
import InItCore
import Testing

@Suite("Group challenges")
struct GroupChallengeTests {
    private let me = UserID()
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    private func challenge(
        _ measure: ChallengeMeasure = .duration,
        kind: ChallengeKind = .collective,
        target: Double = 10 * 3600
    ) -> Challenge {
        Challenge(
            circleID: nil, creatorID: me, title: "Study sprint", startDate: start, endDate: start.addingTimeInterval(14 * 86_400),
            kind: kind, measure: measure, target: target, categories: [.education]
        )
    }

    private func goal(_ category: GoalCategory = .education, _ metric: GoalMetric = .duration) -> Goal {
        Goal(
            ownerID: me,
            title: "Study",
            category: category,
            target: GoalTarget(metric: metric, value: 3600, cadence: .daily),
            createdAt: start
        )
    }

    @Test("Contributions come from matching goals inside the dates, once per entry, and never from Apple Health")
    func contributions() {
        let study = goal()
        let reading = goal(.reading, .count(unitLabel: "pages"))
        let inside = ProgressEntry(goalID: study.id, value: 1800, recordedAt: start.addingTimeInterval(3600))
        let health = ProgressEntry(goalID: study.id, value: 900, recordedAt: start.addingTimeInterval(7200), source: .healthKit)
        let before = ProgressEntry(goalID: study.id, value: 600, recordedAt: start.addingTimeInterval(-60))
        let future = ProgressEntry(goalID: study.id, value: 600, recordedAt: start.addingTimeInterval(5 * 86_400))
        let otherGoal = ProgressEntry(goalID: reading.id, value: 20, recordedAt: start.addingTimeInterval(3600))
        let result = GroupChallengeRules.contributions(
            to: challenge(), goals: [study, reading],
            entries: [study.id: [inside, inside, health, before, future], reading.id: [otherGoal]],
            now: start.addingTimeInterval(86_400)
        )
        #expect(result == [GroupChallengeContribution(
            entryID: inside.id,
            amount: 1800,
            recordedAt: max(GroupChallengeRules.utc.startOfDay(for: inside.recordedAt), start)
        )])
        // Sessions count one per entry, whatever each measured.
        let sessions = GroupChallengeRules.contributions(
            to: challenge(.sessions(unitLabel: "sessions"), target: 10), goals: [study], entries: [study.id: [inside]],
            now: start.addingTimeInterval(86_400)
        )
        #expect(sessions.map(\.amount) == [1])
    }

    @Test("An automatic goal that is not shared, or a personal-only source, contributes nothing; times are rounded to the day")
    func policyAndRounding() {
        var gym = goal(.fitness, .count(unitLabel: "visits"))
        gym.tracking = .automaticWhenAuthorized
        gym.trackingSource = .gymAttendance
        let visit = ProgressEntry(goalID: gym.id, value: 1, recordedAt: start.addingTimeInterval(3 * 3600 + 17 * 60), source: .location)
        let sessions = challenge(.sessions(unitLabel: "visits"), target: 10)
        let unshared = GroupChallengeRules.contributions(
            to: sessions.withCategories([]), goals: [gym], entries: [gym.id: [visit]], now: start.addingTimeInterval(86_400)
        )
        #expect(unshared.isEmpty, "no consent, no upload")
        gym.sharesProgress = true
        let shared = GroupChallengeRules.contributions(
            to: sessions.withCategories([]), goals: [gym], entries: [gym.id: [visit]], now: start.addingTimeInterval(86_400)
        )
        #expect(shared.count == 1)
        #expect(shared[0].recordedAt != visit.recordedAt, "the visit's end time is not sent")
        #expect(shared[0].recordedAt == max(GroupChallengeRules.utc.startOfDay(for: visit.recordedAt), start))
        var sleep = gym
        sleep.trackingSource = .healthSleep
        #expect(GroupChallengeRules.contributions(
            to: sessions.withCategories([]), goals: [sleep], entries: [sleep.id: [visit]], now: start.addingTimeInterval(86_400)
        ).isEmpty)
    }

    @Test("Collective progress and milestones come only from real totals")
    func collective() {
        let standings = [
            GroupChallengeStanding(userID: me, displayName: "Me", total: 3 * 3600, joinedAt: start),
            GroupChallengeStanding(userID: UserID(), displayName: "Sam", total: 2 * 3600, joinedAt: start),
        ]
        #expect(GroupChallengeRules.collectiveFraction(challenge(), standings: standings) == 0.5)
        #expect(GroupChallengeRules.milestonesReached(challenge(), standings: standings) == [0.25, 0.5])
        #expect(GroupChallengeRules.collectiveFraction(challenge(kind: .parallel), standings: standings) == nil)
        #expect(GroupChallengeRules.milestonesReached(challenge(), standings: []).isEmpty, "nothing is reached with nothing done")
    }

    @Test("Milo's ideas follow the request, never suggest a sensitive area, and are only drafts")
    func ideas() throws {
        #expect(GroupChallengeIdeas.isRequest("Give me and my friends a challenge"))
        #expect(GroupChallengeIdeas.isRequest("Help our Circle become more productive"))
        #expect(GroupChallengeIdeas.isRequest("Create a study challenge for finals"))
        #expect(!GroupChallengeIdeas.isRequest("Plan my day"))
        let coding = GroupChallengeIdeas.proposals(for: "Make a 30-day coding challenge", interests: [], friendCount: 3)
        #expect(coding.first?.category == .programming && coding.first?.days == 30)
        let finals = GroupChallengeIdeas.proposals(for: "Create a study challenge for finals", interests: [], friendCount: 2)
        #expect(finals.first?.category == .education && finals.first?.days == 14)
        let weekend = GroupChallengeIdeas.proposals(
            for: "Suggest a challenge we can finish this weekend",
            interests: [.reading],
            friendCount: 1
        )
        #expect(weekend.first?.days == 2 && weekend.first?.category == .reading, "the person's own interests come next")
        for idea in coding + finals + weekend {
            #expect(!idea.category.isSensitiveByDefault)
            let draft = idea.draft(creator: me, now: start, calendar: Calendar(identifier: .gregorian))
            #expect(throws: Never.self) { try ChallengePolicy.validate(draft, circle: nil) }
            #expect(draft.circleID == nil && draft.creatorID == me)
        }
    }

    @Test("Milo answers a group request with a challenge draft, and a different one when asked for another")
    func miloReplies() async throws {
        let milo = RuleBasedMiloProvider()
        var context = MiloContext(displayName: "Sam Rivera", interests: [.programming], goals: [], now: start)
        context.friendCount = 3
        let first = try await milo.reply(to: "Give me and my friends a challenge", history: [], context: context)
        let idea = try #require(first.challengeProposal)
        #expect(first.proposal == nil, "a challenge draft, not a personal goal")
        let history = [MiloChatMessage(role: .milo, text: first.text, challengeProposal: idea)]
        let second = try await milo.reply(to: "Suggest another challenge for me and my friends", history: history, context: context)
        #expect(try #require(second.challengeProposal).id != idea.id)
    }
}

private extension Challenge {
    func withCategories(_ categories: [GoalCategory]) -> Challenge {
        var copy = self
        copy.categories = categories
        return copy
    }
}
