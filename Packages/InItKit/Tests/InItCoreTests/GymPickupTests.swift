import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Gym visits on a workout goal")
struct GymPickupTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private let owner = UserID()
    private let gym = UUID()
    private var now: Date {
        DevelopmentFixtures.referenceDate
    }

    private func goal(
        _ metric: GoalMetric = .count(unitLabel: "sessions"),
        cadence: GoalCadence = .weekly,
        source: TrackingSourceID? = .healthWorkouts,
        category: GoalCategory = .fitness,
        createdDaysAgo: Double = 30
    ) -> Goal {
        Goal(
            ownerID: owner, title: "Go to the gym", category: category,
            target: GoalTarget(metric: metric, value: metric == .completion ? 1 : 3, cadence: cadence),
            tracking: .automaticWhenAuthorized, trackingSource: source, createdAt: now.addingTimeInterval(-createdDaysAgo * 86_400)
        )
    }

    /// A stay at the gym starting at 06:13 on a past day.
    private func visit(daysAgo: Int, minutes: Double = 55) -> RegionVisit {
        let arrival = calendar.startOfDay(for: now).addingTimeInterval(-Double(daysAgo) * 86_400 + 6 * 3600 + 13 * 60)
        return RegionVisit(locationID: gym, arrivedAt: arrival, departedAt: arrival.addingTimeInterval(minutes * 60))
    }

    private func workout(_ key: String, start: Date, minutes: Double = 30, sample: Bool = false) -> TrackingEvent {
        TrackingEvent(
            sourceID: .healthWorkouts, dedupKey: key, measurement: 1, unit: .count, timestamp: start.addingTimeInterval(minutes * 60),
            periodStart: start, periodEnd: start.addingTimeInterval(minutes * 60), evidence: .deviceCorroborated, isSample: sample
        )
    }

    @Test("Only a goal that counts Apple Health workouts can also count visits")
    func whichGoals() {
        #expect(GymPickup.applies(to: goal()))
        #expect(GymPickup.applies(to: goal(.completion)))
        #expect(!GymPickup.applies(to: goal(source: .gymAttendance)), "that source already counts visits on its own")
        #expect(!GymPickup.applies(to: goal(.duration, source: .healthWorkoutMinutes)), "a visit is not a number of minutes")
        var manual = goal()
        manual.tracking = .manual
        #expect(!GymPickup.applies(to: manual))
        var archived = goal()
        archived.isArchived = true
        #expect(!GymPickup.applies(to: archived))

        #expect(GymPickup.suits(metric: .count(unitLabel: "sessions"), category: .fitness))
        #expect(GymPickup.suits(metric: .completion, category: .sports))
        #expect(!GymPickup.suits(metric: .count(unitLabel: "steps"), category: .fitness))
        #expect(!GymPickup.suits(metric: .duration, category: .fitness))
        #expect(!GymPickup.suits(metric: .count(unitLabel: "pages"), category: .reading))
        #expect(GymPickup.plan(for: goal(source: .gymAttendance), visits: [visit(daysAgo: 1)], workouts: [], calendar: calendar, now: now)
            == GymPickup.Plan())
    }

    @Test("A visit nobody recorded a workout for counts once, without saying when the person arrived")
    func visitAlone() throws {
        let stay = visit(daysAgo: 1)
        let plan = GymPickup.plan(for: goal(), visits: [stay], workouts: [], calendar: calendar, now: now)
        #expect(plan.superseded.isEmpty)
        let entry = try #require(plan.record.first)
        #expect(plan.record.count == 1)
        #expect(entry.value == 1 && entry.source == .location && entry.evidence == .attendanceDetected)
        #expect(entry.note == GymPickup.note)
        #expect(entry.recordedAt != stay.arrivedAt, "progress never carries the arrival time")
        #expect(calendar.component(.hour, from: entry.recordedAt) == 12)
        #expect(EvidenceClassification.attendanceDetected.progressWeight == 1, "a visit counts in full")
        // Walking past, or an exit the device never saw, earns nothing.
        let short = GymPickup.plan(for: goal(), visits: [visit(daysAgo: 1, minutes: 10)], workouts: [], calendar: calendar, now: now)
        #expect(short.record.isEmpty)
        let open = RegionVisit(locationID: gym, arrivedAt: stay.arrivedAt)
        #expect(GymPickup.plan(for: goal(), visits: [open], workouts: [], calendar: calendar, now: now).record.isEmpty)
    }

    @Test("A workout recorded during the visit is the same session, whichever is seen first")
    func oneSessionNotTwo() {
        let goal = goal()
        let stay = visit(daysAgo: 1)
        let during = workout("w1", start: stay.arrivedAt.addingTimeInterval(10 * 60))
        // Seen together: the workout already counts, so the visit adds nothing.
        let together = GymPickup.plan(for: goal, visits: [stay], workouts: [during], calendar: calendar, now: now)
        #expect(together.record.isEmpty)
        // The visit was counted first and the watch synced the workout later: the earlier entry is
        // the one named for removal, so the session is not left counted twice.
        let before = GymPickup.plan(for: goal, visits: [stay], workouts: [], calendar: calendar, now: now)
        #expect(before.record.count == 1)
        #expect(together.superseded == before.record.map(\.id))
        // Working it out again gives the same answer.
        #expect(GymPickup.plan(for: goal, visits: [stay], workouts: [during], calendar: calendar, now: now) == together)
        #expect(GymPickup.plan(for: goal, visits: [stay], workouts: [], calendar: calendar, now: now) == before)
    }

    @Test("A workout somewhere else is its own session, and sample readings never stand in for a visit")
    func separateSessions() {
        let stay = visit(daysAgo: 1)
        let eveningRun = workout("run", start: stay.arrivedAt.addingTimeInterval(10 * 3600))
        let plan = GymPickup.plan(for: goal(), visits: [stay], workouts: [eveningRun], calendar: calendar, now: now)
        #expect(plan.record.count == 1, "the morning visit still counts; the run is counted by Apple Health")
        #expect(plan.superseded.isEmpty)
        let sample = workout("sample", start: stay.arrivedAt.addingTimeInterval(10 * 60), sample: true)
        #expect(GymPickup.plan(for: goal(), visits: [stay], workouts: [sample], calendar: calendar, now: now).record.count == 1)
        // Two visits on different days are two sessions with different ids.
        let two = GymPickup.plan(for: goal(), visits: [stay, visit(daysAgo: 3)], workouts: [], calendar: calendar, now: now)
        #expect(Set(two.record.map(\.id)).count == 2)
    }

    @Test("Visits from before the goal was tracked this way are left alone")
    func respectsTrackingStart() {
        var recent = goal(createdDaysAgo: 2)
        let old = visit(daysAgo: 5)
        #expect(GymPickup.plan(for: recent, visits: [old], workouts: [], calendar: calendar, now: now).record.isEmpty)
        recent = goal()
        recent.trackingSince = now.addingTimeInterval(-2 * 86_400)
        #expect(GymPickup.plan(for: recent, visits: [old], workouts: [], calendar: calendar, now: now).record.isEmpty)
        #expect(GymPickup.plan(for: recent, visits: [visit(daysAgo: 1)], workouts: [], calendar: calendar, now: now).record.count == 1)
    }

    @Test("A yes/no goal is answered once per period, by a visit only when Health has nothing in it")
    func completionGoals() {
        let daily = goal(.completion, cadence: .daily)
        let twoVisitsOneDay = [visit(daysAgo: 1), RegionVisit(
            locationID: gym,
            arrivedAt: visit(daysAgo: 1).arrivedAt.addingTimeInterval(9 * 3600),
            departedAt: visit(daysAgo: 1).arrivedAt.addingTimeInterval(10 * 3600)
        )]
        let plan = GymPickup.plan(for: daily, visits: twoVisitsOneDay, workouts: [], calendar: calendar, now: now)
        #expect(plan.record.count == 1, "one yes for the day, however many times the person went")
        // Any workout that day already says yes, even one that does not overlap the visit.
        let evening = workout("pm", start: visit(daysAgo: 1).arrivedAt.addingTimeInterval(11 * 3600))
        let covered = GymPickup.plan(for: daily, visits: twoVisitsOneDay, workouts: [evening], calendar: calendar, now: now)
        #expect(covered.record.isEmpty)
        #expect(covered.superseded == plan.record.map(\.id))
        // A workout on another day leaves the visit's day to the visit.
        let otherDay = workout("other", start: visit(daysAgo: 3).arrivedAt)
        #expect(GymPickup.plan(for: daily, visits: twoVisitsOneDay, workouts: [otherDay], calendar: calendar, now: now).record.count == 1)
    }

    @Test("Which goals count visits is saved with the places, and older saved settings still load")
    func settings() throws {
        var settings = GymSettings(locations: [GymLocation(name: "Iron Works", latitude: 1, longitude: 2)])
        let first = GoalID()
        let second = GoalID()
        #expect(!settings.countsVisits(for: first))
        settings.setCountsVisits(true, for: first)
        settings.setCountsVisits(true, for: first)
        settings.setCountsVisits(true, for: second)
        #expect(settings.pickupGoalIDs == [first, second], "turning it on twice lists the goal once")
        settings.setCountsVisits(false, for: first)
        #expect(!settings.countsVisits(for: first) && settings.countsVisits(for: second))
        let restored = try JSONDecoder().decode(GymSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored == settings)
        settings.setCountsVisits(false, for: second)
        #expect(settings.pickupGoalIDs == nil)
        // Settings written before this existed have no such key.
        let legacy = Data(#"{"locations":[],"preference":"commercialGym"}"#.utf8)
        let decoded = try JSONDecoder().decode(GymSettings.self, from: legacy)
        #expect(decoded.preference == .commercialGym && decoded.pickupGoalIDs == nil && !decoded.countsVisits(for: first))
    }
}
