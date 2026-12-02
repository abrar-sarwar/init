import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing
@testable import InItFeatures

/// Forwards to the in-memory repository, counts calls and can be told to fail like a network or refuse like the server.
private actor ScriptedRepository: GroupCommitmentRepository {
    enum Behaviour: Sendable {
        case works
        case offline
        /// Listing works but sending fails mid-way, like a connection that drops.
        case sendsFail
        case refuses(GroupCommitmentError)
    }

    let inner: InMemoryGroupCommitmentRepository
    var behaviour: Behaviour = .works
    private(set) var contributeCalls = 0
    private(set) var listCalls = 0
    private(set) var snapshotCalls = 0
    private(set) var participationCalls = 0
    private(set) var sent: [CommitmentContribution] = []

    init(_ inner: InMemoryGroupCommitmentRepository) {
        self.inner = inner
    }

    func set(_ behaviour: Behaviour) {
        self.behaviour = behaviour
    }

    func commitments(viewer: UserID, circleID: CircleID?) async throws -> [GroupCommitment] {
        listCalls += 1
        if case .offline = behaviour {
            throw URLError(.notConnectedToInternet)
        }
        return try await inner.commitments(viewer: viewer, circleID: circleID)
    }

    func snapshot(_ id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentSnapshot {
        snapshotCalls += 1
        return try await inner.snapshot(id, viewer: viewer)
    }

    func participation(in id: GroupCommitmentID, viewer: UserID) async throws -> CommitmentParticipation? {
        participationCalls += 1
        return try await inner.participation(in: id, viewer: viewer)
    }

    func contribute(_ contribution: CommitmentContribution, viewer: UserID) async throws {
        contributeCalls += 1
        switch behaviour {
        case .works:
            try await inner.contribute(contribution, viewer: viewer)
            sent.append(contribution)
        case .offline, .sendsFail: throw URLError(.timedOut)
        case let .refuses(error): throw error
        }
    }

    func create(_ commitment: GroupCommitment, settings: ParticipationSettings, viewer: UserID) async throws {
        try await inner.create(commitment, settings: settings, viewer: viewer)
    }

    func invite(_ people: [UserID], to id: GroupCommitmentID, viewer: UserID) async throws -> Int {
        try await inner.invite(people, to: id, viewer: viewer)
    }

    func join(_ id: GroupCommitmentID, settings: ParticipationSettings, viewer: UserID) async throws {
        try await inner.join(id, settings: settings, viewer: viewer)
    }

    func decline(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.decline(id, viewer: viewer)
    }

    func overviews(viewer: UserID, circleID: CircleID?) async throws -> [CommitmentOverview] {
        try await inner.overviews(viewer: viewer, circleID: circleID)
    }

    func updateSettings(_ settings: ParticipationSettings, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.updateSettings(settings, in: id, viewer: viewer)
    }

    func setPaused(_ paused: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.setPaused(paused, in: id, viewer: viewer)
    }

    func leave(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.leave(id, viewer: viewer)
    }

    func remove(_ member: UserID, from id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.remove(member, from: id, viewer: viewer)
    }

    func end(_ id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.end(id, viewer: viewer)
    }

    func setRestDay(_ day: LocalDay, isRest: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.setRestDay(day, isRest: isRest, in: id, viewer: viewer)
    }

    func setHidesName(_ hides: Bool, in id: GroupCommitmentID, viewer: UserID) async throws {
        try await inner.setHidesName(hides, in: id, viewer: viewer)
    }
}

/// An in-test stand-in for the persistent link store.
private actor FakeLinks: GroupCommitmentTrackingLinking {
    private var all: [String: GroupCommitmentTrackingLink] = [:]

    func link(for commitmentID: GroupCommitmentID, user: UserID) async -> GroupCommitmentTrackingLink? {
        all["\(user.description)|\(commitmentID.rawValue.uuidString)"]
    }

    /// Whose links were asked for, in order: shows which account a sync ran for.
    private(set) var askedFor: [UserID] = []

    func links(for user: UserID) async -> [GroupCommitmentTrackingLink] {
        askedFor.append(user)
        return all.values.filter { $0.userID == user }
    }

    func setLink(_ link: GroupCommitmentTrackingLink) async {
        all[link.id] = link
    }

    func removeLink(commitmentID: GroupCommitmentID, user: UserID) async {
        all["\(user.description)|\(commitmentID.rawValue.uuidString)"] = nil
    }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) {
        self.value = value
    }

    func now() -> Date {
        lock.withLock { value }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { value = value.addingTimeInterval(seconds) }
    }
}

