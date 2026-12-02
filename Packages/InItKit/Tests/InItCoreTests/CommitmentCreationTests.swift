import Foundation
import InItFixtures
import Testing
@testable import InItCore

@Suite("Creating group commitments: permissions, defaults and refusals")
struct CommitmentCreationTests {
    typealias K = CommitmentTestKit

    private static let roles: [CircleMembershipRole?] = [.owner, .admin, .member, nil]

    @Test("Permission matrix by role and mode")
    func matrix() {
        let expected: [(CircleMembershipRole?, CommitmentMode, Bool)] = [
            (.owner, .together, true), (.owner, .sideBySide, true), (.owner, .competitive, true),
            (.admin, .together, true), (.admin, .sideBySide, true), (.admin, .competitive, true),
            (.member, .together, true), (.member, .sideBySide, true), (.member, .competitive, false),
            (nil, .together, false), (nil, .sideBySide, false), (nil, .competitive, false),
        ]
        for (role, mode, allowed) in expected {
            #expect(CommitmentCreationPolicy.canCreate(mode, role: role) == allowed, "\(String(describing: role)) \(mode)")
            #expect((CommitmentCreationPolicy.refusal(for: mode, role: role) == nil) == allowed)
        }
        #expect(CommitmentCreationPolicy.allowedModes(role: .member) == [.together, .sideBySide])
        #expect(CommitmentCreationPolicy.allowedModes(role: .admin) == CommitmentMode.allCases)
        #expect(CommitmentCreationPolicy.refusal(for: .competitive, role: .member)?.contains("owner or admin") == true)
    }

    @Test("A draft built for a member can't be a friendly competition, and says so kindly")
    func draftPermission() throws {
        var draft = CommitmentDraft(circleID: K.circleID, today: K.today)
        draft.select(mode: .competitive, memberCount: 4)
        #expect(draft.refusal(role: .member)?.contains("owner or admin") == true)
        #expect(throws: GroupCommitmentError.notAllowed) { _ = try draft.build(creator: K.ana, role: .member, now: K.now) }
        let built = try draft.build(creator: K.owner, role: .admin, now: K.now)
        #expect(built.mode == .competitive && built.metric.source == .healthSteps)
    }

    @Test("Defaults make a valid commitment in a few taps")
    func defaults() throws {
        let draft = CommitmentDraft(circleID: K.circleID, today: K.today, memberCount: 4)
        #expect(draft.mode == .together && draft.kind == .steps)
        #expect(draft.title == "Steps together" && !draft.titleEdited)
        #expect(draft.dailyTarget == 8000 && draft.targetPeriod == .weekly)
        #expect(draft.sharedTarget == 224_000, "8,000 steps for each of four people for a week")
        #expect(draft.startDay == K.today && draft.endDay == K.today.adding(days: 27))
        #expect(draft.restDaysPerWeek == 1 && draft.sharing == .completionOnly && !draft.competitiveConsent)
        #expect(draft.automaticSource == .healthSteps, "the compatible automatic source is offered first")
        let commitment = try draft.build(creator: K.owner, role: .member, now: K.now)
        #expect(commitment.title == "Steps together" && commitment.sharedTarget == 224_000 && commitment.restDaysPerWeek == 1)
        #expect(draft.participationSettings.sharing == .completionOnly && !draft.participationSettings.competitiveConsent)
    }

    @Test("Switching mode or kind keeps the suggested title fresh until the person edits it")
    func titles() {
        var draft = CommitmentDraft(circleID: K.circleID, today: K.today)
        draft.select(mode: .sideBySide, memberCount: 3)
        #expect(draft.title == "Steps side by side")
        draft.select(kind: .reading, memberCount: 3)
        #expect(draft.title == "Reading side by side" && draft.automaticSource == nil)
        draft.title = "Read before bed"
        draft.titleEdited = true
        draft.select(kind: .focus, memberCount: 3)
        #expect(draft.title == "Read before bed")
    }

    @Test("Ranking only offers things that are safe to compare, and refuses the rest with a reason")
    func rankingKinds() throws {
        let rankable = CommitmentKind.options(for: .competitive)
        #expect(rankable.contains(.steps) && rankable.contains(.workouts) && rankable.contains(.distance))
        for refused in [CommitmentKind.sleep, .reading, .byHand, .focus, .mindful, .exerciseMinutes] {
            #expect(!rankable.contains(refused), "\(refused.title) must not be offered for ranking")
            #expect(refused.rankingExplanation != nil)
        }
        #expect(CommitmentKind.sleep.isTickOnly && !CommitmentKind.steps.isTickOnly)
        #expect(CommitmentKind.sleep.rankingExplanation?.contains("harm") == true)
        #expect(CommitmentKind.options(for: .together).count == CommitmentKind.all.count)

        var draft = CommitmentDraft(circleID: K.circleID, today: K.today, mode: .together, kind: .sleep)
        draft.select(mode: .competitive, memberCount: 3)
        #expect(draft.kind == .steps, "moving to a ranking leaves the sensitive kind behind")
        // Forcing it anyway is still refused when the commitment is built.
        draft.kind = .sleep
        #expect(throws: GroupCommitmentError.self) { _ = try draft.build(creator: K.owner, role: .owner, now: K.now) }
    }

