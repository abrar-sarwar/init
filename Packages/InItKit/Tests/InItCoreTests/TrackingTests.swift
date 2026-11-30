import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Automatic tracking")
struct TrackingTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private let owner = UserID()
    private var now: Date {
        DevelopmentFixtures.referenceDate
    }

    private func goal(_ metric: GoalMetric, _ category: GoalCategory, source: TrackingSourceID?, cadence: GoalCadence = .daily) -> Goal {
        Goal(
            ownerID: owner, title: "Tracked", category: category,
            target: GoalTarget(metric: metric, value: metric == .duration ? 1200 : (metric == .completion ? 1 : 8000), cadence: cadence),
            tracking: .automaticWhenAuthorized, trackingSource: source, createdAt: now.addingTimeInterval(-30 * 86_400)
        )
    }

    private func event(
        _ source: TrackingSourceID,
        _ key: String,
        _ value: Double,
        _ unit: TrackingUnit,
        daysAgo: Double = 1
    ) -> TrackingEvent {
        let at = now.addingTimeInterval(-daysAgo * 86_400)
        return TrackingEvent(
            sourceID: source, dedupKey: key, measurement: value, unit: unit, timestamp: at,
            periodStart: calendar.startOfDay(for: at), periodEnd: calendar.startOfDay(for: at).addingTimeInterval(86_400),
            evidence: .deviceCorroborated
        )
    }

    @Test("Stable ids are deterministic, distinct and valid UUIDs")
    func stableIDs() {
        #expect(StableID.uuid("a|b") == StableID.uuid("a|b"))
        #expect(StableID.uuid("a|b") != StableID.uuid("a|c"))
        #expect(Set((0 ..< 2000).map { StableID.uuid("key-\($0)") }).count == 2000)
    }

    @Test("Only sources that fit the goal are offered; unrelated goals get no permission prompts")
    func suitability() {
        #expect(TrackingImporter.suitableSources(metric: .count(unitLabel: "steps"), category: .fitness) == [.healthSteps])
        #expect(TrackingImporter.suitableSources(metric: .count(unitLabel: "workouts"), category: .fitness) == [
            .healthWorkouts,
            .gymAttendance
        ])
        #expect(TrackingImporter.suitableSources(metric: .duration, category: .programming) == [.focusTimer])
        #expect(TrackingImporter.suitableSources(metric: .duration, category: .sleep) == [.healthSleep])
        #expect(TrackingImporter.suitableSources(metric: .quantity(unitLabel: "km"), category: .fitness) == [.healthDistance])
        #expect(TrackingImporter.suitableSources(metric: .quantity(unitLabel: "dollars"), category: .finance).isEmpty)
        #expect(TrackingImporter.suitableSources(metric: .count(unitLabel: "pages"), category: .reading).isEmpty)
        #expect(TrackingImporter.suitableSources(metric: .completion, category: .recovery).isEmpty)
    }

    @Test("Importing the same events twice yields the same entries, and revisions replace")
    func importIsIdempotent() {
        let steps = goal(.count(unitLabel: "steps"), .fitness, source: .healthSteps)
        let first = [
            event(.healthSteps, "day-1", 5000, .steps),
            event(.healthSteps, "day-1", 5000, .steps),
            event(.healthSteps, "day-2", 7000, .steps, daysAgo: 2)
        ]
        let entries = TrackingImporter.entries(from: first, for: steps, now: now)
        #expect(entries.count == 2, "a repeated observation is one entry")
        #expect(entries.map(\.id) == TrackingImporter.entries(from: first, for: steps, now: now).map(\.id))
        let revised = TrackingImporter.entries(from: [event(.healthSteps, "day-1", 6400, .steps)], for: steps, now: now)
        #expect(revised.first?.id == entries.first { $0.value == 5000 }?.id, "a late-syncing day keeps its id")
        #expect(revised.first?.value == 6400)
        #expect(entries.allSatisfy { $0.source == .healthKit && $0.evidence == .deviceCorroborated })
    }

    @Test("A goal created today still gets today's total, but nothing from before it existed")
    func goalCreatedToday() {
        let created = calendar.startOfDay(for: now).addingTimeInterval(8 * 3600)
        let late = calendar.startOfDay(for: now).addingTimeInterval(20 * 3600)
        let goal = Goal(
            ownerID: owner, title: "Steps", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "steps"), value: 8000, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps, createdAt: created
        )
        let today = TrackingEvent(
            sourceID: .healthSteps, dedupKey: "today", measurement: 4000, unit: .steps,
            timestamp: calendar.startOfDay(for: now).addingTimeInterval(3600),
            periodStart: calendar.startOfDay(for: now), periodEnd: calendar.startOfDay(for: now).addingTimeInterval(86_400),
            evidence: .deviceCorroborated
        )
        let entries = TrackingImporter.entries(
            from: [today, event(.healthSteps, "yesterday", 9000, .steps, daysAgo: 1)],
            for: goal,
            now: late
        )
        #expect(entries.count == 1 && entries[0].value == 4000)
        #expect(entries[0].recordedAt == created, "stamped inside the goal's life so the engine counts it")
        #expect(ProgressionEngine(calendar: calendar).snapshot(for: goal, entries: entries, asOf: late).accumulatedValue == 4000)
    }

    @Test("Switching a goal's source never counts the same activity twice")
    func sourceSwitch() {
        var goal = goal(.count(unitLabel: "workouts"), .fitness, source: .healthWorkouts)
        let yesterdayWorkout = event(.healthWorkouts, "w1", 1, .count, daysAgo: 1)
        #expect(TrackingImporter.entries(from: [yesterdayWorkout], for: goal, now: now).count == 1)
        // The user switches to gym visits now. Yesterday's visit (the same session) must not be imported.
        goal.trackingSource = .gymAttendance
        goal.trackingSince = now
        let yesterdayVisit = event(.gymAttendance, "v1", 1, .count, daysAgo: 1)
        var todayVisit = event(.gymAttendance, "v2", 1, .count, daysAgo: 0)
        todayVisit.timestamp = now
        todayVisit.periodStart = calendar.startOfDay(for: now)
        todayVisit.periodEnd = calendar.startOfDay(for: now).addingTimeInterval(86_400)
        let entries = TrackingImporter.entries(from: [yesterdayVisit, todayVisit], for: goal, now: now, calendar: calendar)
        #expect(entries.count == 1, "only what the new source sees from the switch onward")
    }

    @Test("A yes/no day is one entry however many workouts happened, keyed by the day")
    func completionPerPeriod() {
        let done = goal(.completion, .fitness, source: .healthWorkouts)
        var morning = event(.healthWorkouts, "am", 1, .count, daysAgo: 1)
        var evening = event(.healthWorkouts, "pm", 1, .count, daysAgo: 1)
        let day = calendar.startOfDay(for: morning.timestamp)
        morning.timestamp = day.addingTimeInterval(8 * 3600)
        morning.periodStart = morning.timestamp
        morning.periodEnd = morning.timestamp.addingTimeInterval(1800)
        evening.timestamp = day.addingTimeInterval(17 * 3600)
        evening.periodStart = evening.timestamp
        evening.periodEnd = evening.timestamp.addingTimeInterval(1800)
        let both = TrackingImporter.entries(from: [morning, evening], for: done, now: now, calendar: calendar)
        #expect(both.count == 1)
        // A backfill that arrives later (only the evening workout known at first) keeps the same entry.
        #expect(TrackingImporter.entries(from: [evening], for: done, now: now, calendar: calendar).first?.id == both.first?.id)
    }

    @Test("Units are converted or dropped, never coerced; zero and future readings are ignored")
    func conversion() {
        let km = Goal(
            ownerID: owner, title: "Walk", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "km"), value: 5, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthDistance, createdAt: now.addingTimeInterval(-30 * 86_400)
        )
        #expect(TrackingImporter.value(of: event(.healthDistance, "d", 2500, .meters), for: km) == 2.5)
        #expect(TrackingImporter.value(of: event(.healthDistance, "d", 2500, .steps), for: km) == nil, "steps are not kilometres")
        #expect(TrackingImporter.value(of: event(.healthDistance, "d", 0, .meters), for: km) == nil, "no data is not zero progress")
        var future = event(.healthDistance, "f", 1000, .meters)
        future.timestamp = now.addingTimeInterval(3600)
        #expect(TrackingImporter.entries(from: [future], for: km, now: now).isEmpty)
        let done = goal(.completion, .fitness, source: .healthWorkouts)
        let twoWorkouts = [event(.healthWorkouts, "w1", 1, .count), event(.healthWorkouts, "w2", 1, .count)]
        #expect(
            TrackingImporter.entries(from: twoWorkouts, for: done, now: now, calendar: calendar).count == 1,
            "a yes/no day is done once"
        )
    }

    @Test("Sample data is labelled and never called device-corroborated")
    func sampleDataIsHonest() async throws {
        let provider = SampleHealthTrackingProvider(calendar: calendar)
        let batch = try await provider.events(for: .healthSteps, since: nil, now: now)
        #expect(batch.events.count == 14)
        #expect(batch.events.allSatisfy { $0.isSample })
        let again = try await provider.events(for: .healthSteps, since: batch.anchor, now: now)
        #expect(again.events == batch.events, "deterministic")
        // Even seconds after midnight, reading "today" twice gives identical events.
        let midnight = calendar.startOfDay(for: now).addingTimeInterval(86_400 + 5)
        let early = try await provider.events(for: .healthSteps, since: nil, now: midnight)
        let later = try await provider.events(for: .healthSteps, since: nil, now: midnight.addingTimeInterval(90))
        #expect(early.events == later.events)
        let entries = TrackingImporter.entries(
            from: batch.events,
            for: goal(.count(unitLabel: "steps"), .fitness, source: .healthSteps),
            now: now
        )
        #expect(!entries.isEmpty)
        #expect(entries.allSatisfy { $0.evidence == .unconfirmed && $0.note == "Sample data (development)" })
    }

    @Test("A stay counts after the dwell time; brief gaps merge; walking past does not count")
    func dwell() {
        let gym = UUID()
        let start = now.addingTimeInterval(-5 * 3600)
        let visits = [
            RegionVisit(locationID: gym, arrivedAt: start, departedAt: start.addingTimeInterval(12 * 60)),
            RegionVisit(locationID: gym, arrivedAt: start.addingTimeInterval(20 * 60), departedAt: start.addingTimeInterval(50 * 60)),
            RegionVisit(locationID: UUID(), arrivedAt: start, departedAt: start.addingTimeInterval(5 * 60)),
        ]
        let stays = AttendanceEvaluator.stays(from: visits, now: now)
        #expect(stays.count == 1)
        let merged: TimeInterval = 3000
        #expect(stays.first?.end.timeIntervalSince(start) == merged)
        // An arrival with no recorded departure earns nothing: the exit may simply have been missed.
        #expect(AttendanceEvaluator.stays(from: [RegionVisit(locationID: gym, arrivedAt: now.addingTimeInterval(-40 * 3600))], now: now)
            .isEmpty)
        // A very long recorded stay is capped.
        let long = RegionVisit(locationID: gym, arrivedAt: now.addingTimeInterval(-40 * 3600), departedAt: now.addingTimeInterval(-3600))
        #expect(AttendanceEvaluator.stays(from: [long], now: now).first.map { $0.end.timeIntervalSince($0.start) } == AttendanceEvaluator
            .maximumStay)
    }

    @Test("Attendance is its own evidence class, upgraded by an overlapping workout, and hides arrival times")
    func attendanceEvidenceAndPrivacy() {
        let gym = UUID()
        let arrival = calendar.startOfDay(for: now).addingTimeInterval(-86_400 + 6 * 3600 + 13 * 60)
        let visit = RegionVisit(locationID: gym, arrivedAt: arrival, departedAt: arrival.addingTimeInterval(55 * 60))
        let alone = AttendanceEvaluator.events(visits: [visit], workouts: [], calendar: calendar, now: now)
        #expect(alone.count == 1)
        #expect(alone[0].evidence == .attendanceDetected)
        #expect(alone[0].timestamp != arrival, "progress never carries the arrival time")
        #expect(calendar.component(.hour, from: alone[0].timestamp) == 12)
        var workout = event(.healthWorkouts, "w", 1, .count)
        workout.periodStart = arrival.addingTimeInterval(10 * 60)
        workout.periodEnd = arrival.addingTimeInterval(40 * 60)
        let together = AttendanceEvaluator.events(visits: [visit], workouts: [workout], calendar: calendar, now: now)
        #expect(together[0].evidence == .deviceCorroborated)
        #expect(together[0].dedupIdentity == alone[0].dedupIdentity, "the same visit, better evidence")
        // The derived progress entry holds no coordinates, place name or arrival time.
        let entry = TrackingImporter.entries(
            from: alone,
            for: goal(.count(unitLabel: "workouts"), .fitness, source: .gymAttendance),
            now: now
        )[0]
        #expect(entry.note == "Gym visits" && entry.value == 1 && entry.source == .location)
        #expect(entry.recordedAt == alone[0].timestamp)
        #expect(EvidenceClassification.attendanceDetected.progressWeight == 1)
        #expect(EvidenceClassification.inferred < .attendanceDetected && EvidenceClassification.attendanceDetected < .deviceCorroborated)
    }

    @Test("The store deduplicates, keeps one open visit per place, and forgets visits with the place")
    func storeRules() {
        var data = TrackingStoreData()
        let first = data.upsert([event(.healthSteps, "day-1", 5000, .steps)])
        #expect(first.count == 1)
        #expect(data.upsert([event(.healthSteps, "day-1", 5000, .steps)]).isEmpty, "unchanged")
        let changed = data.upsert([event(.healthSteps, "day-1", 5600, .steps)])
        #expect(changed.count == 1 && data.events.count == 1 && changed[0].id == first[0].id)

        let gym = GymLocation(name: "Sample gym", latitude: 1, longitude: 2)
        data.setGym(GymSettings(preference: .commercialGym, locations: [gym]))
        data.recordArrival(locationID: gym.id, at: now)
        data.recordArrival(locationID: gym.id, at: now.addingTimeInterval(60))
        #expect(data.visits.count == 1)
        data.recordDeparture(locationID: gym.id, at: now.addingTimeInterval(1800))
        #expect(data.visits[0].departedAt != nil)
        // A missed exit discovered later is closed at the arrival time, so it can't become a visit.
        data.recordArrival(locationID: gym.id, at: now.addingTimeInterval(7200))
        data.closeUncertainVisit(locationID: gym.id)
        #expect(data.visits.last?.departedAt == data.visits.last?.arrivedAt)
        #expect(AttendanceEvaluator.stays(from: [data.visits[1]], now: now.addingTimeInterval(86_400)).isEmpty)
        data.setGym(GymSettings(preference: .preferNotToSay, locations: []))
        #expect(data.visits.isEmpty, "removing a place removes its history")
        #expect(data.gym.preference == .preferNotToSay)

        // Older files without newer fields still load.
        let legacy = try? JSONDecoder().decode(TrackingStoreData.self, from: Data(#"{"events":[]}"#.utf8))
        #expect(legacy?.usesSampleData == false)
    }

    @Test("A goal saved before tracking sources existed still decodes")
    func legacyGoal() throws {
        var encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DevelopmentFixtures.runGoal)) as? [String: Any]
        encoded?.removeValue(forKey: "trackingSource")
        let data = try JSONSerialization.data(withJSONObject: #require(encoded))
        #expect(try JSONDecoder().decode(Goal.self, from: data).trackingSource == nil)
    }
}
