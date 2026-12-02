import Foundation
import InItFixtures
import Testing
@testable import InItCore

/// Planner output sent through the in-memory repository (which obeys the same rules as the server), then read
/// back the way a member's screen reads it.
@Suite("Group contributions through the commitment engine")
struct GroupContributionEngineTests {
    typealias K = ContributionTestKit

    private let alice = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000B1")!)
    private let bao = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000B2")!)
    private let cleo = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000B3")!)
    /// Thursday 3 December 2026, 20:00 UTC: already Friday 4 December in Tokyo, still Thursday in Los Angeles.
    private let now = Date(timeIntervalSince1970: 1_796_328_000)

    private func repository(
        _ commitment: GroupCommitment,
        _ participations: [CommitmentParticipation]
    ) -> InMemoryGroupCommitmentRepository {
        let moment = now
        return InMemoryGroupCommitmentRepository(
            seed: GroupCommitmentBook(commitments: [commitment], participations: participations),
            environment: CommitmentEnvironment(now: { moment })
        )
    }

    private func member(
        _ c: GroupCommitment, _ user: UserID, zone: String, sharing: SharingDetail = .amount, consent: Bool = false, target: Double? = nil
    ) -> CommitmentParticipation {
        K.participation(
            c,
            zone: zone,
            sharing: sharing,
            consent: consent,
            joined: K.instant(2026, 11, 30, 0, zone: zone),
            target: target,
            user: user
        )
    }

    /// Plans from `events` and sends every planned day, as the sync service would on a first run.
    @discardableResult
    private func feed(
        _ c: GroupCommitment, _ p: CommitmentParticipation, source: TrackingSourceID = .healthSteps, events: [TrackingEvent],
        into repo: InMemoryGroupCommitmentRepository
    ) async throws -> GroupContributionPlan {
        let plan = GroupContributionPlanner.plan(.init(
            commitment: c, userID: p.userID, participation: p, source: source, events: events,
            zoneEras: [ContributionZoneEra(since: .distantPast, timeZoneID: p.timeZoneID)], now: now
        ))
        for day in plan.days {
            try await repo.contribute(day.contribution(commitmentID: c.id, userID: p.userID, recordedAt: now), viewer: p.userID)
        }
        return plan
    }

    @Test("Together: members' days in three time zones add up toward one target, and a done-or-not member still counts")
    func together() async throws {
        let c = try K.commitment(mode: .together, daily: 5000)
        let a = member(c, alice, zone: "UTC")
        let b = member(c, bao, zone: "Asia/Tokyo", sharing: .completionOnly)
        let k = member(c, cleo, zone: "America/Los_Angeles")
        let repo = repository(c, [a, b, k])
        try await feed(c, a, events: [K.dayEvent("2026-11-30", 6000), K.dayEvent("2026-12-01", 7000)], into: repo)
        // Bao's Friday is already here: it is Bao's today, so it is sent.
        let plan = try await feed(c, b, events: [K.dayEvent("2026-12-01", 5000), K.dayEvent("2026-12-04", 3000)], into: repo)
        #expect(plan.days.map(\.day) == [K.day(2026, 12, 1), K.day(2026, 12, 4)])
        try await feed(c, k, events: [K.dayEvent("2026-12-01", 4000), K.dayEvent("2026-12-04", 999)], into: repo)

        let snapshot = try await repo.snapshot(c.id, viewer: alice)
        let progress = snapshot.progress(viewer: alice, now: now)
        // Cleo's Friday is her future (she is still on Thursday), so it was never planned.
        let expected: Double = 6000 + 7000 + 5000 + 3000 + 4000
        #expect(progress.total == expected)
        // Alice cannot read Bao's amounts; they still count in the total.
        #expect(snapshot.contributions.filter { $0.userID == bao }.allSatisfy { $0.value == 0 })
        #expect(progress.row(for: bao)?.amount == nil)
        #expect(progress.row(for: cleo)?.amount == 4000)
    }

    @Test("Together: sending the same plan again, or a revised day, never double counts")
    func togetherRevision() async throws {
        let c = try K.commitment(mode: .together, daily: 5000)
        let a = member(c, alice, zone: "UTC")
        let repo = repository(c, [a])
        try await feed(c, a, events: [K.dayEvent("2026-12-01", 4000)], into: repo)
        try await feed(c, a, events: [K.dayEvent("2026-12-01", 4000)], into: repo)
        #expect(try await repo.snapshot(c.id, viewer: alice).progress(viewer: alice, now: now).total == 4000)
        try await feed(c, a, events: [K.dayEvent("2026-12-01", 9000)], into: repo)
        #expect(try await repo.snapshot(c.id, viewer: alice).progress(viewer: alice, now: now).total == 9000)
        try await feed(c, a, events: [K.dayEvent("2026-12-01", 2500)], into: repo)
        #expect(try await repo.snapshot(c.id, viewer: alice).progress(viewer: alice, now: now).total == 2500)
    }

