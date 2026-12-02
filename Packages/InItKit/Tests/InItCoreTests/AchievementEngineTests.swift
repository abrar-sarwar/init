import Foundation
import InItCore
import Testing

/// Exact unlock boundaries for every catalog entry, plus the engine's guarantees: idempotent,
/// order-independent, replayable, version-safe, and never shaming.
@Suite("Achievement engine and catalog")
struct AchievementEngineTests {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static let base = AchievementSeason.utc(2026, 12, 10).addingTimeInterval(12 * 3600)

    static func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    static func day(_ date: Date) -> DayKey {
        DayKey(date, calendar: utc)
    }

    /// `n` distinct qualifying events for `definition`, one per hour from `start`, inside its window.
    static func sample(_ definition: AchievementDefinition, count n: Int, start: Date? = nil) -> [AchievementEvent] {
        let begin = start ?? definition.window?.start.addingTimeInterval(3600) ?? base
        func at(_ i: Int) -> Date {
            begin.addingTimeInterval(Double(i) * 3600 * 25) // a new calendar day every event
        }
        return (0 ..< n).map { i in
            let goal = GoalID(uuid(1))
            let dayKey = day(at(i))
            switch definition.rule {
            case let .count(counter):
                switch counter {
                case .goalsCreated: return .commitmentCreated(goalID: GoalID(uuid(100 + i)), at: at(i))
                case .commitmentsCompleted, .anyActivity:
                    return .commitmentCompleted(
                        goalID: goal, periodKey: "p\(i)", at: at(i), dayKey: dayKey, scheduledDaily: true, beforeNineAM: false
                    )
                case .circleCommitmentsCompleted:
                    return .commitmentCompleted(
                        goalID: goal, periodKey: "p\(i)", at: at(i), dayKey: dayKey, circleID: CircleID(uuid(9)),
                        scheduledDaily: true, beforeNineAM: false
                    )
                case .circlesJoinedOrCreated: return .circleJoined(circleID: CircleID(uuid(200 + i)), at: at(i), atCreation: false)
                case .circlesCreated: return .circleCreated(circleID: CircleID(uuid(200 + i)), at: at(i))
                case .circlesAtCreation: return .circleJoined(circleID: CircleID(uuid(200 + i)), at: at(i), atCreation: true)
                case .challengesJoined: return .challengeJoined(challengeID: "c\(i)", at: at(i))
                case .challengesCompleted: return .challengeCompleted(challengeID: "c\(i)", collective: false, at: at(i))
                case .collectiveChallengesCompleted: return .challengeCompleted(challengeID: "c\(i)", collective: true, at: at(i))
                case .challengeContributions: return .challengeContributed(challengeID: "c\(i)", at: at(i))
                case .journeysShared: return .journeyShared(journeyID: "j\(i)", at: at(i))
                case .focusSessions: return .focusSessionCompleted(sessionID: "s\(i)", minutes: 5, at: at(i), dayKey: dayKey)
                case .focusDays, .deepFocusSessions, .sharedFocusSessions, .wholeCircleFocusSessions:
                    return .focusSessionDetail(
                        sessionID: "s\(i)", minutes: 90, at: at(i), dayKey: dayKey, domain: .study,
                        partners: counter == .focusDays || counter == .deepFocusSessions ? [] : [UserID(uuid(7))],
                        wholeCircle: counter == .wholeCircleFocusSessions
                    )
                case .activeDays: return .progressUpdated(goalID: goal, at: at(i), dayKey: dayKey)
                case .verifiedWorkoutDays: return .workoutCompleted(dayKey: dayKey, verified: true, at: at(i))
                case .earlyMorningDays:
                    return .commitmentCompleted(
                        goalID: goal, periodKey: "p\(i)", at: at(i), dayKey: dayKey, scheduledDaily: true, beforeNineAM: true
                    )
                }
            case .streak:
                return .consistencyMilestone(goalID: goal, streakDays: i + 1, at: at(i), dayKey: dayKey)
            case let .sum(sum):
                switch sum {
                case .focusMinutes: return .focusSessionCompleted(sessionID: "s\(i)", minutes: 1, at: at(i), dayKey: dayKey)
                case .studyFocusMinutes, .sharedFocusMinutes, .sharedStudyFocusMinutes:
                    return .focusSessionDetail(
                        sessionID: "s\(i)", minutes: 1, at: at(i), dayKey: dayKey, domain: .study, partners: [UserID(uuid(7))],
                        wholeCircle: false
                    )
                case .steps: return .healthDayTotal(.steps, dayKey: dayKey, value: 1, at: at(i))
                case .distanceMeters: return .healthDayTotal(.distanceMeters, dayKey: dayKey, value: 1, at: at(i))
                case .flightsClimbed: return .healthDayTotal(.flightsClimbed, dayKey: dayKey, value: 1, at: at(i))
                case .mindfulMinutes: return .healthDayTotal(.mindfulMinutes, dayKey: dayKey, value: 1, at: at(i))
                }
            case .encouragement:
                return .encouragementSent(to: "person\(i)", tapID: "t", at: at(i), dayKey: dayKey)
            case let .comeback(gap):
                // Completions `gap + 1` days apart: each one after the first is a comeback.
                let when = begin.addingTimeInterval(Double(i * (gap + 1)) * 86_400)
                return .commitmentCompleted(
                    goalID: goal, periodKey: "p\(i)", at: when, dayKey: Self.day(when), scheduledDaily: true, beforeNineAM: false
                )
            case .partnerSessions:
                return .focusSessionDetail(
                    sessionID: "s\(i)", minutes: 30, at: at(i), dayKey: dayKey, domain: .study, partners: [UserID(uuid(7))],
                    wholeCircle: false
                )
            case let .milo(kind):
                return .miloMilestone(kind, value: i + 1, at: at(i))
            }
        }
    }

