import Foundation
import InItFixtures
import Testing
@testable import InItCore

private actor Box<Value: Sendable> {
    var value: Value?
    func set(_ new: Value) {
        value = new
    }

    func get() -> Value? {
        value
    }
}

@Suite("Commitment permissions and lifecycle")
struct CommitmentPolicyTests {
    typealias K = CommitmentTestKit

    @Test("Owners and admins invite, remove and end; members and creators-who-are-members can't; members always leave")
    func adminPermissions() {
        for action in [CommitmentAction.invite, .remove, .end] {
            #expect(CommitmentPolicy.allows(action, circleRole: .owner, isCreator: false, circleBound: true))
            #expect(CommitmentPolicy.allows(action, circleRole: .admin, isCreator: false, circleBound: true))
            #expect(!CommitmentPolicy.allows(action, circleRole: .member, isCreator: false, circleBound: true))
            #expect(!CommitmentPolicy.allows(action, circleRole: .member, isCreator: true, circleBound: true))
            #expect(!CommitmentPolicy.allows(action, circleRole: nil, isCreator: false, circleBound: true))
            // With no circle the creator runs it.
            #expect(CommitmentPolicy.allows(action, circleRole: nil, isCreator: true, circleBound: false))
            #expect(!CommitmentPolicy.allows(action, circleRole: nil, isCreator: false, circleBound: false))
        }
        for action in [CommitmentAction.leave, .pause, .setRestDay, .contribute, .changeSharing] {
            #expect(CommitmentPolicy.allows(action, circleRole: .member, isCreator: false, circleBound: true))
        }
    }

    @Test("Join, pause, resume, leave, rejoin; removal is final")
    func transitions() throws {
        let c = try K.commitment(mode: .sideBySide, metric: K.reading, target: 0, daily: 1)
        let invited = K.person(K.ana, in: c, state: .invited)
        let settings = ParticipationSettings(timeZoneID: "Europe/London", sharing: .amount)
        let joined = try CommitmentPolicy.join(invited, settings: settings, commitment: c, now: K.now)
        #expect(joined.state == .joined && joined.settings.sharing == .amount)
        let paused = try CommitmentPolicy.setPaused(true, joined, now: K.now)
        #expect(paused.state == .paused && paused.pauses.count == 1)
        #expect(throws: GroupCommitmentError.invalidTransition) { _ = try CommitmentPolicy.setPaused(true, paused, now: K.now) }
        let resumedSameDay = try CommitmentPolicy.setPaused(false, paused, now: K.now)
        #expect(resumedSameDay.state == .joined && resumedSameDay.pauses.isEmpty)
        let left = try CommitmentPolicy.leave(joined, now: K.now)
        #expect(left.state == .left && left.exitDay == K.today)
        let back = try CommitmentPolicy.join(left, settings: settings, commitment: c, now: K.now)
        #expect(back.state == .joined && back.exitDay == nil && back.joinedAt == joined.joinedAt) // the original join date stays
        let removed = try CommitmentPolicy.remove(joined, now: K.now)
        #expect(removed.state == .removed)
        #expect(throws: GroupCommitmentError.removed) {
            _ = try CommitmentPolicy.join(removed, settings: settings, commitment: c, now: K.now)
        }
    }

    @Test("Consent to ranking exists only in a rankable competitive commitment; personal metrics never show amounts")
    func settingsAreNormalised() throws {
        let together = try K.commitment(mode: .together, target: 10)
        let invited = K.person(K.ana, in: together, state: .invited)
        let asked = ParticipationSettings(timeZoneID: "UTC", sharing: .amount, competitiveConsent: true)
        #expect(try CommitmentPolicy.join(invited, settings: asked, commitment: together, now: K.now).settings.competitiveConsent == false)
        let sleep = try K.commitment(
            mode: .together,
            metric: CommitmentMetric(source: .healthSleep, category: .sleep, tags: [.sleep]),
            target: 10
        )
        #expect(try CommitmentPolicy.join(K.person(K.ana, in: sleep, state: .invited), settings: asked, commitment: sleep, now: K.now)
            .settings.sharing == .completionOnly)
        #expect(throws: GroupCommitmentError.invalidTimeZone) {
            _ = try CommitmentPolicy.join(
                invited,
                settings: ParticipationSettings(timeZoneID: "Mars/Olympus"),
                commitment: together,
                now: K.now
            )
        }
    }

    @Test("Rest days: not in the past, within the weekly allowance, taken back only before they pass")
    func restDays() throws {
        let c = try K.commitment(mode: .sideBySide, metric: K.reading, target: 0, daily: 1, rest: 1)
        let person = K.person(K.ana, in: c)
        let friday = K.today.adding(days: 1)
        let withRest = try CommitmentPolicy.setRestDay(friday, isRest: true, person, commitment: c, now: K.now)
        #expect(withRest.restDays == [friday])
        #expect(throws: GroupCommitmentError.restDayLimit) {
            _ = try CommitmentPolicy.setRestDay(friday.adding(days: 1), isRest: true, withRest, commitment: c, now: K.now)
        }
        // Next week has its own allowance.
        _ = try CommitmentPolicy.setRestDay(friday.adding(days: 4), isRest: true, withRest, commitment: c, now: K.now)
        #expect(throws: GroupCommitmentError.invalidTransition) {
            _ = try CommitmentPolicy.setRestDay(K.monday, isRest: true, person, commitment: c, now: K.now)
        }
        #expect(try CommitmentPolicy.setRestDay(friday, isRest: false, withRest, commitment: c, now: K.now).restDays.isEmpty)
    }

    @Test("Contributions: must be joined, not paused, in dates, finite, and from a consenting member when ranked")
    func contributionChecks() throws {
        let c = try K.commitment(mode: .competitive, target: 0)
        let ok = K.person(K.ana, in: c, consent: true)
        let item = K.contribution(c, K.ana, K.monday, 100)
        _ = try CommitmentPolicy.accepted(item, from: ok, commitment: c, now: K.now)
        let noConsent = K.person(K.ana, in: c, consent: false)
        #expect(throws: GroupCommitmentError.notConsenting) { _ = try CommitmentPolicy.accepted(
            item,
            from: noConsent,
            commitment: c,
            now: K.now
        ) }
        #expect(throws: GroupCommitmentError.notParticipant) {
            _ = try CommitmentPolicy.accepted(item, from: K.person(K.ana, in: c, state: .paused, consent: true), commitment: c, now: K.now)
        }
        #expect(throws: GroupCommitmentError.removed) {
            _ = try CommitmentPolicy.accepted(item, from: K.person(K.ana, in: c, state: .removed, consent: true), commitment: c, now: K.now)
        }
        #expect(throws: GroupCommitmentError.notParticipant) {
            _ = try CommitmentPolicy.accepted(item, from: nil, commitment: c, now: K.now)
        }
        #expect(throws: GroupCommitmentError.invalidValue) {
            _ = try CommitmentPolicy.accepted(K.contribution(c, K.ana, K.monday, .infinity), from: ok, commitment: c, now: K.now)
        }
        #expect(throws: GroupCommitmentError.invalidDates) {
            _ = try CommitmentPolicy.accepted(K.contribution(c, K.ana, K.today.adding(days: 2), 1), from: ok, commitment: c, now: K.now)
        }
        #expect(throws: GroupCommitmentError.ended) {
            _ = try CommitmentPolicy.accepted(item, from: ok, commitment: c, now: K.now.addingTimeInterval(40 * 86_400))
        }
    }
}

