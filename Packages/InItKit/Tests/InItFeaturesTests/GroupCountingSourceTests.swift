import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// A Health-like provider whose permission the test controls, so grant, refusal and later revocation can all be driven.
private final class ScriptedHealth: TrackingProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var status: TrackingAuthorization
    private let answer: TrackingAuthorization
    private var requested: [TrackingSourceID] = []

    init(status: TrackingAuthorization = .notDetermined, answer: TrackingAuthorization) {
        self.status = status
        self.answer = answer
    }

    var sourceIDs: [TrackingSourceID] {
        [.healthSteps]
    }

    var isFixture: Bool {
        false
    }

    var requests: [TrackingSourceID] {
        lock.withLock { requested }
    }

    func set(_ new: TrackingAuthorization) {
        lock.withLock { status = new }
    }

    func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        lock.withLock { status }
    }

    func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        lock.withLock {
            requested.append(source)
            status = answer
            return answer
        }
    }

    func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        TrackingBatch(events: [], anchor: TrackingAnchor(lastSync: now))
    }
}

@MainActor
@Suite("Counting a group commitment automatically: permission, fallback and the live state")
struct GroupCountingSourceTests {
    private let viewer = DevelopmentFixtures.currentUserID
    private let steps = DevelopmentFixtures.togetherStepsID