    /// Big sums are produced by one event carrying the value, so the boundary test stays fast.
    static func boundaryEvents(_ definition: AchievementDefinition, value: Int) -> [AchievementEvent] {
        guard value > 0 else { return [] }
        switch definition.rule {
        case let .sum(sum) where [.studyFocusMinutes, .sharedFocusMinutes, .sharedStudyFocusMinutes].contains(sum):
            return [.focusSessionDetail(
                sessionID: "one", minutes: value, at: base, dayKey: day(base), domain: .study, partners: [UserID(uuid(7))],
                wholeCircle: false
            )]
        case let .sum(sum) where sum != .focusMinutes:
            let metric: HealthTotalMetric = switch sum {
            case .steps: .steps
            case .distanceMeters: .distanceMeters
            case .flightsClimbed: .flightsClimbed
            default: .mindfulMinutes
            }
            return [.healthDayTotal(metric, dayKey: day(base), value: Double(value), at: base)]
        case .sum:
            return [.focusSessionCompleted(sessionID: "one", minutes: value, at: base, dayKey: day(base))]
        case .comeback:
            // value = completions; comebacks = value (the first completion is not a comeback)
            return sample(definition, count: value + 1)
        case .encouragement:
            // Spread over days so the daily cap never interferes with the boundary.
            return sample(definition, count: value)
        default:
            return sample(definition, count: value)
        }
    }

    func unlockTime(_ definition: AchievementDefinition, _ events: [AchievementEvent]) -> Date? {
        AchievementEvaluator.evaluate(definition, events: AchievementEvaluator.unique(events)).unlockedAt
    }

    // MARK: Catalog

    @Test("Every catalog entry has a stable id, copy, artwork, category, a positive target and valid copy")
    func catalogIsWellFormed() {
        let all = AchievementCatalog.definitions
        #expect(Set(all.map(\.id)).count == all.count, "ids are unique")
        #expect(all.count >= 30)
        for definition in all {
            #expect(!definition.title.isEmpty && !definition.detail.isEmpty && !definition.artworkID.isEmpty)
            #expect(definition.target > 0 && definition.version >= 1)
        }
        for category in AchievementCategory.allCases {
            #expect(all.contains { $0.category == category }, "\(category) has entries")
        }
        for rarity in AchievementRarity.allCases {
            #expect(all.contains { $0.rarity == rarity }, "\(rarity) has entries")
        }
    }