/// The few builders these tests need.
private enum ContributionTestKit {
    /// Thursday 3 December 2026, 09:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_796_288_400)

    static func day(_ y: Int, _ m: Int, _ d: Int) -> LocalDay {
        LocalDay(year: y, month: m, day: d)
    }

    static func commitment(mode: CommitmentMode, daily: Double) throws -> GroupCommitment {
        try GroupCommitment(
            circleID: nil, creatorID: UserID(), title: "Move together", mode: mode,
            metric: CommitmentMetric(source: .healthSteps, category: .fitness, unitLabel: "steps"),
            sharedTarget: mode == .together ? 100_000 : 0, targetPeriod: .overall, dailyTarget: daily, restDaysPerWeek: 1,
            startDay: day(2026, 11, 30), endDay: day(2026, 12, 13), createdAt: now, screensKeywords: false
        )
    }

    static func participation(_ commitment: GroupCommitment, user: UserID) -> CommitmentParticipation {
        CommitmentParticipation(
            commitmentID: commitment.id, userID: user, state: .joined,
            settings: ParticipationSettings(timeZoneID: "UTC", sharing: .amount),
            joinedAt: MemberCalendar.startOfDay(day(2026, 11, 30), timeZoneID: "UTC")
        )
    }

    static func dayEvent(_ key: String, _ amount: Double, sample: Bool = false) -> TrackingEvent {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        let noon = MemberCalendar.startOfDay(day(parts[0], parts[1], parts[2]), timeZoneID: "UTC").addingTimeInterval(12 * 3600)
        return TrackingEvent(
            sourceID: .healthSteps, dedupKey: "day-\(key)", measurement: amount, unit: .steps, timestamp: noon,
            periodStart: noon.addingTimeInterval(-43_200), periodEnd: noon.addingTimeInterval(43_200),
            evidence: .deviceCorroborated, isSample: sample
        )
    }
}

@Suite("Group contribution sync")
struct GroupContributionSyncTests {
    fileprivate typealias K = ContributionTestKit

    private let alice = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000C1")!)
    private let bao = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000C2")!)
    private static let ready: @Sendable (TrackingSourceID) async -> GroupContributionSourceState = { _ in .ready }

    private struct World {
        let commitment: GroupCommitment
        let repo: ScriptedRepository
        let links: FakeLinks
        let tracking: InMemoryTrackingStore
        let outbox: InMemoryGroupContributionOutboxStore
        let clock: Clock

        func service(_ user: UserID, outbox store: (any GroupContributionOutboxStoring)? = nil) -> GroupContributionSyncService {
            GroupContributionSyncService(
                userID: user, repository: repo, links: links, tracking: tracking, outbox: store ?? outbox,
                now: { clock.now() }, deviceTimeZoneID: { "UTC" }
            )
        }

        func addSteps(_ user: UserID, _ days: [String: Double]) async {
            await tracking.upsert(days.map { key, value in
                var event = K.dayEvent(key, value)
                event.healthOwnerID = user
                return event
            })
        }
    }

    private func world(mode: CommitmentMode = .together, linked: [UserID] = [], members: [UserID]? = nil) async throws -> World {
        let commitment = try K.commitment(mode: mode, daily: 5000)
        let members = members ?? [alice]
        let participations = members.map { K.participation(commitment, user: $0) }
        let clock = Clock(K.now)
        let repo = ScriptedRepository(InMemoryGroupCommitmentRepository(
            seed: GroupCommitmentBook(commitments: [commitment], participations: participations),
            environment: CommitmentEnvironment(now: { clock.now() })
        ))
        let links = FakeLinks()
        for user in linked {
            await links.setLink(GroupCommitmentTrackingLink(commitmentID: commitment.id, userID: user, source: .healthSteps))
        }
        return World(
            commitment: commitment, repo: repo, links: links, tracking: InMemoryTrackingStore(),
            outbox: InMemoryGroupContributionOutboxStore(), clock: clock
        )
    }