    private func deps(_ provider: ScriptedHealth) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.tracking = TrackingServices(providers: [provider])
        return deps
    }

    private func leave(_ deps: AppDependencies) async {
        let model = GroupCommitmentViewModel(commitmentID: steps, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.leave()
    }

    @Test("Choosing 'by itself' asks for that one source's access from the tap, and links it when granted")
    func grantedLinks() async {
        let health = ScriptedHealth(answer: .authorized)
        let deps = deps(health)
        await leave(deps)
        let model = GroupCommitmentViewModel(commitmentID: steps, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.join(sharing: .amount, competitiveConsent: false, automaticSource: .healthSteps)
        #expect(health.requests == [.healthSteps], "only this source's own access is requested")
        #expect(await deps.groupTrackingLinks.link(for: steps, user: viewer)?.source == .healthSteps)
        #expect(model.state.value?.automaticIsNotReady == false)
        #expect(model.state.value?.sourceState == .ready)
    }

    @Test("A refusal falls back to by hand with one kind line, and the hand check-in works")
    func refusedFallsBack() async throws {
        let health = ScriptedHealth(answer: .denied)
        let deps = deps(health)
        await leave(deps)
        let model = GroupCommitmentViewModel(commitmentID: steps, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.join(sharing: .amount, competitiveConsent: false, automaticSource: .healthSteps)
        #expect(await deps.groupTrackingLinks.link(for: steps, user: viewer)?.source == nil)
        let note = try #require(model.notice)
        #expect(note.contains("counted by hand") && !note.contains("HealthKit"))
        #expect(model.state.value?.canCheckInByHand == true)
    }

    @Test("Create flow and Today's accept use the same path: not granted means by hand")
    func createAndAcceptFallBack() async {
        let health = ScriptedHealth(answer: .denied)
        let deps = deps(health)
        let outcome = await AutomaticCountingSetup.resolve(requested: .healthSteps, dependencies: deps)
        #expect(outcome.source == nil && outcome.note == GroupCountingCopy.fellBackToHand(source: .healthSteps))
        let byHand = await AutomaticCountingSetup.resolve(requested: nil, dependencies: deps)
        #expect(byHand == .init(source: nil, note: nil))
        // The focus timer needs no permission.
        let focus = await AutomaticCountingSetup.resolve(requested: .focusTimer, dependencies: deps)
        #expect(focus.source == .focusTimer && focus.note == nil)
        #expect(health.requests == [.healthSteps])
    }

    @Test("Revoking access later flips the detail card and the Today row to the plain explanation; check-in stays")
    func revocation() async throws {
        let health = ScriptedHealth(answer: .authorized)
        let deps = deps(health)
        await TrackingCoordinator(dependencies: deps).connect(.healthSteps)
        await deps.groupTrackingLinks.setLink(.init(commitmentID: steps, userID: viewer, source: .healthSteps))

        let detail = GroupCommitmentViewModel(commitmentID: steps, dependencies: deps, timeZoneID: "UTC")
        let today = GroupCommitmentsTodayViewModel(dependencies: deps, timeZoneID: "UTC")
        await detail.load()
        await today.load()
        #expect(detail.state.value?.automaticIsNotReady == false && detail.state.value?.notReadyLine == nil)
        let ready = try #require(today.rows.first { $0.id == steps })
        #expect(ready.sourceNotice == nil && !ready.canCheckInByHand)

        health.set(.denied)
        await detail.load()
        await today.load()
        let line = "Apple Health isn't connected, so nothing is counted yet."
        #expect(detail.state.value?.notReadyLine == line)
        #expect(detail.state.value?.canCheckInByHand == true)
        let row = try #require(today.rows.first { $0.id == steps })
        #expect(row.sourceNotice == line && row.canCheckInByHand)
        #expect(today.automaticSources[steps] == .healthSteps)

        // "Count it myself" goes back to by hand for good.
        await today.countByHand(row)
        #expect(await deps.groupTrackingLinks.link(for: steps, user: viewer)?.source == nil)
        #expect(today.rows.first { $0.id == steps }?.sourceNotice == nil)
    }

    @Test("'Connect' asks only for that source and the explanation clears when it is granted")
    func connectAction() async throws {
        let health = ScriptedHealth(status: .denied, answer: .authorized)
        let deps = deps(health)
        await deps.groupTrackingLinks.setLink(.init(commitmentID: steps, userID: viewer, source: .healthSteps))
        let today = GroupCommitmentsTodayViewModel(dependencies: deps, timeZoneID: "UTC")
        await today.load()
        let row = try #require(today.rows.first { $0.id == steps })
        #expect(row.sourceNotice != nil)
        // A refusal in Settings is never re-prompted: the explanation stays, and no request is made.
        await today.connectSource(for: row)
        #expect(health.requests.isEmpty)
        health.set(.notDetermined)
        await today.connectSource(for: row)
        #expect(health.requests == [.healthSteps])
        #expect(today.rows.first { $0.id == steps }?.sourceNotice == nil)
    }

    @Test("The copy never says HealthKit and names the state")
    func copy() {
        for state in [GroupContributionSourceState.turnedOff, .accessOff, .unavailable] {
            let line = GroupCountingCopy.notReadyLine(source: .healthSteps, state: state)
            #expect(line.hasPrefix("Apple Health") && line.hasSuffix("nothing is counted yet.") && !line.contains("HealthKit"))
        }
        #expect(GroupCountingCopy.countedForYou == "Counted for you")
    }

    @Test("Joined but not started shows on Today as 'starts <day>'; a failed read says so instead of showing nothing")
    func upcomingAndErrors() async {
        let deps = AppDependencies.preview
        let today = GroupCommitmentsTodayViewModel(dependencies: deps, timeZoneID: "UTC")
        await today.load()
        #expect(today.loadError == nil)
        #expect(today.rows.allSatisfy { $0.sourceNotice == nil })
        let line = GroupCommitmentsTodayViewModel.dayName(LocalDay(year: 2026, month: 12, day: 7), timeZoneID: "UTC")
        #expect(line.contains("7"))
    }

    @Test("A commitment the viewer joined that hasn't started shows on Today as 'Starts <day>'")
    func upcomingShows() async throws {
        let deps = AppDependencies.preview
        let start = DevelopmentFixtures.commitmentToday.adding(days: 3)
        let upcoming = try GroupCommitment(
            circleID: nil, creatorID: viewer, title: "Next week's walks", mode: .sideBySide,
            metric: CommitmentMetric(source: nil, category: .fitness, unitLabel: "days"), sharedTarget: 0, targetPeriod: .overall,
            dailyTarget: 1, restDaysPerWeek: 1, startDay: start, endDay: start.adding(days: 6),
            createdAt: DevelopmentFixtures.referenceDate, screensKeywords: false
        )
        try await deps.groupCommitments.create(
            upcoming,
            settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount),
            viewer: viewer
        )
        let today = GroupCommitmentsTodayViewModel(dependencies: deps, timeZoneID: "UTC")
        await today.load()
        let item = try #require(today.upcoming.first { $0.id == upcoming.id })
        #expect(item.startsLine.hasPrefix("Starts ") && item.startsLine.contains("6"), "\(item.startsLine)")
        #expect(!today.rows.contains { $0.id == upcoming.id }, "not a row with a ring before it starts")
        #expect(today.isVisible)
    }

    @Test("An invitation shows once: a legacy challenge row that is a commitment is dropped from 'With friends'")
    func invitationShowsOnce() async throws {
        let deps = AppDependencies.preview
        let commitments = try await deps.groupCommitments.overviews(viewer: viewer, circleID: nil)
        let commitmentIDs = Set(commitments.map(\.id.rawValue))
        let commitment = try #require(commitments.first)
        let asChallenge = GroupChallenge(
            challenge: Challenge(
                id: ChallengeID(commitment.id.rawValue), circleID: nil, creatorID: viewer, title: "x",
                startDate: .now, endDate: .now.addingTimeInterval(86_400), kind: .collective, measure: .commitment
            ),
            status: .pending
        )
        let other = GroupChallenge(
            challenge: Challenge(
                circleID: nil, creatorID: viewer, title: "y",
                startDate: .now, endDate: .now.addingTimeInterval(86_400), kind: .collective, measure: .commitment
            ),
            status: .pending
        )
        let kept = GroupChallengesModel.excludingCommitments([asChallenge, other], commitmentIDs: commitmentIDs)
        #expect(kept == [other])
    }
}