    @Test("A title that reads as weight, food or sleep is never ranked, but can be done together")
    func titleScreen() throws {
        var draft = CommitmentDraft(circleID: K.circleID, today: K.today, mode: .competitive)
        draft.title = "Lose weight fastest"
        #expect(throws: GroupCommitmentError.self) { _ = try draft.build(creator: K.owner, role: .owner, now: K.now) }
        draft.select(mode: .together, memberCount: 3)
        draft.title = "Lose weight together"
        let together = try draft.build(creator: K.owner, role: .owner, now: K.now)
        #expect(together.metric.tags.contains(.weightLoss) && together.metric.sharing == .personalOnly)
    }

    @Test("Personal-only kinds become tick-only and share done or not done")
    func tickOnly() throws {
        var draft = CommitmentDraft(circleID: K.circleID, today: K.today, mode: .together, kind: .sleep)
        draft.sharing = .amount
        #expect(draft.participationSettings.sharing == .completionOnly)
        #expect(try draft.build(creator: K.owner, role: .member, now: K.now).metric.sharing == .personalOnly)
    }

    @Test("Consent to be ranked implies sharing amounts, and only exists in a competition")
    func consent() {
        var draft = CommitmentDraft(circleID: K.circleID, today: K.today, mode: .competitive)
        draft.competitiveConsent = true
        #expect(draft.participationSettings.competitiveConsent && draft.participationSettings.sharing == .amount)
        draft.select(mode: .together, memberCount: 3)
        #expect(!draft.competitiveConsent && !draft.participationSettings.competitiveConsent)
    }

    @Test("Dates are kept sensible")
    func dates() {
        var draft = CommitmentDraft(circleID: K.circleID, today: K.today)
        draft.endDay = K.today.adding(days: -1)
        #expect(throws: GroupCommitmentError.invalidDates) { _ = try draft.build(creator: K.owner, role: .owner, now: K.now) }
        draft.endDay = K.today.adding(days: 400)
        #expect(throws: GroupCommitmentError.invalidDates) { _ = try draft.build(creator: K.owner, role: .owner, now: K.now) }
    }
}

@Suite("Invitations: created with the commitment, answered, asked again")
struct CommitmentInvitationTests {
    typealias K = CommitmentTestKit

    private static func environment(
        roles: [UserID: CircleMembershipRole] = [K.owner: .owner, K.ana: .member, K.ben: .member, K.cy: .member],
        blocked: Set<UserID> = []
    ) -> CommitmentEnvironment {
        CommitmentEnvironment(
            role: { user, circle in circle == K.circleID ? roles[user] : nil },
            hidden: { viewer in viewer == K.ana ? blocked : (blocked.contains(viewer) ? [K.ana] : []) },
            name: { ["Owen", "Ana", "Ben", "Cy"][[K.owner, K.ana, K.ben, K.cy].firstIndex(of: $0) ?? 0] },
            now: { K.now },
            circleMembers: { circle in circle == K.circleID ? roles.keys.sorted { $0.description < $1.description } : [] }
        )
    }

    private func draft(_ mode: CommitmentMode = .together) -> CommitmentDraft {
        CommitmentDraft(circleID: K.circleID, today: K.today, memberCount: 4, mode: mode)
    }