    @Test("Sends each day once; running again changes nothing")
    func idempotent() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000, "2026-12-02": 6000])
        let service = w.service(alice)
        let first = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(first.sent == 2)
        let second = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(second.sent == 0)
        #expect(await w.repo.contributeCalls == 2)
        let key = "\(w.commitment.id)|\(alice)|2026-12-01"
        #expect(await w.repo.sent.map(\.idempotencyKey).contains(key))
    }

    @Test("A day revised by a late Health sync is sent again, up or down, and only that day")
    func lateRevision() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000, "2026-12-02": 6000])
        let service = w.service(alice)
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        await w.addSteps(alice, ["2026-12-01": 7500])
        let up = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(up.sent == 1)
        await w.addSteps(alice, ["2026-12-01": 5200])
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        let last = try #require(await w.repo.sent.last)
        #expect(last.day == K.day(2026, 12, 1) && last.value == 5200)
        let total = try await w.repo.snapshot(w.commitment.id, viewer: alice).progress(viewer: alice, now: K.now).total
        #expect(total == 5200.0 + 6000.0)
    }

    @Test("Offline: days stay queued with backoff, a manual sync retries, and recovery sends each day once")
    func offline() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000, "2026-12-02": 6000])
        let service = w.service(alice)
        await w.repo.set(.sendsFail)
        let failed = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(failed.sent == 0 && failed.offline)
        #expect(await w.repo.contributeCalls == 1, "stops at the first failure")
        let entry = await w.outbox.outbox(for: alice).entry(w.commitment.id)
        #expect(entry.failureCount == 1 && entry.acknowledged.isEmpty)
        // Backoff: an automatic run right away does not touch the server again.
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(await w.repo.contributeCalls == 1)
        // The person pressing Sync now retries immediately, and the delay doubles.
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: true, recentWindow: 0)
        #expect(await w.repo.contributeCalls == 2)
        #expect(await w.outbox.outbox(for: alice).entry(w.commitment.id).failureCount == 2)
        // Back online, after the delay: everything arrives exactly once.
        await w.repo.set(.works)
        w.clock.advance(3600)
        let recovered = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(recovered.sent == 2)
        #expect(await w.repo.sent.count == 2)
        #expect(await w.outbox.outbox(for: alice).entry(w.commitment.id).failureCount == 0)
        #expect(await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 0)
    }

    @Test("A server that cannot be listed leaves everything queued")
    func listingOffline() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000])
        await w.repo.set(.offline)
        let report = await w.service(alice).sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(report.offline && report.sent == 0)
    }

    @Test("A refusal (a block, a withdrawn consent) is terminal for that commitment until the member's standing changes")
    func refusalIsTerminal() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000, "2026-12-02": 6000])
        let service = w.service(alice)
        await w.repo.set(.refuses(.notAllowed))
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(await w.repo.contributeCalls == 1)
        // No retry storm, not even when asked to ignore the backoff.
        for _ in 0 ..< 3 {
            let report = await service.sync(sourceState: Self.ready, ignoringBackoff: true, recentWindow: 0)
            #expect(report.sent == 0 && report.notes.contains { $0.contains("isn't taking new days") })
        }
        #expect(await w.repo.contributeCalls == 1)
        // The member changes what they share: the standing differs, so it tries again.
        await w.repo.set(.works)
        try await w.repo.updateSettings(
            ParticipationSettings(timeZoneID: "UTC", sharing: .completionOnly), in: w.commitment.id, viewer: alice
        )
        #expect(await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 2)
    }

    @Test("A revoked or disabled source sends nothing, never a zero, and says so")
    func sourceOff() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000])
        let service = w.service(alice)
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        for state in [GroupContributionSourceState.accessOff, .turnedOff, .unavailable] {
            let report = await service.sync(sourceState: { _ in state }, ignoringBackoff: true, recentWindow: 0)
            #expect(report.sent == 0 && report.notes.count == 1)
        }
        #expect(await w.repo.contributeCalls == 1)
        #expect(await w.outbox.outbox(for: alice).entry(w.commitment.id).acknowledged.count == 1)
        let total = try await w.repo.snapshot(w.commitment.id, viewer: alice).progress(viewer: alice, now: K.now).total
        #expect(total == 4000)
    }

    @Test("Leaving stops sending and purges the outbox; a pause only waits")
    func leavingAndPausing() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000])
        let service = w.service(alice)
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        try await w.repo.setPaused(true, in: w.commitment.id, viewer: alice)
        await w.addSteps(alice, ["2026-12-02": 6000])
        #expect(await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 0)
        #expect(await w.outbox.outbox(for: alice).entry(w.commitment.id).acknowledged.count == 1)
        try await w.repo.setPaused(false, in: w.commitment.id, viewer: alice)
        try await w.repo.leave(w.commitment.id, viewer: alice)
        let calls = await w.repo.contributeCalls
        #expect(await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 0)
        #expect(await w.repo.contributeCalls == calls)
        #expect(await w.outbox.outbox(for: alice).commitments.isEmpty)
    }

    @Test("Switching a commitment to by-hand, or removing its link, stops automatic sending and purges")
    func linkChanges() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000])
        let service = w.service(alice)
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        await w.links.setLink(GroupCommitmentTrackingLink(commitmentID: w.commitment.id, userID: alice, source: nil))
        await w.addSteps(alice, ["2026-12-02": 6000])
        #expect(await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 0)
        #expect(await w.outbox.outbox(for: alice).commitments.isEmpty)
        #expect(await service.linkedSources().isEmpty)
    }

    @Test("Two accounts on one device never see each other's links, outbox or readings")
    func noCrossAccountLeak() async throws {
        let w = try await world(linked: [alice], members: [alice, bao])
        await w.addSteps(alice, ["2026-12-01": 4000])
        // Bao has no link: Alice's link and Alice's readings feed nothing for Bao.
        _ = await w.service(alice).sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        let baoReport = await w.service(bao).sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(baoReport.sent == 0)
        #expect(await w.outbox.outbox(for: bao).commitments.isEmpty)
        #expect(await w.service(bao).linkedSources().isEmpty)
        // Bao links the same commitment but has no readings of their own: Alice's events (owned by Alice) are not used.
        await w.links.setLink(GroupCommitmentTrackingLink(commitmentID: w.commitment.id, userID: bao, source: .healthSteps))
        #expect(await w.service(bao).sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 0)
        #expect(await w.repo.sent.allSatisfy { $0.userID == alice })
        // Wiping Alice's data leaves Bao's outbox alone and removes hers.
        await w.addSteps(bao, ["2026-12-02": 3000])
        _ = await w.service(bao).sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        await w.outbox.wipeLocalData(for: alice)
        #expect(await w.outbox.outbox(for: alice).commitments.isEmpty)
        #expect(await w.outbox.outbox(for: bao).entry(w.commitment.id).acknowledged.count == 1)
    }

    @Test("Only commitments fed automatically are read from the server, with the narrow participation call, never a snapshot")
    func onlyAutomaticOnesAreFetched() async throws {
        let linked = try K.commitment(mode: .together, daily: 5000)
        let others = try (0 ..< 3).map { _ in try K.commitment(mode: .sideBySide, daily: 5000) }
        let all = [linked] + others
        let clock = Clock(K.now)
        let repo = ScriptedRepository(InMemoryGroupCommitmentRepository(
            seed: GroupCommitmentBook(commitments: all, participations: all.map { K.participation($0, user: alice) }),
            environment: CommitmentEnvironment(now: { clock.now() })
        ))
        let links = FakeLinks()
        await links.setLink(GroupCommitmentTrackingLink(commitmentID: linked.id, userID: alice, source: .healthSteps))
        let tracking = InMemoryTrackingStore()
        var event = K.dayEvent("2026-12-01", 4000)
        event.healthOwnerID = alice
        await tracking.upsert([event])
        let service = GroupContributionSyncService(
            userID: alice, repository: repo, links: links, tracking: tracking, outbox: InMemoryGroupContributionOutboxStore(),
            now: { clock.now() }, deviceTimeZoneID: { "UTC" }
        )
        let report = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 120)
        #expect(report.sent == 1)
        let (lists, participations, snapshots) = await (repo.listCalls, repo.participationCalls, repo.snapshotCalls)
        #expect(lists == 1 && participations == 1 && snapshots == 0)
    }

    @Test("A failed fetch records a retry-after: automatic runs wait, a person pressing Sync now retries, and it doubles")
    func fetchBackoff() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000])
        let service = w.service(alice)
        await w.repo.set(.offline)
        for _ in 0 ..< 5 {
            let report = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
            #expect(report.offline)
        }
        #expect(await w.repo.listCalls == 1, "no retry storm: only the first run asked the server")
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: true, recentWindow: 0)
        #expect(await w.repo.listCalls == 2)
        // Still inside the doubled delay.
        w.clock.advance(90)
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(await w.repo.listCalls == 2)
        await w.repo.set(.works)
        w.clock.advance(3600)
        #expect(await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 1)
    }

    @Test("A single refused day (the server's false) is skipped and retried later; it does not suspend the feed")
    func invalidValueIsNotTerminal() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000, "2026-12-02": 6000])
        let service = w.service(alice)
        await w.repo.set(.refuses(.invalidValue))
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(await w.repo.contributeCalls == 2, "each day was tried once; none blocks the others")
        let entry = await w.outbox.outbox(for: alice).entry(w.commitment.id)
        #expect(entry.suspendedFingerprint == nil && entry.failureCount == 1 && entry.retryAfter != nil)
        // Backoff: no storm.
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        #expect(await w.repo.contributeCalls == 2)
        // Later the server accepts (the day has begun everywhere): both arrive.
        await w.repo.set(.works)
        w.clock.advance(3600)
        #expect(await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 2)
    }

    @Test("Only standing problems suspend: not a participant, removed, ended, no consent, not allowed")
    func standingRefusalsSuspend() async throws {
        for error in [GroupCommitmentError.notParticipant, .removed, .ended, .notConsenting, .notAllowed] {
            let w = try await world(linked: [alice])
            await w.addSteps(alice, ["2026-12-01": 4000])
            await w.repo.set(.refuses(error))
            let service = w.service(alice)
            _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
            #expect(await w.outbox.outbox(for: alice).entry(w.commitment.id).suspendedFingerprint != nil, "\(error)")
        }
        for error in [GroupCommitmentError.rateLimited, .invalidValue] {
            let w = try await world(linked: [alice])
            await w.addSteps(alice, ["2026-12-01": 4000])
            await w.repo.set(.refuses(error))
            _ = await w.service(alice).sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
            #expect(await w.outbox.outbox(for: alice).entry(w.commitment.id).suspendedFingerprint == nil, "\(error)")
        }
    }

    @Test("Sample readings are never sent")
    func sampleReadings() async throws {
        let w = try await world(linked: [alice])
        var sample = K.dayEvent("2026-12-01", 9000, sample: true)
        sample.healthOwnerID = alice
        await w.tracking.upsert([sample])
        #expect(await w.service(alice).sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0).sent == 0)
    }

    @Test("Within the recent window the server is not asked for commitments again, but new local days still go out")
    func recentWindow() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000])
        let service = w.service(alice)
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 120)
        await w.addSteps(alice, ["2026-12-02": 6000])
        w.clock.advance(30)
        let report = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 120)
        #expect(report.sent == 1)
        #expect(await w.repo.listCalls == 1)
        w.clock.advance(300)
        _ = await service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 120)
        #expect(await w.repo.listCalls == 2)
    }

    @Test("Concurrent syncs serialise: no day is sent twice")
    func serialised() async throws {
        let w = try await world(linked: [alice])
        await w.addSteps(alice, ["2026-12-01": 4000, "2026-12-02": 6000])
        let service = w.service(alice)
        async let one = service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        async let two = service.sync(sourceState: Self.ready, ignoringBackoff: false, recentWindow: 0)
        let sent = await one.sent + two.sent
        #expect(sent == 2)
        #expect(await w.repo.contributeCalls == 2)
    }

    @Test("The file-backed outbox survives a relaunch, is per user, and wipes with the account's health data")
    func persistence() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "group-outbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = GroupCommitmentID()
        let first = LocalGroupContributionOutboxStore(store: LocalStore(directory: folder))
        await first.update(for: alice) { box in
            box.recordZone("Asia/Tokyo", at: K.now)
            var entry = GroupContributionOutbox.Entry()
            entry.acknowledged["2026-12-01"] = AcknowledgedContributionDay(value: 4000, completed: false)
            entry.retryAfter = K.now
            box.setEntry(entry, for: id)
        }
        let relaunched = LocalGroupContributionOutboxStore(store: LocalStore(directory: folder))
        let loaded = await relaunched.outbox(for: alice)
        #expect(loaded.entry(id).acknowledged["2026-12-01"]?.value == 4000)
        #expect(loaded.zoneEras.first?.timeZoneID == "Asia/Tokyo")
        #expect(await relaunched.outbox(for: bao).commitments.isEmpty)
        await relaunched.wipeLocalData(for: alice)
        let again = LocalGroupContributionOutboxStore(store: LocalStore(directory: folder))
        #expect(await again.outbox(for: alice).commitments.isEmpty)
    }
}

