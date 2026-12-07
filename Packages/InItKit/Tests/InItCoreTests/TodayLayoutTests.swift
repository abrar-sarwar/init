import Foundation
import InItCore
import Testing

@Suite("Today's layout")
struct TodayLayoutTests {
    private let owner = UserID()

    private func goal(_ title: String) -> Goal {
        Goal(
            ownerID: owner, title: title, category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 10, cadence: .daily)
        )
    }

    @Test("A new person gets the default: every section in its usual place, only the look-back sections off, tiles from their goals")
    func defaultForNewPeople() {
        let fresh = DashboardConfiguration()
        #expect(fresh.sections == TodaySection.defaultOrder)
        #expect(fresh.sections.first == .commitments, "today's commitments lead Today")
        #expect(TodaySection.allCases.filter { !fresh.isVisible($0) } == [.recentActivity, .weeklyRecap])
        #expect(fresh.hasDefaultLayout)
        #expect(!fresh.isCustomized)
        let reading = goal("Read")
        let context = DashboardContext(goals: [reading])
        #expect(DashboardPlanner.resolved(nil, context: context) == DashboardPlanner.suggested(for: context))
        #expect(DashboardPlanner.resolved(fresh, context: context) == DashboardPlanner.suggested(for: context))
    }

    @Test("Sections and tiles move the way a List drag moves them")
    func reorder() throws {
        let order = TodaySection.defaultOrder
        // Drag "Recent activity" to the top.
        let index = try #require(order.firstIndex(of: .recentActivity))
        let moved = DashboardPlanner.moving(order, from: [index], to: 0)
        #expect(moved.first == .recentActivity)
        #expect(moved.count == order.count && Set(moved) == Set(order))
        // Drag the first down below the third (List passes the gap's index).
        #expect(DashboardPlanner.moving([1, 2, 3, 4], from: [0], to: 3) == [2, 3, 1, 4])
        #expect(DashboardPlanner.moving([1, 2, 3, 4], from: [3], to: 1) == [1, 4, 2, 3])
        #expect(DashboardPlanner.moving([1, 2, 3, 4], from: [0, 2], to: 4) == [2, 4, 1, 3])
        #expect(DashboardPlanner.moving([1, 2, 3], from: [9], to: 0) == [1, 2, 3], "an offset out of range changes nothing")

        var configuration = DashboardConfiguration(sectionOrder: moved)
        #expect(configuration.sections == moved)
        #expect(!configuration.hasDefaultLayout)
        configuration.sectionOrder = [.weeklyRecap, .weeklyRecap, .commitments]
        #expect(configuration.sections.count == TodaySection.allCases.count, "every section appears exactly once")
        #expect(configuration.sections.first == .weeklyRecap)
        // A section never placed follows the one the default puts before it: the joined challenges follow the recap.
        #expect(Array(configuration.sections.prefix(3)) == [.weeklyRecap, .yourChallenges, .commitments])
    }

    @Test("Optional sections can be hidden; today's commitments cannot")
    func hide() {
        let configuration = DashboardConfiguration(hiddenSections: [.dashboard, .commitments, .recentActivity])
        #expect(!configuration.isVisible(.dashboard))
        #expect(!configuration.isVisible(.recentActivity))
        #expect(configuration.isVisible(.commitments))
        #expect(configuration.hiddenSections == [.dashboard, .recentActivity])
        #expect(!TodaySection.commitments.isHideable)
    }

    @Test("Tiles are added and removed only by choice; weight is never suggested, only offered")
    func addAndRemove() {
        let context = DashboardContext(goals: [goal("Read")], readsDailySteps: true)
        let suggested = DashboardPlanner.suggested(for: context)
        #expect(!suggested.contains(DashboardModule(.weightTrend)))
        #expect(DashboardPlanner.available(for: context).contains(DashboardModule(.weightTrend)))
        let chosen = [DashboardModule(.weightTrend), DashboardModule(.water)]
        let configuration = DashboardConfiguration(modules: chosen, isCustomized: true)
        #expect(DashboardPlanner.resolved(configuration, context: context) == chosen)
        let removed = DashboardConfiguration(modules: [], isCustomized: true)
        #expect(DashboardPlanner.resolved(removed, context: context).isEmpty, "removing every tile is respected")
    }

    @Test("Goals put first lead, and the rest keep their order")
    func priorities() {
        let a = goal("A"), b = goal("B"), c = goal("C"), d = goal("D")
        let configuration = DashboardConfiguration(priorityGoals: [c.id, a.id])
        #expect(configuration.prioritized([a, b, c, d], goalID: \.id).map(\.title) == ["A", "C", "B", "D"])
        #expect(DashboardConfiguration().prioritized([a, b], goalID: \.id).map(\.title) == ["A", "B"])
        #expect(!configuration.hasDefaultLayout)
    }

    @Test("A layout survives encoding, and arrangements saved before sections existed still load")
    func persistence() throws {
        let reading = goal("Read")
        let configuration = DashboardConfiguration(
            modules: [DashboardModule(.water), DashboardModule(.customMeasurement, goalID: reading.id), DashboardModule(.weightTrend)],
            isCustomized: true,
            sectionOrder: [.circles, .commitments, .dashboard],
            hiddenSections: [.weeklyRecap, .friendMatches],
            priorityGoals: [reading.id]
        )
        let data = try JSONEncoder().encode(configuration)
        #expect(try JSONDecoder().decode(DashboardConfiguration.self, from: data) == configuration)

        // What earlier versions wrote: tiles and the flag only.
        let old = Data(#"{"modules":[{"kind":"water"},{"kind":"steps"}],"isCustomized":true}"#.utf8)
        let decoded = try JSONDecoder().decode(DashboardConfiguration.self, from: old)
        #expect(decoded.modules == [DashboardModule(.water), DashboardModule(.steps)])
        #expect(decoded.isCustomized)
        #expect(decoded.sections == TodaySection.defaultOrder)
        #expect(decoded.hiddenSections.isEmpty && decoded.priorityGoals.isEmpty)
        // A whole account's arrangements, as the local store keeps them.
        let accounts = try JSONDecoder().decode(
            [String: DashboardConfiguration].self,
            from: Data(#"{"u1":{"modules":[],"isCustomized":false}}"#.utf8)
        )
        // A saved arrangement keeps showing everything it showed; only accounts with nothing saved start calmer.
        #expect(accounts["u1"]?.hiddenSections.isEmpty == true)

        // Something a later version added is skipped, not the whole arrangement lost.
        let newer = Data(
            #"{"modules":[{"kind":"hologram"},{"kind":"water"}],"isCustomized":true,"sectionOrder":["mystery","circles"],"hiddenSections":["mystery","recentActivity"]}"#
                .utf8
        )
        let tolerant = try JSONDecoder().decode(DashboardConfiguration.self, from: newer)
        #expect(tolerant.modules == [DashboardModule(.water)])
        #expect(tolerant.sectionOrder == [.circles])
        #expect(tolerant.sections.count == TodaySection.allCases.count)
        #expect(tolerant.hiddenSections == [.recentActivity])
    }

    @Test("A section a person never placed shows up where the default puts it")
    func newSectionKeepsItsPlace() {
        // Saved before "friendMatches" existed, with circles moved up.
        let configuration = DashboardConfiguration(sectionOrder: [
            .commitments,
            .circles,
            .dashboard,
            .challenges,
            .recentActivity,
            .weeklyRecap
        ])
        #expect(configuration.sections == [
            .commitments, .circles, .dashboard, .friendMatches, .challenges, .recentActivity, .weeklyRecap, .yourChallenges
        ])
    }

    @Test("The default order is the one Today always had: the challenges you joined stay last")
    func defaultOrderUnchanged() {
        #expect(TodaySection.defaultOrder == [
            .commitments, .dashboard, .friendMatches, .challenges, .circles, .recentActivity, .weeklyRecap, .yourChallenges
        ])
    }

    @Test("A goal id or field of the wrong shape is skipped, not the arrangement")
    func tolerantFields() throws {
        let goal = GoalID()
        let encoded = try String(decoding: JSONEncoder().encode(goal), as: UTF8.self)
        let json = #"{"modules":[{"kind":"water"}],"isCustomized":"yes","priorityGoals":[42,"#
            + encoded + #",{"x":1}],"hiddenSections":"recentActivity"}"#
        let decoded = try JSONDecoder().decode(DashboardConfiguration.self, from: Data(json.utf8))
        #expect(decoded.modules == [DashboardModule(.water)])
        #expect(decoded.priorityGoals == [goal])
        #expect(!decoded.isCustomized, "a flag of the wrong type falls back to its default")
        #expect(decoded.hiddenSections.isEmpty)
    }
}