    @Test("A member's commitment invites everyone else in the circle except people blocked with them")
    func invitesTheCircle() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment(blocked: [K.cy]))
        let c = try draft().build(creator: K.ana, role: .member, now: K.now)
        try await repo.create(c, settings: draft().participationSettings, viewer: K.ana)

        let owner = try await repo.overviews(viewer: K.owner, circleID: K.circleID)
        #expect(owner.map(\.viewerState) == [.invited] && owner.first?.invitedByName == "Ana" && owner.first?.isInvitation == true)
        #expect(try await repo.overviews(viewer: K.ben, circleID: K.circleID).first?.viewerState == .invited)
        let mine = try await repo.overviews(viewer: K.ana, circleID: K.circleID)
        #expect(mine.first?.viewerState == .joined && mine.first?.isInvitation == false)
        // Blocked: never invited, never sees it.
        #expect(try await repo.overviews(viewer: K.cy, circleID: K.circleID).isEmpty)
        await #expect(throws: GroupCommitmentError.notFound) { _ = try await repo.snapshot(c.id, viewer: K.cy) }
    }

    @Test("Accepting joins with the chosen sharing; ranking consent is only what was asked for")
    func accept() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment())
        var asked = draft(.competitive)
        asked.competitiveConsent = true
        let c = try asked.build(creator: K.owner, role: .owner, now: K.now)
        try await repo.create(c, settings: asked.participationSettings, viewer: K.owner)

        try await repo.join(
            c.id,
            settings: ParticipationSettings(timeZoneID: "UTC", sharing: .completionOnly, competitiveConsent: false),
            viewer: K.ana
        )
        try await repo.join(
            c.id,
            settings: ParticipationSettings(timeZoneID: "UTC", sharing: .completionOnly, competitiveConsent: true),
            viewer: K.ben
        )
        let snapshot = try await repo.snapshot(c.id, viewer: K.owner)
        let ana = try #require(snapshot.viewerParticipation(K.ana))
        let ben = try #require(snapshot.viewerParticipation(K.ben))
        #expect(ana.state == .joined && !ana.settings.competitiveConsent && ana.settings.sharing == .completionOnly)
        #expect(ben.state == .joined && ben.settings.competitiveConsent && ben.settings.sharing == .amount)
        #expect(try await repo.overviews(viewer: K.cy, circleID: K.circleID).first?.viewerState == .invited, "unanswered stays invited")
    }

    @Test("Decline, then an admin asks again; leaving works the same; a removed member can't come back")
    func declineAndReinvite() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment())
        let c = try draft(.sideBySide).build(creator: K.owner, role: .owner, now: K.now)
        try await repo.create(c, settings: draft(.sideBySide).participationSettings, viewer: K.owner)

        try await repo.decline(c.id, viewer: K.ana)
        #expect(try await repo.overviews(viewer: K.ana, circleID: nil).first?.isInvitation == false)
        await #expect(throws: GroupCommitmentError.invalidTransition) { try await repo.decline(c.id, viewer: K.ana) }
        // A plain member can't ask again; an admin can.
        await #expect(throws: GroupCommitmentError.notAllowed) { _ = try await repo.invite([K.ana], to: c.id, viewer: K.ben) }
        #expect(try await repo.invite([K.ana], to: c.id, viewer: K.owner) == 1)
        #expect(try await repo.overviews(viewer: K.ana, circleID: nil).first?.isInvitation == true)

        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC"), viewer: K.ana)
        try await repo.leave(c.id, viewer: K.ana)
        #expect(try await repo.invite([K.ana], to: c.id, viewer: K.owner) == 1)

        try await repo.remove(K.ben, from: c.id, viewer: K.owner)
        #expect(try await repo.invite([K.ben], to: c.id, viewer: K.owner) == 0)
        await #expect(throws: GroupCommitmentError.removed) { try await repo.join(
            c.id,
            settings: ParticipationSettings(timeZoneID: "UTC"),
            viewer: K.ben
        ) }
        await #expect(throws: GroupCommitmentError.invalidTransition) { try await repo.decline(c.id, viewer: K.ben) }
        #expect(try await repo.overviews(viewer: K.ben, circleID: nil).isEmpty)
    }

    @Test("Deleted accounts are not shown and their invitations are gone")
    func deletedAccounts() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment())
        let c = try draft().build(creator: K.owner, role: .owner, now: K.now)
        try await repo.create(c, settings: draft().participationSettings, viewer: K.owner)
        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC"), viewer: K.ana)
        await repo.accountDeleted(K.ana)
        let snapshot = try await repo.snapshot(c.id, viewer: K.owner)
        #expect(snapshot.participations.allSatisfy { $0.userID != K.ana })
        #expect(try await repo.overviews(viewer: K.ana, circleID: nil).isEmpty)
    }

    @Test("Nobody outside the circle sees an invitation, and no other circle's member is invited")
    func noLeakage() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment(roles: [K.owner: .owner, K.ana: .member]))
        let c = try draft().build(creator: K.owner, role: .owner, now: K.now)
        try await repo.create(c, settings: draft().participationSettings, viewer: K.owner)
        #expect(try await repo.overviews(viewer: K.ben, circleID: nil).isEmpty, "not in the circle")
        #expect(try await repo.overviews(viewer: K.ana, circleID: nil).count == 1)
    }

    @Test("The words on an invitation say what is asked and what is shared")
    func copy() throws {
        let together = try K.commitment(mode: .together, target: 100, period: .weekly, daily: 10)
        #expect(CommitmentInvitationCopy.ask(together).contains("shared target of \(CommitmentText.amount(100, unit: "steps")) every week"))
        #expect(CommitmentInvitationCopy.sharing(together).contains("done or not done"))
        let sideBySide = try K.commitment(mode: .sideBySide, metric: K.steps, target: 0, daily: 8000)
        #expect(CommitmentInvitationCopy.ask(sideBySide).contains("\(CommitmentText.amount(8000, unit: "steps")) a day"))
        let ranked = try K.commitment(mode: .competitive, target: 0)
        #expect(CommitmentInvitationCopy.sharing(ranked).contains("only ranked if you say so"))
        let sleep = try K.commitment(
            mode: .together,
            metric: CommitmentMetric(source: .healthSleep, category: .sleep, tags: [.sleep], unitLabel: "nights"),
            target: 10
        )
        #expect(CommitmentInvitationCopy.sharing(sleep) == "Only done or not done is shared, never the number.")
        let overview = CommitmentOverview(commitment: together, viewerState: .invited, invitedByName: "Ana")
        #expect(CommitmentInvitationCopy.startedBy(overview) == "Started by Ana")
    }
}