    @Test("The original nine achievements keep their ids and are in the catalog")
    func originalNineKept() {
        // `.firstLeaf` is the one later addition to the legacy list: given by finishing onboarding, with
        // no rule and no server row, so it is not one of the nine that have definitions.
        let originals: [AchievementID] = AchievementCatalog.all.map(\.id).filter { $0 != .firstLeaf }
        #expect(originals.count == 9)
        for id in originals {
            #expect(AchievementCatalog.definition(id) != nil, "\(id) kept")
        }
        #expect(AchievementID.firstGoal.rawValue == "first-goal")
        #expect(AchievementID.challengeFinisher.rawValue == "challenge-finisher")
    }

    @Test("Rewards named by definitions are real cosmetics the catalog hands out for that achievement")
    func rewardsMatchCosmetics() {
        for definition in AchievementCatalog.definitions {
            guard let reward = definition.rewardID else { continue }
            let granted = CosmeticCatalog.standard.rewards(for: definition.id).map(\.description)
            #expect(granted.contains(reward), "\(definition.id) -> \(reward)")
        }
    }

    @Test("Health-derived achievements are private by default and never server-eligible")
    func healthIsPrivate() {
        for definition in AchievementCatalog.definitions where definition.healthDerived {
            #expect(definition.defaultVisibility == .privateOnly)
            #expect(!definition.serverEligible)
        }
        let health = Set(AchievementCatalog.definitions.filter(\.healthDerived).map(\.id))
        #expect(health == [.roadRunner, .theLongWay, .gymRegular, .aboveAndBeyond, .atPeace])
    }

    // MARK: Exact boundaries

    @Test("Each achievement unlocks at its target and not one short of it", arguments: AchievementCatalog.definitions)
    func exactBoundary(_ definition: AchievementDefinition) {
        let below = Self.boundaryEvents(definition, value: definition.target - 1)
        let at = Self.boundaryEvents(definition, value: definition.target)
        #expect(unlockTime(definition, below) == nil, "\(definition.id) must not unlock at \(definition.target - 1)")
        #expect(unlockTime(definition, at) != nil, "\(definition.id) must unlock at \(definition.target)")
        // Unlock time is the time of the event that crossed, not "now".
        let crossing = AchievementEvaluator.ordered(at).last { event in
            unlockTime(definition, at.filter { $0.occurredAt <= event.occurredAt }) != nil
                && unlockTime(definition, at.filter { $0.occurredAt < event.occurredAt }) == nil
        }
        #expect(unlockTime(definition, at) == crossing?.occurredAt)
    }

    @Test("Events outside a seasonal window do not count")
    func windowsAreRespected() throws {
        let winter = try #require(AchievementCatalog.definition(.winterSprout))
        let before = AchievementSeason.winter2026.start.addingTimeInterval(-86_400 * 40)
        let outside = Self.sample(winter, count: winter.target, start: before)
        #expect(unlockTime(winter, outside) == nil)
        let inside = Self.sample(winter, count: winter.target)
        #expect(unlockTime(winter, inside) != nil)
        // 19 in the window plus any number outside is still 19.
        #expect(unlockTime(winter, Self.sample(winter, count: winter.target - 1) + outside) == nil)
    }

    @Test("Day One only counts activity inside the launch window")
    func dayOne() throws {
        let definition = try #require(AchievementCatalog.definition(.dayOne))
        let late = AchievementSeason.launch.end.addingTimeInterval(86_400)
        #expect(unlockTime(definition, [.commitmentCreated(goalID: GoalID(Self.uuid(1)), at: late)]) == nil)
        #expect(unlockTime(definition, [.commitmentCreated(goalID: GoalID(Self.uuid(1)), at: Self.base)]) == Self.base)
    }

    // MARK: Encourager

    @Test("Repeated taps on one person count once per day")
    func encouragerRepeatTaps() throws {
        let definition = try #require(AchievementCatalog.definition(.theEncourager))
        let taps = (0 ..< 40).map {
            AchievementEvent.encouragementSent(
                to: "alex",
                tapID: "tap\($0)",
                at: Self.base.addingTimeInterval(Double($0)),
                dayKey: Self.day(Self.base)
            )
        }
        let state = AchievementEvaluator.evaluate(definition, events: AchievementEvaluator.unique(taps))
        #expect(state.value == 1)
        #expect(state.unlockedAt == nil)
    }

