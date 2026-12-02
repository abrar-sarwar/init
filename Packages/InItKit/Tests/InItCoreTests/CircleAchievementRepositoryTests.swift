import Foundation
import InItFixtures
import Testing
@testable import InItCore

/// The catalog lives twice: in `CircleAchievementCatalog` and in `supabase/migrations/0023_circle_achievements.sql`.
/// This pins them together and checks the migration's privacy and authorization rules in text.
@Suite("Circle achievements: catalog and migration 0023")
struct CircleAchievementSeedTests {
    static func literal(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    static func snake(_ text: String) -> String {
        text.reduce(into: "") { result, character in
            if character.isUppercase {
                result += "_" + character.lowercased()
            } else {
                result.append(character)
            }
        }
    }

    static func row(_ definition: CircleAchievementDefinition) -> String {
        let fields = [
            literal(definition.id.rawValue), String(definition.version), literal(definition.title), literal(definition.detail),
            literal(definition.artworkID), literal(definition.rarity.rawValue), String(definition.target),
            literal(snake(definition.rule.rawValue)), String(definition.minimumMembers), definition.rewardID.map(literal) ?? "null",
        ]
        return "  (" + fields.joined(separator: ", ") + ")"
    }

    static func migration(named name: String) throws -> String {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return try String(contentsOf: url.appending(path: "supabase/migrations/\(name)"), encoding: .utf8)
    }

    static var migration: String {
        get throws {
            var url = URL(fileURLWithPath: #filePath)
            for _ in 0 ..< 5 {
                url.deleteLastPathComponent()
            }
            return try String(contentsOf: url.appending(path: "supabase/migrations/0023_circle_achievements.sql"), encoding: .utf8)
        }
    }

    @Test("The migration's seed rows are the Swift catalog, one for one")
    func seedMatches() throws {
        let sql = try Self.migration
        for definition in CircleAchievementCatalog.definitions {
            #expect(sql.contains(Self.row(definition)), "\(definition.id) differs between Swift and 0023")
        }
        let rows = sql.components(separatedBy: "\n").filter { $0.hasPrefix("  ('circle-") }
        #expect(rows.count == CircleAchievementCatalog.definitions.count)
    }

    @Test("The thresholds in the SQL are the Swift constants")
    func thresholds() throws {
        let sql = try Self.migration
        #expect(CircleAchievementThresholds.steadyNumerator == 3 && CircleAchievementThresholds.steadyDenominator == 5)
        #expect(sql.contains("* 5 >= tally.participating * 3"))
        #expect(sql.contains("interval '24 hours'") && CircleAchievementThresholds.creationLeadHours == 24)
        // 0028 removed the ceiling guard: the latest definition reads no `ceilinged` set, and a day is clamped, not refused.
        let fixes = try Self.migration(named: "0028_review_fixes.sql")
        #expect(!fixes.contains("ceilinged") && fixes.contains("least(day_value, least(10000000"))
        #expect(sql.contains(">= 3 as is_real") && CircleAchievementThresholds.minimumKeptDaysPerMember == 3)
        #expect(sql.contains("quiet >= 5") && CircleAchievementThresholds.quietGapDays == 5)
        #expect(sql.contains("- window_start < 3") && CircleAchievementThresholds.returnWindowDays == 3)
        #expect(sql.contains("30 an hour") || sql.contains(">= 30"))
    }

    @Test("Nothing can write an unlock, and the tables name no person")
    func authorization() throws {
        let sql = try Self.migration
        for table in ["circle_achievements", "circle_achievement_progress", "circle_cosmetics", "circle_evaluation_runs"] {
            #expect(sql.contains("revoke all on table public.\(table) from public, anon, authenticated;"), "\(table) keeps API roles out")
            #expect(!sql.contains("grant insert on table public.\(table)") && !sql.contains("grant update on table public.\(table)"))
        }
        #expect(sql.contains("unique (circle_id, achievement_id)"))
        #expect(sql.contains("unique (circle_id, reward_id)"))
        #expect(sql.contains("set search_path = ''"))
        #expect(!sql.contains("service" + "_role"))
    }

    @Test("Every circle reward is a decoration the reward catalog knows")
    func rewardsExist() {
        for definition in CircleAchievementCatalog.definitions {
            guard let reward = definition.rewardID else { continue }
            #expect(RewardCatalog.standard.definition(reward) != nil, "\(reward) is in the reward catalog")
        }
        #expect(CircleAchievementCatalog.earnedDecorationIDs == ["fireflies", "lanterns"])
    }
}

@Suite("Circle achievements: the on-device store and the cache")
struct CircleAchievementRepositoryTests {
    typealias K = CircleTestKit
    private let viewer = K.people[0]
    private let other = K.people[1]

    /// Both people keep eight days of a side by side commitment in a circle the viewer owns.
    private func world(now: Date) throws -> (CircleAchievementEnvironment, [CommitmentSnapshot]) {
        let commitment = try GroupCommitment(
            id: K.commitmentID, circleID: K.circle, creatorID: viewer, title: "Read", mode: .sideBySide,
            metric: CommitmentMetric(category: .reading, unitLabel: "days"), dailyTarget: 1, restDaysPerWeek: 0,
            startDay: K.origin, endDay: K.origin.adding(days: 59), createdAt: K.createdAt()
        )
        func person(_ user: UserID) -> CommitmentParticipation {
            CommitmentParticipation(
                commitmentID: commitment.id, userID: user, state: .joined, settings: ParticipationSettings(timeZoneID: "UTC"),
                joinedAt: MemberCalendar.startOfDay(K.origin, timeZoneID: "UTC")
            )
        }
        var contributions: [CommitmentContribution] = []
        for user in [viewer, other] {
            for offset in 0 ..< 8 {
                let day = K.origin.adding(days: offset)
                contributions.append(CommitmentContribution(
                    commitmentID: commitment.id, userID: user, day: day, value: 0, completed: true,
                    recordedAt: MemberCalendar.startOfDay(day, timeZoneID: "UTC").addingTimeInterval(18 * 3600)
                ))
            }
        }
        let snapshot = CommitmentSnapshot(
            commitment: commitment, participations: [person(viewer), person(other)], contributions: contributions, names: [:],
            viewerRole: .owner
        )
        let environment = CircleAchievementEnvironment(
            circles: { user in user == K.people[0] || user == K.people[1] ? [K.circle] : [] },
            role: { user, _ in user == K.people[0] ? .owner : (user == K.people[1] ? .member : nil) },
            snapshots: { _, _ in [snapshot] },
            now: { now }
        )
        return (environment, [snapshot])
    }

    private var later: Date {
        MemberCalendar.startOfDay(K.day(20), timeZoneID: "UTC").addingTimeInterval(9 * 3600)
    }

    @Test("A member's evaluation unlocks from the circle's own days; a second evaluation changes nothing")
    func evaluates() async throws {
        let (environment, _) = try world(now: later)
        let repository = InMemoryCircleAchievementRepository(environment: environment)
        let first = try await repository.evaluate(circleID: K.circle, viewer: viewer)
        #expect(first.unlockedIDs.contains(.circleSteadyWeek))
        #expect(first.ownedRewardIDs == ["decoration:fireflies"])
        let again = try await repository.evaluate(circleID: K.circle, viewer: other)
        #expect(again.unlocks == first.unlocks, "one unlock per circle and achievement, the same row")
        #expect(again.progress(for: .circleDays25)?.progress == 16)
        #expect(first.unlock(.circleSteadyWeek)?.evidence.memberCount == 2)
    }

    @Test("A non-member cannot evaluate, and is told about no circle")
    func nonMember() async throws {
        let (environment, _) = try world(now: later)
        let repository = InMemoryCircleAchievementRepository(environment: environment)
        await #expect(throws: CircleAchievementError.notAMember) {
            _ = try await repository.evaluate(circleID: K.circle, viewer: K.people[3])
        }
        #expect(try await repository.states(viewer: K.people[3], circleID: nil).isEmpty)
    }

    @Test("Evaluating is limited to 30 an hour for a person and circle")
    func rateLimit() async throws {
        let (environment, _) = try world(now: later)
        let repository = InMemoryCircleAchievementRepository(environment: environment)
        for _ in 0 ..< InMemoryCircleAchievementRepository.evaluationsPerHour {
            _ = try await repository.evaluate(circleID: K.circle, viewer: viewer)
        }
        await #expect(throws: CircleAchievementError.rateLimited) {
            _ = try await repository.evaluate(circleID: K.circle, viewer: viewer)
        }
        // Someone else is not limited by it.
        _ = try await repository.evaluate(circleID: K.circle, viewer: other)
    }

