import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@MainActor
@Suite("Group commitment and circle activity view models")
struct GroupCommitmentFeatureTests {
    private let viewer = DevelopmentFixtures.currentUserID

    private func dependencies() -> AppDependencies {
        .preview
    }

    @Test("The detail loads progress per mode with the viewer's own controls")
    func detailLoads() async throws {
        let model = GroupCommitmentViewModel(
            commitmentID: DevelopmentFixtures.togetherStepsID,
            dependencies: dependencies(),
            timeZoneID: "UTC"
        )
        await model.load()
        let detail = try #require(model.state.value)
        #expect(detail.commitment.mode == .together)
        #expect((detail.progress.total ?? 0) > 0 && detail.progress.fraction > 0)
        #expect(detail.viewerIsIn && detail.canInvite && detail.canEnd) // the sample user owns the circle
        #expect(!detail.canJoin)
        // A member who shares done-or-not only is never shown with an amount, to anyone but themselves.
        let hidden = detail.progress.members.filter { !$0.isViewer && $0.amount == nil }
        #expect(!hidden.isEmpty)
    }

    @Test("Personal-only commitments show kept days, never a number")
    func personalOnlyDetail() async throws {
        let model = GroupCommitmentViewModel(
            commitmentID: DevelopmentFixtures.sleepTogetherID,
            dependencies: dependencies(),
            timeZoneID: "UTC"
        )
        await model.load()
        let detail = try #require(model.state.value)
        #expect(detail.progress.totalCountsKeptDays)
        #expect(detail.progress.members.allSatisfy { $0.amount == nil })
        #expect(GroupCommitmentFormatter.headline(detail.progress, commitment: detail.commitment).contains("days kept together"))
    }

    @Test("The competitive screen ranks only people who agreed")
    func competitiveDetail() async throws {
        let model = GroupCommitmentViewModel(
            commitmentID: DevelopmentFixtures.competitiveStepsID,
            dependencies: dependencies(),
            timeZoneID: "UTC"
        )
        await model.load()
        let ranking = try #require(model.state.value?.progress.ranking)
        #expect(ranking.count == 2 && ranking.first?.rank == 1)
    }