    @Test("At most five different people a day count; the same five on the next day count again")
    func encouragerDailyCap() throws {
        let definition = try #require(AchievementCatalog.definition(.theEncourager))
        func day(_ offset: Int, people: Int) -> [AchievementEvent] {
            let date = Self.base.addingTimeInterval(Double(offset) * 86_400)
            return (0 ..< people).map {
                .encouragementSent(to: "p\($0)", tapID: "t", at: date.addingTimeInterval(Double($0)), dayKey: Self.day(date))
            }
        }
        let oneBusyDay = AchievementEvaluator.unique(day(0, people: 30))
        #expect(AchievementEvaluator.evaluate(definition, events: oneBusyDay).value == 5)
        let fiveDays = AchievementEvaluator.unique((0 ..< 5).flatMap { day($0, people: 9) })
        #expect(AchievementEvaluator.evaluate(definition, events: fiveDays).value == 25)
        #expect(AchievementEvaluator.evaluate(definition, events: fiveDays).unlockedAt != nil)
        let fourDays = AchievementEvaluator.unique((0 ..< 4).flatMap { day($0, people: 9) })
        #expect(AchievementEvaluator.evaluate(definition, events: fourDays).unlockedAt == nil)
    }

    // MARK: Comeback

    @Test("A comeback is a daily completion after at least seven days with none")
    func comebackBoundary() throws {
        let definition = try #require(AchievementCatalog.definition(.comebackSeason))
        func completion(_ dayOffset: Int) -> AchievementEvent {
            let date = Self.base.addingTimeInterval(Double(dayOffset) * 86_400)
            return .commitmentCompleted(
                goalID: GoalID(Self.uuid(1)), periodKey: "p\(dayOffset)", at: date, dayKey: Self.day(date), scheduledDaily: true,
                beforeNineAM: false
            )
        }
        // Six empty days between: not yet.
        #expect(unlockTime(definition, [completion(0), completion(7)]) == nil)
        // Seven empty days between: a comeback.
        #expect(unlockTime(definition, [completion(0), completion(8)]) == completion(8).occurredAt)
        // Non-daily commitments never make a comeback (a monthly goal is not "away").
        let monthly = AchievementEvent.commitmentCompleted(
            goalID: GoalID(Self.uuid(2)), periodKey: "m1", at: Self.base.addingTimeInterval(30 * 86_400),
            dayKey: Self.day(Self.base.addingTimeInterval(30 * 86_400)), scheduledDaily: false, beforeNineAM: false
        )
        #expect(unlockTime(definition, [completion(0), monthly]) == nil)
        #expect(!definition.detail.lowercased().contains("miss"))
    }

    // MARK: Streaks and rest days