@Suite("Group commitment store: two accounts, persistence")
struct GroupCommitmentRepositoryTests {
    typealias K = CommitmentTestKit

    private static func environment(hidden: @escaping @Sendable (UserID) -> Set<UserID> = { _ in [] }) -> CommitmentEnvironment {
        CommitmentEnvironment(
            role: { user, circle in
                guard circle == K.circleID else { return nil }
                switch user {
                case K.owner: return .owner
                case K.ana, K.ben: return .member
                default: return nil
                }
            },
            hidden: { hidden($0) },
            name: { ["Owen", "Ana", "Ben", "Cy"][[K.owner, K.ana, K.ben, K.cy].firstIndex(of: $0) ?? 0] },
            areFriends: { _, _ in false },
            now: { K.now }
        )
    }

    @Test("Owner creates, invites, a member joins sharing done-or-not, totals add up and completion is final")
    func twoAccounts() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment())
        let c = try K.commitment(mode: .together, target: 100)
        let mine = ParticipationSettings(timeZoneID: "UTC", sharing: .amount)
        try await repo.create(c, settings: mine, viewer: K.owner)
        #expect(try await repo.invite([K.ana, K.cy, K.owner], to: c.id, viewer: K.owner) == 1) // Cy isn't in the circle
        #expect(try await repo.commitments(viewer: K.ana, circleID: K.circleID).map(\.id) == [c.id])

        // Ana accepts and shares done-or-not only.
        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC", sharing: .completionOnly), viewer: K.ana)
        try await repo.contribute(K.contribution(c, K.ana, K.monday, 40), viewer: K.ana)
        try await repo.contribute(K.contribution(c, K.owner, K.monday, 20), viewer: K.owner)

        let ownerView = try await repo.snapshot(c.id, viewer: K.owner)
        let ownerProgress = ownerView.progress(viewer: K.owner, now: K.now)
        #expect(ownerProgress.total == 60) // Ana's 40 counts...
        #expect(ownerProgress.row(for: K.ana)?.amount == nil) // ...but isn't shown
        #expect(ownerView.contributions.first { $0.userID == K.ana }?.value == 0) // and never reached this device
        let anaView = try await repo.snapshot(c.id, viewer: K.ana).progress(viewer: K.ana, now: K.now)
        #expect(anaView.total == 60)
        #expect(anaView.row(for: K.ana)?.amount == 40)

        // Re-sending is idempotent.
        try await repo.contribute(K.contribution(c, K.owner, K.monday, 20), viewer: K.owner)
        #expect(try await repo.snapshot(c.id, viewer: K.owner).progress(viewer: K.owner, now: K.now).total == 60)

        // Reaching the target is stored once; afterwards contributions are refused and the total is frozen.
        try await repo.contribute(K.contribution(c, K.owner, K.monday.adding(days: 1), 50), viewer: K.owner)
        let finished = try await repo.snapshot(c.id, viewer: K.ana)
        #expect(finished.commitment.completedAt != nil)
        #expect(finished.progress(viewer: K.ana, now: K.now).status == .completed)
        await #expect(throws: GroupCommitmentError.ended) {
            try await repo.contribute(K.contribution(c, K.ana, K.monday.adding(days: 1), 500), viewer: K.ana)
        }
    }

    @Test("Only owners and admins start a friendly competition, invite, remove and end; members start the gentler modes and leave")
    func adminRules() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment())
        let c = try K.commitment(mode: .sideBySide, metric: K.reading, target: 0, daily: 1)
        let asMember = try GroupCommitment(
            circleID: K.circleID, creatorID: K.ana, title: "Mine", mode: .competitive, metric: K.steps, startDay: K.monday,
            endDay: K.monday.adding(days: 3)
        )
        await #expect(throws: GroupCommitmentError.notAllowed) { try await repo.create(
            asMember,
            settings: ParticipationSettings(timeZoneID: "UTC"),
            viewer: K.ana
        ) }
        try await repo.create(c, settings: ParticipationSettings(timeZoneID: "UTC"), viewer: K.owner)
        _ = try await repo.invite([K.ana, K.ben], to: c.id, viewer: K.owner)
        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC"), viewer: K.ana)
        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC"), viewer: K.ben)
        await #expect(throws: GroupCommitmentError.notAllowed) { _ = try await repo.invite([K.cy], to: c.id, viewer: K.ana) }
        await #expect(throws: GroupCommitmentError.notAllowed) { try await repo.remove(K.ben, from: c.id, viewer: K.ana) }
        await #expect(throws: GroupCommitmentError.notAllowed) { try await repo.end(c.id, viewer: K.ana) }
        try await repo.leave(c.id, viewer: K.ana)
        try await repo.remove(K.ben, from: c.id, viewer: K.owner)
        await #expect(throws: GroupCommitmentError.removed) { try await repo.join(
            c.id,
            settings: ParticipationSettings(timeZoneID: "UTC"),
            viewer: K.ben
        ) }
        // Ben, removed, can no longer open it, and a stranger never could.
        await #expect(throws: GroupCommitmentError.notFound) { _ = try await repo.snapshot(c.id, viewer: K.cy) }
        try await repo.end(c.id, viewer: K.owner)
        await #expect(throws: GroupCommitmentError.ended) { try await repo.contribute(
            K.contribution(c, K.owner, K.monday, 0, done: true),
            viewer: K.owner
        ) }
    }

    @Test("Competitive: a member who never agreed to ranking can't contribute, and nobody can send for someone else")
    func competitiveConsent() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment())
        let c = try K.commitment(mode: .competitive, target: 0)
        try await repo.create(
            c,
            settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount, competitiveConsent: true),
            viewer: K.owner
        )
        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC"), viewer: K.ana)
        await #expect(throws: GroupCommitmentError.notConsenting) { try await repo.contribute(
            K.contribution(c, K.ana, K.monday, 9),
            viewer: K.ana
        ) }
        await #expect(throws: GroupCommitmentError.notAllowed) { try await repo.contribute(
            K.contribution(c, K.ana, K.monday, 9),
            viewer: K.owner
        ) }
        try await repo.updateSettings(ParticipationSettings(timeZoneID: "UTC", competitiveConsent: true), in: c.id, viewer: K.ana)
        try await repo.contribute(K.contribution(c, K.ana, K.monday, 9), viewer: K.ana)
        try await repo.contribute(K.contribution(c, K.owner, K.monday, 7), viewer: K.owner)
        let ranking = try #require(try await repo.snapshot(c.id, viewer: K.owner).progress(viewer: K.owner, now: K.now).ranking)
        #expect(ranking.map(\.userID) == [K.ana, K.owner])
    }

    @Test("Blocked members are invisible to each other and to the totals they'd have joined")
    func blocks() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self
            .environment(hidden: { $0 == K.owner ? [K.ana] : ($0 == K.ana ? [K.owner] : []) }))
        let c = try K.commitment(mode: .together, target: 100)
        try await repo.create(c, settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount), viewer: K.owner)
        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount), viewer: K.ben)
        try await repo.contribute(K.contribution(c, K.owner, K.monday, 10), viewer: K.owner)
        try await repo.contribute(K.contribution(c, K.ben, K.monday, 30), viewer: K.ben)
        #expect(try await repo.invite([K.ana], to: c.id, viewer: K.owner) == 0) // can't invite a blocked person
        let benView = try await repo.snapshot(c.id, viewer: K.ben).progress(viewer: K.ben, now: K.now)
        #expect(benView.total == 40)
    }

    @Test("Deleting an account removes the person and their numbers")
    func accountDeletion() async throws {
        let repo = InMemoryGroupCommitmentRepository(environment: Self.environment())
        let c = try K.commitment(mode: .together, target: 100)
        try await repo.create(c, settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount), viewer: K.owner)
        try await repo.join(c.id, settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount), viewer: K.ana)
        try await repo.contribute(K.contribution(c, K.ana, K.monday, 30), viewer: K.ana)
        try await repo.contribute(K.contribution(c, K.owner, K.monday, 5), viewer: K.owner)
        await repo.accountDeleted(K.ana)
        let view = try await repo.snapshot(c.id, viewer: K.owner).progress(viewer: K.owner, now: K.now)
        #expect(view.total == 5)
        #expect(view.members.map(\.userID) == [K.owner])
    }

    @Test("Relaunch: a new store reads back what the old one saved, and reseeding never duplicates")
    func relaunch() async throws {
        let box = Box<GroupCommitmentBook>()
        let load: @Sendable () async -> GroupCommitmentBook? = { await box.get() }
        let save: @Sendable (GroupCommitmentBook) async -> Void = { await box.set($0) }
        let env = Self.environment()
        let first = InMemoryGroupCommitmentRepository(environment: env, load: load, save: save)
        let c = try K.commitment(mode: .together, target: 100)
        try await first.create(c, settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount), viewer: K.owner)
        try await first.contribute(K.contribution(c, K.owner, K.monday, 33), viewer: K.owner)
        try await first.setRestDay(K.today.adding(days: 1), isRest: true, in: c.id, viewer: K.owner)

        let relaunched = InMemoryGroupCommitmentRepository(
            seed: DevelopmentFixtures.sampleGroupCommitmentBook,
            environment: env,
            load: load,
            save: save
        )
        let snapshot = try await relaunched.snapshot(c.id, viewer: K.owner)
        #expect(snapshot.progress(viewer: K.owner, now: K.now).total == 33)
        #expect(snapshot.viewerParticipation(K.owner)?.restDays == [K.today.adding(days: 1)])
        // The stored data wins over the seed.
        #expect(try await relaunched.commitments(viewer: K.owner, circleID: nil).count == 1)
        // The data survives a round trip through JSON.
        let data = try JSONEncoder().encode(#require(await box.get()))
        #expect(try JSONDecoder().decode(GroupCommitmentBook.self, from: data).contributions.count == 1)
    }

    @Test("The stored books survive JSON exactly, as the on-device store writes them")
    func booksSurviveJSON() throws {
        let commitments = DevelopmentFixtures.sampleGroupCommitmentBook
        let restored = try JSONDecoder().decode(GroupCommitmentBook.self, from: JSONEncoder().encode(commitments))
        #expect(restored == commitments)
        let activity = DevelopmentFixtures.sampleCircleActivityBook
        #expect(try JSONDecoder().decode(CircleActivityBook.self, from: JSONEncoder().encode(activity)) == activity)
    }

    @Test("Fixtures give each mode something to show")
    func fixtures() async throws {
        let repo = InMemoryGroupCommitmentRepository(
            seed: DevelopmentFixtures.sampleGroupCommitmentBook, environment: DevelopmentFixtures.commitmentEnvironment
        )
        let viewer = DevelopmentFixtures.currentUserID
        let all = try await repo.commitments(viewer: viewer, circleID: nil)
        #expect(Set(all.map(\.mode)) == [.together, .sideBySide, .competitive])
        let together = try await repo.snapshot(DevelopmentFixtures.togetherStepsID, viewer: viewer).progress(viewer: viewer, now: K.now)
        #expect((together.total ?? 0) > 0)
        let competitive = try await repo.snapshot(DevelopmentFixtures.competitiveStepsID, viewer: viewer).progress(
            viewer: viewer,
            now: K.now
        )
        #expect(competitive.ranking?.count == 2) // the third member never agreed
        let sleep = try await repo.snapshot(DevelopmentFixtures.sleepTogetherID, viewer: viewer).progress(viewer: viewer, now: K.now)
        #expect(sleep.totalCountsKeptDays && sleep.members.allSatisfy { $0.amount == nil })
    }
}