    @Test("Counting by hand can be undone: the way back to automatic counting after a sign-out dropped the link")
    func countAutomaticallyAgain() async throws {
        let deps = dependencies()
        let model = GroupCommitmentViewModel(commitmentID: DevelopmentFixtures.togetherStepsID, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.countByHand()
        #expect(await deps.groupTrackingLinks.link(for: DevelopmentFixtures.togetherStepsID, user: viewer)?.source == nil)
        #expect(model.state.value?.countsByHand == true)
        await model.countAutomatically()
        #expect(await deps.groupTrackingLinks.link(for: DevelopmentFixtures.togetherStepsID, user: viewer)?.source == .healthSteps)
        #expect(model.state.value?.countsByHand == false)
    }

    @Test("Pause, rest day, sharing, leave and rejoin go through the store and refresh the screen")
    func controls() async {
        let deps = dependencies()
        let model = GroupCommitmentViewModel(commitmentID: DevelopmentFixtures.sideBySideReadingID, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.setPaused(true)
        #expect(model.state.value?.viewerState == .paused)
        await model.setPaused(false)
        #expect(model.state.value?.viewerState == .joined)
        let tomorrow = DevelopmentFixtures.commitmentToday.adding(days: 1)
        await model.setRestDay(tomorrow, isRest: true)
        #expect(model.state.value?.viewerParticipation?.restDays == [tomorrow])
        await model.setSharing(.amount)
        #expect(model.state.value?.viewerParticipation?.settings.sharing == .amount)
        await model.setHidesName(true)
        #expect(model.state.value?.viewerParticipation?.hidesName == true)
        await model.leave()
        #expect(model.state.value?.viewerState == .left && model.state.value?.canJoin == true)
        await model.join(sharing: .completionOnly, competitiveConsent: false)
        #expect(model.state.value?.viewerState == .joined)
    }

    @Test("Encouragement is capped, and the cap is explained kindly")
    func encouragement() async {
        let model = GroupCommitmentViewModel(
            commitmentID: DevelopmentFixtures.togetherStepsID,
            dependencies: dependencies(),
            timeZoneID: "UTC"
        )
        await model.load()
        let other = DevelopmentFixtures.sampleMemberIDs[0]
        await model.encourage(other, preset: .keepGoing)
        #expect(model.notice == nil && model.encouraged.contains(other))
        await model.encourage(other, preset: .proudOfYou)
        #expect(model.notice?.contains("Tomorrow") == true)
    }

    @Test("A cheer the server accepted is reported once to the achievement engine; a refused one is not")
    func encouragementReachesTheAchievementLedger() async {
        let deps = dependencies()
        let model = GroupCommitmentViewModel(commitmentID: DevelopmentFixtures.togetherStepsID, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        let other = DevelopmentFixtures.sampleMemberIDs[0]
        func cheers() async -> Int {
            await deps.achievementLedger.ledger(for: deps.currentUserID).events.count {
                if case .encouragementSent = $0.payload {
                    true
                } else {
                    false
                }
            }
        }
        #expect(await cheers() == 0)
        await model.encourage(other, preset: .keepGoing)
        #expect(await cheers() == 1)
        await model.encourage(other, preset: .proudOfYou) // refused: already cheered today
        #expect(await cheers() == 1)
    }

    @Test("A commitment the viewer can't see fails gently")
    func notAvailable() async {
        let model = GroupCommitmentViewModel(commitmentID: GroupCommitmentID(), dependencies: dependencies(), timeZoneID: "UTC")
        await model.load()
        if case .failed = model.state {} else {
            Issue.record("expected a failed state")
        }
    }

    @Test("The feed loads, reactions toggle on others' events, and opening it marks it read")
    func feed() async throws {
        let deps = dependencies()
        let circleID = DevelopmentFixtures.commitmentCircle.id
        let model = CircleActivityFeedViewModel(circleID: circleID, dependencies: deps)
        #expect(try await deps.circleActivity
            .unreadCounts(viewer: viewer)[circleID] == 2) // the milestone and the achievement since the sample read mark
        await model.load()
        let items = try #require(model.state.value)
        #expect(items.count == 5)
        let other = try #require(items.first { $0.event.actorID == DevelopmentFixtures.sampleMemberIDs[0] })
        await model.toggle(.fire, on: other)
        #expect(model.state.value?.first { $0.id == other.id }?.viewerReactions.contains(.fire) == true)
        try await model.toggle(.fire, on: #require(model.state.value?.first { $0.id == other.id }))
        #expect(model.state.value?.first { $0.id == other.id }?.viewerReactions.contains(.fire) == false)
        await model.markRead()
        #expect(try await deps.circleActivity.unreadCounts(viewer: viewer)[circleID] == 0)
    }

    @Test("Feed sentences say only what the event carries")
    func sentences() {
        let circleID = DevelopmentFixtures.commitmentCircle.id
        let c = DevelopmentFixtures.sampleGroupCommitments
        let joined = ActivityFeedItem(
            event: .memberJoined(circleID: circleID, member: DevelopmentFixtures.sampleMemberIDs[0], at: DevelopmentFixtures.referenceDate),
            actorName: "Maya", reactionCounts: [:], viewerReactions: []
        )
        #expect(CircleActivityText.sentence(for: joined, viewer: viewer) == "Maya joined the circle")
        let milestone = ActivityFeedItem(
            event: .milestone(c[0], circleID: circleID, percent: 75, periodStart: nil, at: DevelopmentFixtures.referenceDate),
            actorName: nil, reactionCounts: [:], viewerReactions: []
        )
        #expect(CircleActivityText.sentence(for: milestone, viewer: viewer) == "The circle reached 75% of “70,000 steps this week”")
        // A personal-only commitment's name never reaches the sentence.
        let sleep = ActivityFeedItem(
            event: .memberCompleted(
                c[3],
                circleID: circleID,
                member: viewer,
                day: DevelopmentFixtures.commitmentToday,
                at: DevelopmentFixtures.referenceDate
            ),
            actorName: nil, reactionCounts: [:], viewerReactions: []
        )
        #expect(CircleActivityText.sentence(for: sleep, viewer: viewer) == "You kept a commitment")
        for kind in CircleActivityKind.allCases {
            #expect(!CircleActivityText.symbol(for: kind).isEmpty)
        }
    }

    @Test("Preferences save and the feed honours hidden kinds")
    func preferences() async {
        let deps = dependencies()
        let model = CircleActivityFeedViewModel(circleID: DevelopmentFixtures.commitmentCircle.id, dependencies: deps)
        await model.load()
        await model.setLevel(.muted)
        #expect(model.preference.level == .muted)
        await model.setKind(.memberJoined, shown: false)
        #expect(model.state.value?.contains { $0.event.kind == .memberJoined } == false)
        await model.setSharing(.achievementUnlocked, shared: false)
        #expect(model.preference.unsharedKinds == [.achievementUnlocked])
    }

    @Test("Today's summary lists the circle with its commitments, news and unread, and ranks the circles that need you first")
    func todaySummary() async throws {
        let deps = dependencies()
        let provider = CircleTodaySummaryProvider(dependencies: deps)
        let all = await provider.summaries()
        let circle = try #require(all.first { $0.circleID == DevelopmentFixtures.commitmentCircle.id })
        #expect(circle.activeCommitments.count == 4)
        #expect(circle.unreadCount == 2)
        #expect(circle.recentAccomplishments.count == 3)
        #expect(circle.dailyProgress != nil)
        let ranked = await provider.mostRelevant(limit: 1)
        #expect(ranked.first?.circleID == circle.circleID)
        let model = CircleTodaySummaryViewModel(dependencies: deps)
        await model.load()
        #expect(model.state.value?.isEmpty == false)
    }

    @Test("Formatting is plain")
    func formatting() {
        let c = DevelopmentFixtures.sampleGroupCommitments[0]
        #expect(GroupCommitmentFormatter.amount(8000, unit: "steps") == "8,000 steps")
        #expect(GroupCommitmentFormatter.percent(0.456) == "46%")
        let start = MemberCalendar.startOfDay(c.startDay, timeZoneID: "UTC").addingTimeInterval(3600)
        #expect(GroupCommitmentFormatter.timeLine(c, now: start, timeZoneID: "UTC") == "6 days left")
    }
}