    private func monWedFriGoal() -> Goal {
        // Monday 2026-11-30 is a Monday. Weekdays are 1 = Sunday ... 7 = Saturday.
        Goal(
            ownerID: UserID(), title: "Practice", category: .music,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily),
            createdAt: AchievementSeason.utc(2026, 11, 29),
            schedule: GoalSchedule(weekdays: [2, 4, 6], timeZoneIdentifier: "UTC")
        )
    }

    @Test("A rest day never breaks a streak: Mon, Wed, Fri, Mon is a run of four")
    func restDaysDoNotBreakStreaks() {
        let goal = monWedFriGoal()
        let days = [(2026, 11, 30), (2026, 12, 2), (2026, 12, 4), (2026, 12, 7)]
        let entries = days.map {
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: AchievementSeason.utc($0.0, $0.1, $0.2).addingTimeInterval(10 * 3600))
        }
        let now = AchievementSeason.utc(2026, 12, 7).addingTimeInterval(20 * 3600)
        let result = ConsistencyStreak.milestones(for: goal, entries: entries, calendar: Self.utc, now: now)
        #expect(result.map(\.streak) == [1, 2, 3, 4])
    }

    @Test("A missed scheduled day starts a new run quietly; an open today is not a miss")
    func missedDayResetsWithoutDrama() {
        let goal = monWedFriGoal()
        let entries = [(2026, 11, 30), (2026, 12, 4), (2026, 12, 7)].map {
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: AchievementSeason.utc($0.0, $0.1, $0.2).addingTimeInterval(10 * 3600))
        }
        // Wednesday the 2nd was scheduled and skipped.
        let now = AchievementSeason.utc(2026, 12, 9).addingTimeInterval(8 * 3600) // Wednesday, nothing logged yet
        let result = ConsistencyStreak.milestones(for: goal, entries: entries, calendar: Self.utc, now: now)
        #expect(result.map(\.streak) == [1, 1, 2])
    }

    @Test("Seven scheduled days with rest days between unlock Locked In at the seventh completion")
    func lockedInWithRestDays() throws {
        var goal = monWedFriGoal()
        goal = Goal(
            id: goal.id, ownerID: goal.ownerID, title: goal.title, category: .music, target: goal.target,
            createdAt: goal.createdAt, schedule: goal.schedule
        )
        // Mon/Wed/Fri over the next three weeks: 7 scheduled days = Nov 30 ... Dec 14.
        let scheduled = [(11, 30), (12, 2), (12, 4), (12, 7), (12, 9), (12, 11), (12, 14)]
        let entries = scheduled.map {
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: AchievementSeason.utc(2026, $0.0, $0.1).addingTimeInterval(10 * 3600))
        }
        let now = AchievementSeason.utc(2026, 12, 15)
        let events = AchievementBackfill.events(goals: [goal], entries: [goal.id: entries], calendar: Self.utc, now: now)
        let definition = try #require(AchievementCatalog.definition(.lockedIn))
        let sixth = events.filter { $0.occurredAt < AchievementSeason.utc(2026, 12, 14) }
        #expect(unlockTime(definition, sixth) == nil)
        #expect(unlockTime(definition, events) == AchievementSeason.utc(2026, 12, 14).addingTimeInterval(10 * 3600))
    }

    // MARK: Health

    @Test("A growing day total counts once, at its highest value")
    func healthDayTotalsDoNotDoubleCount() throws {
        let definition = try #require(AchievementCatalog.definition(.roadRunner))
        let day = Self.day(Self.base)
        var ledger = AchievementLedger()
        ledger.apply([.healthDayTotal(.steps, dayKey: day, value: 4000, at: Self.base)], definitions: [definition], now: Self.base)
        ledger.apply([.healthDayTotal(.steps, dayKey: day, value: 9000, at: Self.base)], definitions: [definition], now: Self.base)
        ledger.apply([.healthDayTotal(.steps, dayKey: day, value: 5000, at: Self.base)], definitions: [definition], now: Self.base)
        #expect(ledger.progress(for: .roadRunner) == 9000)
        #expect(ledger.events.count == 1)
    }

    @Test("Gym Regular counts device-corroborated days only")
    func gymRegularNeedsEvidence() {
        let goal = Goal(
            ownerID: UserID(), title: "Gym", category: .fitness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: AchievementSeason.utc(2026, 1, 1)
        )
        let manual = ProgressEntry(goalID: goal.id, value: 1, recordedAt: Self.base, source: .manual)
        let device = ProgressEntry(goalID: goal.id, value: 1, recordedAt: Self.base.addingTimeInterval(86_400), source: .healthKit)
        let visit = ProgressEntry(goalID: goal.id, value: 1, recordedAt: Self.base.addingTimeInterval(2 * 86_400), source: .location)
        let events = AchievementBackfill.events(
            goals: [goal], entries: [goal.id: [manual, device, visit]], calendar: Self.utc, now: Self.base.addingTimeInterval(5 * 86_400)
        )
        let verified = events.filter {
            if case .workoutCompleted(_, true) = $0.payload {
                return true
            }
            return false
        }
        #expect(verified.count == 2, "manual check-offs are not corroborated")
    }

    @Test("Health-derived events are never server-shareable; social ones are")
    func shareability() {
        let health = AchievementEvent.healthDayTotal(.steps, dayKey: Self.day(Self.base), value: 1, at: Self.base)
        let workout = AchievementEvent.workoutCompleted(dayKey: Self.day(Self.base), verified: true, at: Self.base)
        let circle = AchievementEvent.circleCreated(circleID: CircleID(Self.uuid(1)), at: Self.base)
        #expect(!health.isServerShareable && !workout.isServerShareable)
        #expect(circle.isServerShareable)
    }
}

@Suite("Achievement ledger")
struct AchievementLedgerTests {
    private let definitions = AchievementCatalog.definitions
    private let base = AchievementEngineTests.base

