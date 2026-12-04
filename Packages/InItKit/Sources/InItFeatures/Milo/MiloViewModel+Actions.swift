import Foundation
import InItCore

/// Milo's actions: built by InIt (`MiloActionPlanner`), shown as cards, carried out only after the person
/// confirms, through the same paths the rest of the app uses. Nothing here is reachable from a model reply
/// without a tap.
public extension MiloViewModel {
    /// What the conversation can offer next, from what just happened. Never a model call by itself.
    var followUps: [String] {
        guard isTalking, let last = messages.last, last.role == .milo else { return MiloPersonality.starterPrompts }
        switch last.action {
        case .weeklySummary: return ["Plan my week", "What should I focus on today?"]
        case .adjustGoal: return ["Keep it as it is", "What can you help with?"]
        case .startFocus: return ["I have an exam tomorrow", "Remind me to study"]
        case .addReminder: return ["What did I accomplish this week?"]
        case .sharedGoal, .showAchievements, .createGoal: return ["What did I accomplish this week?", "What can you help with?"]
        case nil: return messages.count <= 2 ? MiloPersonality.starterPrompts : ["What did I accomplish this week?", "This is too much"]
        }
    }

    // MARK: Carrying out

    /// Adjusts a goal's target to InIt's number after the person confirmed. Refuses if the goal changed since
    /// the card was made, so a stale card can never overwrite a newer target.
    func confirm(_ message: MiloChatMessage) async {
        guard let index = messages.firstIndex(where: { $0.id == message.id }), let action = messages[index].action,
              messages[index].actionState == .offered, runningActions.insert(message.id).inserted else { return }
        defer { runningActions.remove(message.id) }
        messages[index].actionState = .working
        let outcome: MiloActionState = switch action {
        case let .adjustGoal(goalID, _, from, to, _): await adjust(goalID, from: from, to: to)
        case let .addReminder(goalID, _, time): await addReminder(goalID, at: time)
        default: .offered // opened in a sheet by the view; the sheet has its own confirmation
        }
        guard let current = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[current].actionState = outcome
        conversationChanged()
        if case .done = outcome {
            animator.react(.celebrating)
        } else if case .failed = outcome {
            animator.react(.concerned)
        }
    }

    /// Marks a card whose own screen was opened (focus, shared goal, achievements). Says "opened", never "done".
    func opened(_ message: MiloChatMessage) {
        guard let index = messages.firstIndex(where: { $0.id == message.id }), messages[index].actionState == .offered else { return }
        messages[index].actionState = .done("Opened")
        conversationChanged()
    }

    func dismissAction(_ message: MiloChatMessage) {
        guard let index = messages.firstIndex(where: { $0.id == message.id }), messages[index].actionState == .offered else { return }
        messages[index].actionState = .dismissed
        conversationChanged()
    }