@Suite("Today's group commitments: what shows and in what order")
struct CommitmentTodayOrderingTests {
    typealias K = CommitmentTestKit

    private func row(_ title: String, invitation: Bool = false, kept: Bool? = false) -> CommitmentTodayRow {
        CommitmentTodayRow(
            id: GroupCommitmentID(), title: title, mode: .together, isInvitation: invitation, fraction: 0.5, summary: "",
            viewerKeptToday: kept, canCheckInByHand: kept == false
        )
    }

    @Test("Invitations first, then what still needs today, then what is done, then by title")
    func ordering() {
        let rows = [
            row("Done B", kept: true),
            row("Open B"),
            row("Invite", invitation: true, kept: nil),
            row("Open A"),
            row("Done A", kept: true),
            row("Rest day", kept: nil)
        ]
        let titles = CommitmentTodayOrdering.order(rows).map(\.title)
        #expect(titles == ["Invite", "Open A", "Open B", "Rest day", "Done A", "Done B"])
    }

    @Test("The section is hidden with nothing in it")
    func visibility() {
        #expect(!CommitmentTodayOrdering.isVisible([]))
        #expect(CommitmentTodayOrdering.isVisible([row("A")]))
    }

    @Test("Rows explain the number for each mode, and rank only a consenting viewer")
    func rows() throws {
        let together = try K.commitment(mode: .together, target: 100)
        let ana = K.person(K.ana, in: together)
        let owner = K.person(K.owner, in: together)
        let progress = K.progress(together, [owner, ana], [K.contribution(together, K.ana, K.today, 40, at: K.now)], viewer: K.ana)
        let row = CommitmentTodayRow.make(
            commitment: together,
            progress: progress,
            viewer: K.ana,
            viewerState: .joined,
            countsByHand: true,
            now: K.now
        )
        #expect(row.summary.hasPrefix("40 steps of 100 steps") && row.fraction == 0.4)
        #expect(row.viewerKeptToday == true && !row.canCheckInByHand, "kept today: no check-in offered")

        let open = CommitmentTodayRow.make(
            commitment: together, progress: K.progress(together, [owner, ana], [], viewer: K.ana), viewer: K.ana, viewerState: .joined,
            countsByHand: true, now: K.now
        )
        #expect(open.canCheckInByHand && open.viewerKeptToday == false)
        let automatic = CommitmentTodayRow.make(
            commitment: together, progress: K.progress(together, [owner, ana], [], viewer: K.ana), viewer: K.ana, viewerState: .joined,
            countsByHand: false, now: K.now
        )
        #expect(!automatic.canCheckInByHand, "counted automatically: the row opens instead")

        let ranked = try K.commitment(mode: .competitive, target: 0)
        let consenting = K.person(K.ana, in: ranked, consent: true)
        let quiet = K.person(K.ben, in: ranked)
        let items = [K.contribution(ranked, K.ana, K.today, 20, at: K.now), K.contribution(ranked, K.ben, K.today, 30, at: K.now)]
        let forAna = CommitmentTodayRow.make(
            commitment: ranked, progress: K.progress(ranked, [consenting, quiet], items, viewer: K.ana), viewer: K.ana,
            viewerState: .joined,
            countsByHand: true, now: K.now
        )
        #expect(forAna.summary.contains("You're 1 of 1 in the ranking"))
        let forBen = CommitmentTodayRow.make(
            commitment: ranked, progress: K.progress(ranked, [consenting, quiet], items, viewer: K.ben), viewer: K.ben,
            viewerState: .joined,
            countsByHand: true, now: K.now
        )
        #expect(!forBen.summary.contains("ranking"), "a member who didn't consent is not ranked")
    }
}