    private func completions(_ count: Int, from start: Date? = nil) -> [AchievementEvent] {
        let definition = AchievementCatalog.definition(.centuryClub)!
        return AchievementEngineTests.sample(definition, count: count, start: start)
    }

    @Test("The same event twice changes nothing")
    func idempotent() {
        var ledger = AchievementLedger()
        let events = completions(3)
        ledger.apply(events, definitions: definitions, now: base)
        let snapshot = ledger
        let again = ledger.apply(events + events, definitions: definitions, now: base.addingTimeInterval(9999))
        #expect(again.isEmpty)
        #expect(ledger == snapshot)
    }

    @Test("Never re-unlocks and never removes an unlock")
    func neverReunlocks() {
        var ledger = AchievementLedger()
        let first = ledger.apply(completions(1), definitions: definitions, now: base)
        #expect(first.map(\.achievementID).contains(.firstCommitment))
        let second = ledger.apply(completions(2), definitions: definitions, now: base)
        #expect(!second.map(\.achievementID).contains(.firstCommitment))
        #expect(ledger.unlock(.firstCommitment) != nil)
        #expect(ledger.unseen.filter { $0 == "first-commitment" }.count == 1)
    }

    @Test("Replaying history gives the same unlocks at the event times, not at the time of replay")
    func backfillMatchesLiveAndKeepsHistoricalTimes() {
        let events = completions(12)
        var live = AchievementLedger()
        for event in events {
            live.apply([event], definitions: definitions, now: event.occurredAt)
        }
        var replayed = AchievementLedger()
        replayed.apply(events, definitions: definitions, now: base.addingTimeInterval(400 * 86_400))
        #expect(live.unlocks == replayed.unlocks)
        let showedUp = replayed.unlock(.firstCommitment)
        #expect(showedUp?.unlockedAt == events.first?.occurredAt)
        #expect(showedUp?.unlockedAt != base.addingTimeInterval(400 * 86_400))
    }

    @Test("Out-of-order and late events land where they belong")
    func outOfOrder() throws {
        let events = completions(7)
        var ordered = AchievementLedger()
        ordered.apply(events, definitions: definitions, now: base)
        var shuffled = AchievementLedger()
        for event in events.reversed() {
            shuffled.apply([event], definitions: definitions, now: base)
        }
        #expect(ordered.unlocks == shuffled.unlocks)

        // An offline device delivers the earliest completion last: the unlock moves earlier, never later.
        var late = AchievementLedger()
        late.apply(Array(events.dropFirst()), definitions: definitions, now: base)
        let before = try #require(late.unlock(.firstCommitment)?.unlockedAt)
        late.apply([events[0]], definitions: definitions, now: base)
        #expect(late.unlock(.firstCommitment)?.unlockedAt == events[0].occurredAt)
        #expect(try #require(late.unlock(.firstCommitment)?.unlockedAt) < before)
    }

    @Test("A version bump that raises a target keeps earned unlocks; one that lowers it unlocks from history")
    func versionBump() throws {
        let original = try #require(AchievementCatalog.definition(.betterTogether))
        let events = AchievementEngineTests.sample(original, count: 7)
        var ledger = AchievementLedger()
        ledger.apply(events, definitions: [original], now: base)
        #expect(ledger.unlock(.betterTogether) != nil)

        let raised = AchievementDefinition(
            id: original.id, version: 2, title: original.title, detail: original.detail, artworkID: original.artworkID,
            symbolName: original.symbolName, category: original.category, rarity: original.rarity, target: 20, rule: original.rule
        )
        let fresh = ledger.reevaluate(definitions: [raised], now: base)
        #expect(fresh.isEmpty)
        #expect(ledger.unlock(.betterTogether)?.definitionVersion == 1, "earned under version 1, still earned")

        let lowered = AchievementDefinition(
            id: AchievementID("new-bar"), version: 1, title: "x", detail: "y", artworkID: "z", symbolName: "star",
            category: .circle, rarity: .common, target: 3, rule: original.rule
        )
        let unlocked = ledger.reevaluate(definitions: [raised, lowered], now: base.addingTimeInterval(1_000_000))
        #expect(unlocked.map(\.achievementID) == [AchievementID("new-bar")])
        #expect(unlocked.first?.unlockedAt == events[2].occurredAt, "time of the third event, not of the update")
    }