    private func latestGoal(_ id: GoalID) async -> Goal? {
        await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID))?.first { $0.id == id && !$0.isArchived }
    }

    private func adjust(_ goalID: GoalID, from: GoalTarget, to: GoalTarget) async -> MiloActionState {
        guard var goal = await latestGoal(goalID) else { return .failed("That goal isn't there any more.") }
        guard goal.target == from else { return .failed("That goal changed since. Nothing was updated.") }
        // Only the number may change: never the metric, cadence, bound or how days are counted.
        guard to.value > 0, to.differsOnlyInValue(from: from) else { return .failed("That change isn't valid.") }
        goal.target = from.changingValue(to: to.value)
        goal.targetSince = dependencies.dateProvider.now() // earlier periods keep their own target, as in the goal editor
        do {
            try await dependencies.goals.save(goal)
            await GoalReminderService(dependencies: dependencies).refresh(goal)
            return .done("Target is now \(MiloNumbers.target(to))")
        } catch {
            return .failed("Couldn't save the new target. Try again.")
        }
    }

    private func addReminder(_ goalID: GoalID, at time: ReminderTime) async -> MiloActionState {
        guard let scheduler = dependencies.reminders else { return .failed("Reminders aren't available here.") }
        var permission = await scheduler.authorization()
        if permission.canAsk {
            permission = await scheduler.requestAuthorization()
        }
        guard permission == .authorized else {
            return .failed("Notifications are off for InIt. Turn them on in Settings to get reminders.")
        }
        guard var goal = await latestGoal(goalID) else { return .failed("That goal isn't there any more.") }
        var schedule = goal.schedule ?? GoalSchedule()
        guard !schedule.reminders.contains(time) else { return .done("That reminder was already set") }
        guard schedule.reminders.count < GoalSchedule.maximumReminders
        else { return .failed("This goal already has the most reminders it can.") }
        schedule = GoalSchedule(
            weekdays: schedule.weekdays, dayInterval: schedule.dayInterval, endDate: schedule.endDate,
            reminders: schedule.reminders + [time], timeZoneIdentifier: schedule.timeZoneIdentifier
        )
        goal.schedule = schedule
        do {
            try await dependencies.goals.save(goal)
            await GoalReminderService(dependencies: dependencies).refresh(goal)
            return .done("Reminder set for \(Self.clock(time)) on \(goal.title)'s days")
        } catch {
            return .failed("Couldn't save the reminder. Try again.")
        }
    }

    static func clock(_ time: ReminderTime) -> String {
        var components = DateComponents()
        components.hour = time.hour
        components.minute = time.minute
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// A focus controller set up as the card said. The person still taps Start in the focus screen.
    func focusController(for action: MiloAction) -> FocusSessionController {
        let controller = FocusSessionController(dependencies: dependencies)
        if case let .startFocus(minutes, goalID, _) = action {
            controller.plan = .quick(minutes: minutes)
            controller.selectedGoalID = goalID
        }
        return controller
    }

    // MARK: Social

    /// How many friends or circle-mates have a related goal they chose to make discoverable. Matching is
    /// consent-based both ways and respects blocks (`GoalMatchingService`); only the count is kept here.
    internal func countRelatedFriends(for goalID: GoalID, message: UUID) async {
        guard let goal = await latestGoal(goalID) else { return }
        let matches = await GoalMatchingService(dependencies: dependencies).matches(for: goal)
        relatedFriends[message] = Set(matches.map(\.userID)).count
    }

    // MARK: Answers that need no model

    internal func localReply(for match: MiloActionIntent.Match?, context: MiloContext) -> MiloReply? {
        switch match {
        case .capabilities:
            let registry = context.registry ?? MiloCapabilityRegistry(MiloAvailability())
            return MiloReply(text: registry.summary, mood: .happy, source: .builtIn)
        case let .action(wire) where wire.kind == MiloActionKind.weeklySummary.rawValue:
            let summary = MiloWeekSummarizer.summarize(
                goals: context.goals, entries: context.entries,
                calendar: CommitmentCalendar(calendar: dependencies.engine.calendar), now: context.now
            )
            return MiloReply(text: summary.sentence, mood: summary.entries > 0 ? .cheering : .happy, source: .builtIn, wireAction: wire)
        default:
            return nil
        }
    }

    // MARK: Preferences and patterns

    func setPreferences(_ updated: MiloPreferences) async {
        guard let store = dependencies.ai?.preferences else { return }
        await store.save(updated, for: dependencies.currentUserID)
        preferences = updated
        patterns.removeAll { updated.dismissedPatterns.contains($0.kind) }
    }

    /// "That's right": the pattern becomes an explicit preference where one exists.
    func confirm(_ pattern: MiloPattern) async {
        var updated = preferences
        updated.adopt(pattern.kind)
        await setPreferences(updated)
    }

    /// "That's not me": never inferred or used again until preferences are reset.
    func dismiss(_ pattern: MiloPattern) async {
        var updated = preferences
        updated.dismissedPatterns.insert(pattern.kind)
        await setPreferences(updated)
    }

    func resetPreferences() async {
        guard let store = dependencies.ai?.preferences else { return }
        await store.remove(for: dependencies.currentUserID)
        preferences = .none
        await load()
    }

    /// Development builds only. A private "Gym (sample)" goal that started five weeks ago, with two evening check-ins
    /// a week, so InIt's own suggestion (5 → 3) and patterns can be tried on a new test account. Synthetic data.
    func addSampleHistory() async -> Bool {
        guard dependencies.buildInfo.isDevelopment else { return false }
        let calendar = dependencies.engine.calendar
        let now = Date()
        let start = calendar.startOfDay(for: now.addingTimeInterval(-35 * 86_400))
        let goal = Goal(
            ownerID: dependencies.currentUserID, title: "Gym (sample)", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "workouts"), value: 5, cadence: .weekly),
            createdAt: start, startDate: start
        )
        do {
            try await dependencies.goals.save(goal)
            for week in 0 ..< 5 {
                for day in [1, 3] {
                    let midnight = calendar.startOfDay(for: now.addingTimeInterval(-Double(week * 7 + day) * 86_400))
                    guard let evening = calendar.date(byAdding: .hour, value: 19, to: midnight), evening < now, evening > start else {
                        continue
                    }
                    try await dependencies.goals.record(ProgressEntry(goalID: goal.id, value: 1, recordedAt: evening))
                }
            }
            _ = await makeContext(includeCommunities: false) // recomputes "What Milo has noticed"
            return true
        } catch {
            return false
        }
    }
}