    @Test("A blocked member's days are ignored for the person who blocked them")
    func blocked() async throws {
        let (base, _) = try world(now: later)
        var environment = base
        environment.hidden = { _ in [K.people[1]] }
        let repository = InMemoryCircleAchievementRepository(environment: environment)
        let state = try await repository.evaluate(circleID: K.circle, viewer: viewer)
        #expect(state.unlocks.isEmpty)
    }

    @Test("A decoration can only be applied by an owner or admin, and only one the circle owns")
    func decorations() async throws {
        let (base, _) = try world(now: later)
        let applied = Applied()
        var environment = base
        environment.setPodDecoration = { _, decoration in await applied.set(decoration) }
        let repository = InMemoryCircleAchievementRepository(environment: environment)
        await #expect(throws: CircleAchievementError.rewardNotOwned) {
            try await repository.applyDecoration("decoration:fireflies", to: K.circle, viewer: viewer)
        }
        _ = try await repository.evaluate(circleID: K.circle, viewer: viewer)
        await #expect(throws: CircleAchievementError.notAMember) {
            try await repository.applyDecoration("decoration:fireflies", to: K.circle, viewer: other)
        }
        await #expect(throws: CircleAchievementError.rewardNotOwned) {
            try await repository.applyDecoration("decoration:lanterns", to: K.circle, viewer: viewer)
        }
        try await repository.applyDecoration("decoration:fireflies", to: K.circle, viewer: viewer)
        #expect(await applied.value == "fireflies")
        try await repository.applyDecoration("decoration:confetti", to: K.circle, viewer: viewer)
        #expect(await applied.value == "confetti")
        try await repository.applyDecoration(nil, to: K.circle, viewer: viewer)
        #expect(await applied.value == nil)
    }

    @Test("An unlock publishes one circle-wide feed event with a title and no person")
    func feedEvent() async throws {
        let (base, _) = try world(now: later)
        let published = Published()
        var environment = base
        environment.publish = { event, _ in await published.add(event) }
        let repository = InMemoryCircleAchievementRepository(environment: environment)
        _ = try await repository.evaluate(circleID: K.circle, viewer: viewer)
        _ = try await repository.evaluate(circleID: K.circle, viewer: other)
        let events = await published.events
        #expect(events.count == 1, "only the steady week was earned, and evaluating twice announced it once")
        #expect(events.first?.achievementID == "circle-steady-week")
        #expect(events.allSatisfy { $0.actorID == nil && $0.isCircleAchievement && $0.kind == .achievementUnlocked })
        #expect(Set(events.map(\.idempotencyKey)).count == events.count, "each achievement is announced once")
        for event in events {
            #expect(ActivityRules.isVisible(event, to: other, hidden: [], hiddenKinds: []))
        }
    }

    // MARK: Cache

    @Test("The last answer is served when the live one fails, and survives a new repository over the same cache")
    func offline() async throws {
        let state = CircleAchievementState(
            circleID: K.circle, unlocks: [CircleAchievementUnlock(
                circleID: K.circle, achievementID: .circleDays25, unlockedAt: Date(timeIntervalSince1970: 1_800_000_000), version: 1,
                evidence: CircleAchievementEvidence(memberCount: 2, daySpan: 13, version: 1)
            )], fetchedAt: Date(timeIntervalSince1970: 1_800_000_100)
        )
        let remote = FakeCircleAchievementRemote(states: [state])
        let cache = InMemoryCircleAchievementCache()
        let online = CachedCircleAchievementRepository(live: remote, cache: cache)
        #expect(try await online.states(viewer: viewer, circleID: nil) == [state])
        await remote.setOffline(true)
        #expect(try await online.states(viewer: viewer, circleID: nil) == [state], "offline: the last known data")
        #expect(try await online.states(viewer: viewer, circleID: K.circle) == [state])
        #expect(try await online.states(viewer: viewer, circleID: CircleID()).isEmpty)
        // Another person's cache is empty, and with no signal and no cache the error is honest.
        await #expect(throws: CircleAchievementError.unavailable) {
            _ = try await online.states(viewer: other, circleID: nil)
        }
        await #expect(throws: CircleAchievementError.unavailable) {
            _ = try await online.evaluate(circleID: K.circle, viewer: viewer)
        }
    }

    @Test("A circle the person has left is dropped from the cache on the next full read")
    func leftCircle() async throws {
        let kept = CircleAchievementState(circleID: K.circle, fetchedAt: .distantPast)
        let gone = CircleAchievementState(circleID: CircleID(), fetchedAt: .distantPast)
        let remote = FakeCircleAchievementRemote(states: [kept, gone])
        let cache = InMemoryCircleAchievementCache()
        let repository = CachedCircleAchievementRepository(live: remote, cache: cache)
        _ = try await repository.states(viewer: viewer, circleID: nil)
        let remaining = FakeCircleAchievementRemote(states: [kept])
        _ = try await CachedCircleAchievementRepository(live: remaining, cache: cache).states(viewer: viewer, circleID: nil)
        #expect(await cache.load(viewer: viewer).map(\.circleID) == [K.circle])
    }
}

private actor Applied {
    var value: String?
    func set(_ new: String?) {
        value = new
    }
}

private actor Published {
    var events: [CircleActivityEvent] = []
    func add(_ event: CircleActivityEvent) {
        events.append(event)
    }
}