    @Test("Silent backfill does not queue a celebration; live unlocks do")
    func celebrationQueue() {
        var ledger = AchievementLedger()
        ledger.apply(completions(1), definitions: definitions, now: base, celebrate: { _ in false })
        #expect(ledger.unseen.isEmpty)
        #expect(ledger.unlock(.firstCommitment) != nil)
        var live = AchievementLedger()
        live.apply(completions(1), definitions: definitions, now: base)
        #expect(live.unseenUnlocks.map(\.achievementID).contains(.firstCommitment))
        live.markCelebrated(.firstCommitment)
        #expect(!live.unseen.contains("first-commitment"))
    }

    @Test("Ledger survives an encode/decode round trip")
    func codable() throws {
        var ledger = AchievementLedger()
        ledger.apply(completions(8), definitions: definitions, now: base)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(AchievementLedger.self, from: encoder.encode(ledger))
        #expect(decoded == ledger)
    }

    @Test("An old earned-achievement record still decodes")
    func earnedAchievementStillDecodes() throws {
        let json = #"{"achievementID":"first-goal","earnedAt":"2026-06-10T12:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let earned = try decoder.decode(EarnedAchievement.self, from: Data(json.utf8))
        #expect(earned.achievementID == .firstGoal)
    }

    // MARK: Sync queue and reconcile

    @Test("Unlocks queue for sync with exponential backoff, and a retry never duplicates")
    func syncQueueAndBackoff() {
        var ledger = AchievementLedger()
        ledger.apply(completions(1), definitions: definitions, now: base)
        let key = "unlock:first-commitment"
        #expect(ledger.dueSyncs(now: base).map(\.idempotencyKey).contains(key))
        ledger.markSyncFailed(key, now: base)
        #expect(!ledger.dueSyncs(now: base).map(\.idempotencyKey).contains(key))
        #expect(ledger.dueSyncs(now: base.addingTimeInterval(30)).map(\.idempotencyKey).contains(key))
        ledger.markSyncFailed(key, now: base.addingTimeInterval(30))
        #expect(ledger.pendingSync.first { $0.idempotencyKey == key }?.nextAttemptAt == base.addingTimeInterval(30 + 60))
        #expect(AchievementSyncPolicy.delay(afterFailures: 20) == AchievementSyncPolicy.maximumDelay)
        ledger.markSynced(key)
        #expect(!ledger.pendingSync.contains { $0.idempotencyKey == key })
        // Replaying the same events does not queue it again.
        ledger.apply(completions(1), definitions: definitions, now: base)
        #expect(!ledger.pendingSync.contains { $0.idempotencyKey == key })
    }

    @Test("Health-derived unlocks are not synced unless the person widens their visibility")
    func healthUnlocksStayLocal() throws {
        let definition = try #require(AchievementCatalog.definition(.atPeace))
        var ledger = AchievementLedger()
        ledger.apply(
            [.healthDayTotal(.mindfulMinutes, dayKey: AchievementEngineTests.day(base), value: 120, at: base)],
            definitions: [definition], now: base
        )
        #expect(ledger.unlock(.atPeace) != nil)
        #expect(ledger.pendingSync.isEmpty)
        ledger.setVisibility(.friends, for: .atPeace, definition: definition, now: base)
        #expect(ledger.pendingSync.map(\.achievementID) == [.atPeace])
    }

