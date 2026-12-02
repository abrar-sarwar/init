import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@MainActor
@Suite("Creating, joining and checking in to group commitments")
struct GroupCommitmentFlowTests {
    private let viewer = DevelopmentFixtures.currentUserID
    private let circle = DevelopmentFixtures.commitmentCircle.id

    private func today(_ deps: AppDependencies) -> GroupCommitmentsTodayViewModel {
        GroupCommitmentsTodayViewModel(dependencies: deps, timeZoneID: "UTC")
    }

    // MARK: Today

    @Test("Today lists the invitation apart from the commitments the viewer is in, and is visible")
    func todaySection() async {
        let model = today(.preview)
        #expect(!model.isVisible)
        await model.load()
        #expect(model.isVisible)
        #expect(model.invitations.map(\.id) == [DevelopmentFixtures.focusInvitationID])
        #expect(model.invitations.first?.invitedByName != nil)
        #expect(model.rows.count == 4 && !model.rows.contains { $0.id == DevelopmentFixtures.focusInvitationID })
        // Open ones come before ones already kept today.
        let kept = model.rows.map { $0.viewerKeptToday == true }
        #expect(kept == kept.sorted { !$0 && $1 })
    }

    @Test("Accepting turns the invitation into a row and keeps the counting choice on the device")
    func accept() async {
        let deps = AppDependencies.preview
        let model = today(deps)
        await model.load()
        let invitation = model.invitations[0]
        await model.accept(invitation, shareAmount: false, rankMe: true, countAutomatically: true)
        #expect(model.invitations.isEmpty && model.rows.contains { $0.id == invitation.id })
        #expect(await deps.groupTrackingLinks.link(for: invitation.id, user: viewer)?.source == .focusTimer)
        let snapshot = try? await deps.groupCommitments.snapshot(invitation.id, viewer: viewer)
        #expect(snapshot?.viewerParticipation(viewer)?.settings.sharing == .completionOnly)
        #expect(
            snapshot?.viewerParticipation(viewer)?.settings.competitiveConsent == false,
            "a together commitment has no ranking to agree to"
        )
    }

    @Test("Accepting by hand records no automatic source")
    func acceptByHand() async {
        let deps = AppDependencies.preview
        let model = today(deps)
        await model.load()
        let invitation = model.invitations[0]
        await model.accept(invitation, shareAmount: true, rankMe: false, countAutomatically: false)
        let link = await deps.groupTrackingLinks.link(for: invitation.id, user: viewer)
        #expect(link != nil && link?.source == nil)
        let snapshot = try? await deps.groupCommitments.snapshot(invitation.id, viewer: viewer)
        #expect(snapshot?.viewerParticipation(viewer)?.settings.sharing == .amount)
    }

    @Test("Declining removes the invitation and nothing joins")
    func decline() async {
        let deps = AppDependencies.preview
        let model = today(deps)
        await model.load()
        await model.decline(model.invitations[0])
        #expect(model.invitations.isEmpty && model.rows.count == 4)
        let states = try? await deps.groupCommitments.overviews(viewer: viewer, circleID: nil)
        #expect(states?.first { $0.id == DevelopmentFixtures.focusInvitationID }?.viewerState == .left)
    }

    @Test("One tap on Today checks in by hand once, however often it is tapped")
    func todayCheckIn() async throws {
        let deps = AppDependencies.preview
        let model = today(deps)
        await model.load()
        let reading = try #require(model.rows.first { $0.id == DevelopmentFixtures.sideBySideReadingID })
        #expect(reading.canCheckInByHand && reading.viewerKeptToday == false)
        await model.checkIn(reading)
        let after = try #require(model.rows.first { $0.id == DevelopmentFixtures.sideBySideReadingID })
        #expect(after.viewerKeptToday == true && !after.canCheckInByHand)
        await model.checkIn(reading) // a stale tap
        let snapshot = try await deps.groupCommitments.snapshot(DevelopmentFixtures.sideBySideReadingID, viewer: viewer)
        let todays = snapshot.contributions.filter { $0.userID == viewer && $0.day == DevelopmentFixtures.commitmentToday }
        #expect(todays.count == 1)
    }

    @Test("A commitment counted automatically opens instead of offering a hand check-in on Today")
    func automaticRow() async throws {
        let deps = AppDependencies.preview
        await deps.groupTrackingLinks.setLink(.init(
            commitmentID: DevelopmentFixtures.sideBySideReadingID,
            userID: viewer,
            source: .healthWorkouts
        ))
        let model = today(deps)
        await model.load()
        let reading = try #require(model.rows.first { $0.id == DevelopmentFixtures.sideBySideReadingID })
        // Workouts can't be read here (no provider): nothing is counted, so it says so and keeps the hand check-in.
        #expect(reading.canCheckInByHand && reading.sourceNotice != nil)
        // A source that is ready counts for the person: no hand check-in, no explanation.
        await deps.groupTrackingLinks.setLink(.init(
            commitmentID: DevelopmentFixtures.sideBySideReadingID, userID: viewer, source: .focusTimer
        ))
        await model.load()
        let counted = try #require(model.rows.first { $0.id == DevelopmentFixtures.sideBySideReadingID })
        #expect(!counted.canCheckInByHand && counted.sourceNotice == nil)
    }

    // MARK: Manual contributions end to end

    @Test("Checking in by hand records a contribution, totals update and a lower amount never lowers a bigger one")
    func manualContribution() async throws {
        let deps = AppDependencies.preview
        let model = GroupCommitmentViewModel(commitmentID: DevelopmentFixtures.togetherStepsID, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        let before = try #require(model.state.value?.progress.total)
        #expect(model.state.value?.canCheckInByHand == true && model.state.value?.keptToday == false)

        await model.checkIn(amount: 3000)
        let afterFirst = try #require(model.state.value?.progress.total)
        #expect(afterFirst == before + 3000)
        #expect(model.state.value?.keptToday == false, "3,000 is under the 8,000 daily target")

        await model.checkIn(amount: 2000)
        #expect(model.state.value?.progress.total == afterFirst, "a smaller amount for the same day changes nothing")

        await model.checkIn() // the day's target
        #expect(model.state.value?.progress.total == before + 8000)
        #expect(model.state.value?.keptToday == true)
    }

    @Test("A personal-only commitment records a tick, never a number")
    func personalOnlyTick() async throws {
        let deps = AppDependencies.preview
        let model = GroupCommitmentViewModel(commitmentID: DevelopmentFixtures.sleepTogetherID, dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.checkIn(amount: 9)
        let snapshot = try await deps.groupCommitments.snapshot(DevelopmentFixtures.sleepTogetherID, viewer: viewer)
        let today = try #require(snapshot.contributions.first { $0.userID == viewer && $0.day == DevelopmentFixtures.commitmentToday })
        #expect(today.value == 0 && today.completed)
        #expect(model.state.value?.keptToday == true)
    }

    @Test("A paused member can't check in")
    func paused() async {
        let model = GroupCommitmentViewModel(
            commitmentID: DevelopmentFixtures.sideBySideReadingID,
            dependencies: .preview,
            timeZoneID: "UTC"
        )
        await model.load()
        await model.setPaused(true)
        #expect(model.state.value?.canCheckInByHand == false)
        await model.checkIn()
        #expect(model.state.value?.keptToday == false)
    }

    @Test("Accepting from the detail screen declines and joins through the same store")
    func detailAnswers() async {
        let deps = AppDependencies.preview
        let declined = GroupCommitmentViewModel(commitmentID: DevelopmentFixtures.focusInvitationID, dependencies: deps, timeZoneID: "UTC")
        await declined.load()
        #expect(declined.state.value?.viewerState == .invited && declined.state.value?.canJoin == true)
        await declined.decline()
        #expect(declined.state.value?.viewerState == .left)
        await declined.join(sharing: .completionOnly, competitiveConsent: false, automaticSource: nil)
        #expect(declined.state.value?.viewerState == .joined)
        #expect(await deps.groupTrackingLinks.link(for: DevelopmentFixtures.focusInvitationID, user: viewer) != nil)
    }

    // MARK: Creating

    @Test("An owner can pick any mode and creating invites the rest of the circle")
    func ownerCreates() async throws {
        var deps = AppDependencies.preview
        // A source that grants access, so the default "by itself" can really be set up.
        deps.tracking = TrackingServices(providers: [SampleHealthTrackingProvider()])
        let model = CreateGroupCommitmentViewModel(dependencies: deps, circleID: circle, roles: [circle: .owner])
        await model.load()
        #expect(model.allowedModes == CommitmentMode.allCases && model.canCreate)
        #expect(model.draft.circleID == circle && model.draft.title == "Steps together")
        let id = try #require(await model.create())
        #expect(model.createdID == id)
        let mine = try await deps.groupCommitments.snapshot(id, viewer: viewer)
        #expect(mine.viewerParticipation(viewer)?.state == .joined)
        let member = DevelopmentFixtures.sampleMemberIDs[0]
        #expect(try await deps.groupCommitments.overviews(viewer: member, circleID: circle).first { $0.id == id }?.viewerState == .invited)
        let link = await deps.groupTrackingLinks.link(for: id, user: viewer)
        #expect(link?.source == .healthSteps, "the compatible automatic source is the default")
    }

    @Test("Choosing by hand stores a link to nothing, and a custom thing is by hand only")
    func byHand() async throws {
        let deps = AppDependencies.preview
        let model = CreateGroupCommitmentViewModel(dependencies: deps, circleID: circle, roles: [circle: .owner])
        await model.load()
        model.draft.automaticSource = nil
        let id = try #require(await model.create())
        let link = await deps.groupTrackingLinks.link(for: id, user: viewer)
        #expect(link != nil && link?.source == nil)

        let reading = CreateGroupCommitmentViewModel(dependencies: deps, circleID: circle, roles: [circle: .owner])
        await reading.load()
        reading.select(kind: .reading)
        #expect(reading.draft.automaticSource == nil && CommitmentKind.reading.automaticDescription == nil)
    }

    @Test("A plain member can start together or side by side but not a friendly competition")
    func memberCreates() async throws {
        let deps = AppDependencies.preview
        let model = CreateGroupCommitmentViewModel(dependencies: deps, circleID: circle, roles: [circle: .member])
        await model.load()
        #expect(model.allowedModes == [.together, .sideBySide])
        model.select(mode: .competitive)
        #expect(model.draft.mode == .together, "the choice is ignored")
        model.select(mode: .sideBySide)
        #expect(model.draft.mode == .sideBySide && model.canCreate)
        // Even if the draft were forced, nothing is sent.
        model.draft.select(mode: .competitive, memberCount: 3)
        #expect(model.refusal?.contains("owner or admin") == true && !model.canCreate)
        #expect(await model.create() == nil && model.createdID == nil)
        let all = try await deps.groupCommitments.commitments(viewer: viewer, circleID: circle)
        #expect(!all.contains { $0.title == "Steps showdown" })
    }

    @Test("A ranking only offers comparable things and explains a refusal kindly")
    func rankingRefusal() async {
        let model = CreateGroupCommitmentViewModel(dependencies: .preview, circleID: circle, roles: [circle: .owner])
        await model.load()
        model.draft.select(kind: .sleep, memberCount: 4)
        model.select(mode: .competitive)
        #expect(model.draft.kind == .steps && !model.kinds.contains(.sleep))
        model.select(kind: .sleep)
        #expect(model.draft.kind == .steps, "sleep isn't offered for a ranking")
        // A title that reads as weight is refused when it is created, with words fit for the person.
        model.setTitle("Lose weight fastest")
        #expect(await model.create() == nil)
        #expect(model.errorMessage?.contains("never ranks") == true)
        model.select(mode: .together)
        model.setTitle("Steps together")
        #expect(model.refusal == nil)
    }

    @Test("A circle where the viewer is only a member limits the modes; the title is kept within 60 characters")
    func otherCircle() async {
        let model = CreateGroupCommitmentViewModel(dependencies: .preview, circleID: DevelopmentFixtures.languageLearners.id)
        await model.load()
        #expect(model.allowedModes == [.together, .sideBySide])
        model.setTitle(String(repeating: "a", count: 100))
        #expect(model.draft.title.count == 60 && model.titleIsValid)
        model.setTitle("   ")
        #expect(!model.titleIsValid && !model.canCreate)
    }
}
