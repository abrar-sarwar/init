import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

@Suite("Goal reminder delivery")
struct GoalReminderServiceTests {
    @Test("Finishing a commitment removes today's reminder and changing accounts clears the rest")
    func accountScopedDelivery() async {
        var dependencies = AppDependencies.preview
        let scheduler = InMemoryReminderScheduler()
        dependencies.reminders = scheduler
        let owner = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let calendar = dependencies.engine.calendar
        let hour = calendar.component(.hour, from: now)
        let goal = Goal(
            ownerID: owner, title: "Practice", category: .music,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily),
            createdAt: calendar.startOfDay(for: now),
            schedule: GoalSchedule(reminders: [ReminderTime(hour: min(hour + 1, 23), minute: 59)])
        )

        await scheduler.activate(for: owner)
        let service = GoalReminderService(dependencies: dependencies)
        await service.refresh(goal, entries: [])
        let initial = await scheduler.reminders(for: goal.id)
        #expect(initial.contains { calendar.isDate($0.fireDate, inSameDayAs: now) })
        let completion = ProgressEntry(goalID: goal.id, value: 1, recordedAt: now)
        await service.refresh(goal, entries: [completion])
        let afterCompletion = await scheduler.reminders(for: goal.id)
        #expect(!afterCompletion.isEmpty)
        #expect(!afterCompletion.contains { calendar.isDate($0.fireDate, inSameDayAs: now) })

        await scheduler.activate(for: UserID())
        await service.refresh(goal, entries: [])
        #expect(await scheduler.reminders(for: goal.id).isEmpty)
    }
}