    @Test("Narrowing a synced health-derived unlock to private queues a sync; an unsynced one just leaves the queue")
    func narrowingHealthUnlockReachesServer() throws {
        let definition = try #require(AchievementCatalog.definition(.atPeace))
        var ledger = AchievementLedger()
        ledger.apply(
            [.healthDayTotal(.mindfulMinutes, dayKey: AchievementEngineTests.day(base), value: 120, at: base)],
            definitions: [definition], now: base
        )
        // friends -> synced -> private
        ledger.setVisibility(.friends, for: .atPeace, definition: definition, now: base)
        ledger.markSynced("unlock:at-peace")
        #expect(ledger.pendingSync.isEmpty)
        ledger.setVisibility(.privateOnly, for: .atPeace, definition: definition, now: base)
        #expect(ledger.pendingSync.map(\.achievementID) == [.atPeace])
        #expect(ledger.unlock(.atPeace)?.visibility == .privateOnly)
        // A reconcile that finds the server still on friends keeps the queued narrowing.
        ledger.merge(remote: [AchievementUnlock(achievementID: .atPeace, unlockedAt: base, definitionVersion: 1, visibility: .friends)])
        #expect(ledger.pendingSync.map(\.achievementID) == [.atPeace])

        // friends then private before anything was sent: nothing reaches the server.
        var fresh = AchievementLedger()
        fresh.apply(
            [.healthDayTotal(.mindfulMinutes, dayKey: AchievementEngineTests.day(base), value: 120, at: base)],
            definitions: [definition], now: base
        )
        fresh.setVisibility(.friends, for: .atPeace, definition: definition, now: base)
        fresh.setVisibility(.privateOnly, for: .atPeace, definition: definition, now: base)
        #expect(fresh.pendingSync.isEmpty)
    }

    @Test("Reconcile takes the union and the earliest unlock time, and does not celebrate again")
    func crossDeviceReconcile() {
        var phone = AchievementLedger()
        phone.apply(completions(1, from: base.addingTimeInterval(86_400)), definitions: definitions, now: base)
        let remote = [
            AchievementUnlock(achievementID: .firstCommitment, unlockedAt: base, definitionVersion: 1, visibility: .friends),
            AchievementUnlock(achievementID: .firstCircle, unlockedAt: base, definitionVersion: 1, visibility: .friends),
        ]
        let added = phone.merge(remote: remote)
        #expect(added.map(\.achievementID) == [.firstCircle])
        #expect(phone.unlock(.firstCommitment)?.unlockedAt == base, "earliest wins")
        #expect(phone.unlock(.firstCircle) != nil)
        #expect(!phone.unseen.contains("first-circle"))
        #expect(!phone.pendingSync.contains { $0.achievementID == .firstCommitment })
        // Merging again changes nothing.
        let snapshot = phone
        phone.merge(remote: remote)
        #expect(phone == snapshot)
    }

    @Test("Showcase keeps at most three earned achievements, no duplicates")
    func showcase() {
        var ledger = AchievementLedger()
        ledger.apply(completions(1), definitions: definitions, now: base)
        ledger.setShowcase([.firstCommitment, .firstCommitment, .stillGrowing, .firstGoal])
        #expect(ledger.showcase == ["first-commitment"], "unearned and repeated picks are ignored")
        #expect(AchievementLedger.maximumShowcase == 3)
    }

    // MARK: Backfill from real goals

    @Test("Backfill from goals and entries produces the same unlocks as live events with the same keys")
    func backfillUsesLiveKeys() {
        let goal = Goal(
            ownerID: UserID(), title: "Read", category: .reading,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: AchievementSeason.utc(2026, 12, 1),
            schedule: GoalSchedule(timeZoneIdentifier: "UTC")
        )
        let entries = (0 ..< 3).map {
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: AchievementSeason.utc(2026, 12, 2 + $0).addingTimeInterval(7 * 3600))
        }
        let now = AchievementSeason.utc(2026, 12, 6)
        let first = AchievementBackfill.events(goals: [goal], entries: [goal.id: entries], calendar: AchievementEngineTests.utc, now: now)
        let second = AchievementBackfill.events(goals: [goal], entries: [goal.id: entries], calendar: AchievementEngineTests.utc, now: now)
        #expect(Set(first.map(\.idempotencyKey)) == Set(second.map(\.idempotencyKey)))
        var ledger = AchievementLedger()
        ledger.apply(first, definitions: definitions, now: now)
        ledger.apply(second, definitions: definitions, now: now)
        #expect(ledger.unlock(.firstGoal)?.unlockedAt == goal.createdAt)
        #expect(ledger.unlock(.firstCommitment)?.unlockedAt == entries[0].recordedAt)
        #expect(ledger.unlock(.earlyBird) == nil)
        #expect(ledger.progress(for: .earlyBird) == 3, "completions at 7 am are morning completions")
        #expect(ledger.events.filter { $0.idempotencyKey.hasPrefix("commitment-completed") }.count == 3)
    }
}