    @Test("Side by side: each member keeps their own target; the group's consistency counts kept days")
    func sideBySide() async throws {
        let c = try K.commitment(mode: .sideBySide, daily: 8000)
        let a = member(c, alice, zone: "UTC")
        let b = member(c, bao, zone: "Asia/Tokyo", target: 3000)
        let repo = repository(c, [a, b])
        let days = ["2026-12-01", "2026-12-02"]
        try await feed(c, a, events: days.map { K.dayEvent($0, 5000) }, into: repo)
        try await feed(c, b, events: days.map { K.dayEvent($0, 5000) }, into: repo)
        let progress = try await repo.snapshot(c.id, viewer: alice).progress(viewer: alice, now: now)
        #expect(progress.row(for: alice)?.daysKept == 0)
        #expect(progress.row(for: bao)?.daysKept == 2)
        #expect(progress.total == nil)
        #expect(progress.ranking == nil)
        let consistency = try #require(progress.groupConsistency)
        #expect(consistency > 0 && consistency < 1)
    }

    @Test("Competitive ranks only members who consented, and only their own totals")
    func competitive() async throws {
        let c = try K.commitment(mode: .competitive, daily: 5000)
        let a = member(c, alice, zone: "UTC", consent: true)
        let b = member(c, bao, zone: "Asia/Tokyo", consent: true)
        let k = member(c, cleo, zone: "America/Los_Angeles", sharing: .amount, consent: false)
        let repo = repository(c, [a, b, k])
        try await feed(c, a, events: [K.dayEvent("2026-12-01", 7000), K.dayEvent("2026-12-02", 3000)], into: repo)
        try await feed(c, b, events: [K.dayEvent("2026-12-01", 12_000)], into: repo)
        let refused = try await feed(c, k, events: [K.dayEvent("2026-12-01", 99_000)], into: repo)
        #expect(refused.skipped == .notRankable && refused.days.isEmpty)
        // Even if a client sent it anyway, the repository refuses a member who never agreed.
        await #expect(throws: GroupCommitmentError.self) {
            try await repo.contribute(
                CommitmentContribution(
                    commitmentID: c.id,
                    userID: cleo,
                    day: K.day(2026, 12, 1),
                    value: 99_000,
                    completed: true,
                    recordedAt: now
                ),
                viewer: cleo
            )
        }
        let ranking = try #require(try await repo.snapshot(c.id, viewer: alice).progress(viewer: alice, now: now).ranking)
        #expect(ranking.map(\.userID) == [bao, alice])
        #expect(ranking.map(\.score) == [12_000, 10_000])
    }

    @Test("A sensitive metric can never be ranked, and a personal-only source only ever sends ticks")
    func sensitiveNeverRanked() async throws {
        for tags in [Set<SensitiveMetricTag>([.sleep]), [.weightLoss], [.calorieRestriction], [.fasting], [.bodyComposition]] {
            #expect(throws: GroupCommitmentError.self) {
                _ = try K.commitment(mode: .competitive, source: .healthSteps, tags: tags)
            }
        }
        #expect(throws: GroupCommitmentError.self) {
            _ = try K.commitment(mode: .competitive, source: .healthSleep, unit: "hours", category: .sleep)
        }
        let c = try K.commitment(mode: .together, source: .healthSleep, unit: "hours", category: .sleep, tags: [.sleep], daily: 7)
        let a = member(c, alice, zone: "UTC")
        let repo = repository(c, [a])
        let night = K.dayEvent("2026-12-01", 8 * 3600, source: .healthSleep, unit: .seconds, prefix: "night")
        try await feed(c, a, source: .healthSleep, events: [night], into: repo)
        let snapshot = try await repo.snapshot(c.id, viewer: alice)
        #expect(snapshot.contributions.allSatisfy { $0.value == 0 && $0.completed })
        let progress = snapshot.progress(viewer: alice, now: now)
        #expect(progress.ranking == nil)
        #expect(progress.totalCountsKeptDays)
        #expect(progress.total == 1)
    }

    @Test("Someone else's participation is never planned for me")
    func noCrossAccountPlanning() throws {
        let c = try K.commitment()
        let theirs = member(c, bao, zone: "UTC")
        let plan = GroupContributionPlanner.plan(.init(
            commitment: c, userID: alice, participation: theirs, source: .healthSteps, events: [K.dayEvent("2026-12-01", 9000)], now: now
        ))
        #expect(plan.days.isEmpty && plan.skipped == .notTakingPart)
    }

    @Test("The in-memory outbox keeps each account's days apart and wipes only one")
    func outboxIsPerUser() async {
        let store = InMemoryGroupContributionOutboxStore()
        let id = GroupCommitmentID()
        await store.update(for: alice) { box in
            var entry = GroupContributionOutbox.Entry()
            entry.acknowledged["2026-12-01"] = AcknowledgedContributionDay(value: 10, completed: true)
            box.setEntry(entry, for: id)
        }
        #expect(await store.outbox(for: bao).commitments.isEmpty)
        #expect(await store.outbox(for: alice).entry(id).acknowledged.count == 1)
        await store.update(for: bao) { $0.setEntry(GroupContributionOutbox.Entry(), for: id) }
        await store.wipeLocalData(for: alice)
        #expect(await store.outbox(for: alice).commitments.isEmpty)
        #expect(await store.outbox(for: bao).commitments.count == 1)
    }
}