private actor RecordingSyncer: GroupContributionSyncing {
    private(set) var calls: [(ignoringBackoff: Bool, window: TimeInterval, focusState: GroupContributionSourceState)] = []

    func linkedSources() async -> Set<TrackingSourceID> {
        []
    }

    func sync(
        sourceState: @escaping @Sendable (TrackingSourceID) async -> GroupContributionSourceState,
        ignoringBackoff: Bool,
        recentWindow: TimeInterval
    ) async -> GroupContributionSyncReport {
        await calls.append((ignoringBackoff, recentWindow, sourceState(.focusTimer)))
        return GroupContributionSyncReport(sent: 3, notes: ["Group note"])
    }
}

@Suite("Group contributions are hooked to the tracking sync")
struct GroupContributionHookTests {
    @Test("Every coordinator sync runs the group sync once, with the caller's recency window, and reports its notes")
    func hook() async {
        var deps = AppDependencies.preview
        let syncer = RecordingSyncer()
        deps.tracking.groupContributions = syncer
        let coordinator = TrackingCoordinator(dependencies: deps)
        let manual = await coordinator.sync()
        #expect(manual.groupDaysSent == 3 && manual.notes.contains("Group note"))
        _ = await coordinator.sync(skipIfSyncedWithin: 120)
        let calls = await syncer.calls
        #expect(calls.count == 2)
        #expect(calls[0].ignoringBackoff && calls[0].window == 0)
        #expect(!calls[1].ignoringBackoff && calls[1].window == 120)
        #expect(calls[0].focusState == .ready, "the focus timer is always ready")
    }

    @Test("With only the outbox configured, each sync runs for whoever is signed in at that moment")
    func boundToTheCurrentUser() async throws {
        var deps = AppDependencies.preview
        let links = FakeLinks()
        deps.groupTrackingLinks = links
        deps.groupCommitments = ScriptedRepository(InMemoryGroupCommitmentRepository())
        deps.tracking.groupContributionOutbox = InMemoryGroupContributionOutboxStore()
        let first = UserID()
        let second = UserID()
        deps.currentUserID = first
        _ = await TrackingCoordinator(dependencies: deps).sync()
        deps.currentUserID = second
        _ = await TrackingCoordinator(dependencies: deps).sync()
        let asked = await links.askedFor
        #expect(asked.contains(first) && asked.contains(second))
        #expect(
            try #require(asked.firstIndex(of: second)) > #require(asked.lastIndex(of: first)),
            "the second sync never asked about the first account again"
        )
    }

    @Test("Without a group syncer a sync is unchanged")
    func absent() async {
        let coordinator = TrackingCoordinator(dependencies: .preview)
        let report = await coordinator.sync()
        #expect(report.groupDaysSent == 0)
    }
}
