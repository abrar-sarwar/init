#if DEBUG
    import Foundation
    import InItCore
    import InItDesignSystem
    import InItFixtures
    import SwiftUI

    /// Goals at particular moments of their calendar, for checking how periods, locking and history
    /// look. Every scenario is a disposable account on in-memory stores with a frozen clock: nothing
    /// here reads or changes the signed-in account.
    enum CommitmentPreviewScenario: String, CaseIterable, Identifiable {
        case beforeCompletion = "Before today's check-off"
        case afterCompletion = "After today's check-off"
        case partial = "Partly done today"
        case beforeMidnight = "One minute before midnight"
        case afterMidnight = "One minute after midnight"
        case weekly = "Weekly goal"
        case monthly = "Monthly goal"
        case restDay = "Scheduled rest day"
        case missedDays = "Days with nothing logged"
        case duplicateSubmission = "Duplicate submission"

        var id: Self {
            self
        }
    }

    @MainActor
    struct CommitmentPreview {
        let dependencies: AppDependencies
        let goal: Goal
        /// For the duplicate scenario: what happened when the same check-off was sent again.
        let notes: [String]

        /// - Parameter now: the real time; each scenario freezes its own clock relative to today.
        static func make(_ scenario: CommitmentPreviewScenario, now: Date = Date()) async -> CommitmentPreview {
            let calendar = Calendar.autoupdatingCurrent
            let today = calendar.startOfDay(for: now)
            func day(_ offset: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
                let base = calendar.date(byAdding: .day, value: offset, to: today) ?? today
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
            }
            let user = UserID()
            var clock = day(0, 12)
            let metric: GoalMetric
            var value = 1.0
            var cadence = GoalCadence.daily
            var title = "Go to the gym"
            var category = GoalCategory.fitness
            var schedule: GoalSchedule?
            switch scenario {
            case .partial:
                title = "Study 60 minutes"
                category = .education
                metric = .duration
                value = 3600
            case .weekly:
                title = "Run 3 times"
                metric = .count(unitLabel: "runs")
                value = 3
                cadence = .weekly
            case .monthly:
                title = "Read 2 books"
                category = .reading
                metric = .count(unitLabel: "books")
                value = 2
                cadence = .monthly
            case .restDay:
                metric = .completion
                // Every weekday except today's, so today is a rest day whatever day the preview opens.
                schedule = GoalSchedule(weekdays: Set(1 ... 7).subtracting([calendar.component(.weekday, from: today)]))
            case .beforeMidnight:
                metric = .completion
                clock = day(0, 23, 59)
            case .afterMidnight:
                metric = .completion
                clock = day(1, 0, 1)
            case .beforeCompletion, .afterCompletion, .missedDays, .duplicateSubmission:
                metric = .completion
            }
            let goal = Goal(
                ownerID: user, title: title, category: category, target: GoalTarget(metric: metric, value: value, cadence: cadence),
                createdAt: day(-40, 8), schedule: schedule
            )
            let commitments = CommitmentCalendar(calendar: calendar)
            var entries: [ProgressEntry] = []
            func checkOff(_ at: Date) {
                entries.append(commitments.checkOff(for: goal, at: at))
            }
            switch scenario {
            case .beforeCompletion:
                (1 ... 6).forEach { checkOff(day(-$0, 18)) }
            case .afterCompletion, .beforeMidnight, .afterMidnight:
                (0 ... 6).forEach { checkOff(day(-$0, 7)) }
            case .partial:
                entries.append(ProgressEntry(goalID: goal.id, value: 25 * 60, recordedAt: day(0, 9), source: .timer))
                (1 ... 5).forEach { entries.append(ProgressEntry(goalID: goal.id, value: 3600, recordedAt: day(-$0, 20), source: .timer)) }
            case .weekly:
                [0, 2, 8, 9, 11, 16].forEach { entries.append(ProgressEntry(goalID: goal.id, value: 1, recordedAt: day(-$0, 7))) }
            case .monthly:
                [3, 20, 35, 50].forEach { entries.append(ProgressEntry(goalID: goal.id, value: 1, recordedAt: day(-$0, 21))) }
            case .restDay:
                (1 ... 6).forEach { checkOff(day(-$0, 7)) }
            case .missedDays:
                [1, 4, 5, 9].forEach { checkOff(day(-$0, 7)) }
            case .duplicateSubmission:
                break
            }

            var deps = AppDependencies.preview
            deps.currentUserID = user
            deps.goals = InMemoryGoalRepository(goals: [goal], entries: entries)
            deps.completions = InMemoryCompletionRepository()
            deps.dateProvider = FixedDateProvider(clock)
            deps.engine = ProgressionEngine(calendar: calendar)
            deps.tracking = TrackingServices()
            deps.reminders = nil

            var notes: [String] = []
            if scenario == .duplicateSubmission {
                // The same check-off sent five ways: a double tap, a retry, the sheet, a second device
                // and an app restart. Each is really performed here against the preview's own store.
                let service = CommitmentService(dependencies: deps)
                for attempt in ["First tap", "Second tap", "Retry after a failed save", "Check-in sheet", "Another device"] {
                    do {
                        if attempt == "Another device" {
                            // A second device writes its own copy straight to the store.
                            try await deps.goals.record(commitments.checkOff(for: goal, at: clock.addingTimeInterval(-30)))
                            notes.append("\(attempt): wrote the same entry again (same identifier).")
                        } else {
                            try await service.checkOff(goal)
                            notes.append("\(attempt): checked off.")
                        }
                    } catch let error as CommitmentError {
                        notes.append("\(attempt): refused. \(error.errorDescription ?? "")")
                    } catch {
                        notes.append("\(attempt): failed to save.")
                    }
                }
                await service.settle(goal)
                let stored = await ((try? deps.goals.entries(for: goal.id)) ?? []).count
                let completed = await deps.completions.completions(for: goal.id).count
                notes.append("Stored: \(stored) entry, \(completed) completed day.")
            } else {
                await CommitmentService(dependencies: deps).settle(goal)
            }
            return CommitmentPreview(dependencies: deps, goal: goal, notes: notes)
        }
    }

    /// The scenarios, each opening the real goal screen on its own frozen clock.
    @MainActor
    struct CommitmentPreviewList: View {
        @State private var opened: Loaded?
        @State private var costume: CostumeLaunch?
        @Environment(\.colors) private var colors

        private struct CostumeLaunch: Identifiable {
            let scenario: TodayPreviewScenario
            let preview: DashboardPreview
            var id: TodayPreviewScenario {
                scenario
            }
        }

        private struct Loaded: Identifiable {
            let scenario: CommitmentPreviewScenario
            let preview: CommitmentPreview
            var id: CommitmentPreviewScenario {
                scenario
            }
        }

        var body: some View {
            Form {
                Section {
                    ForEach(CommitmentPreviewScenario.allCases) { scenario in
                        Button(scenario.rawValue) {
                            Task { opened = await Loaded(scenario: scenario, preview: CommitmentPreview.make(scenario)) }
                        }
                        .accessibilityIdentifier("developer.commitment.\(scenario)")
                    }
                } footer: {
                    Text("Each preview is a disposable account on in-memory data with a frozen clock.")
                }
                Section {
                    ForEach([TodayPreviewScenario.costumeDay29, .costumeUnlock]) { scenario in
                        Button(scenario.rawValue) {
                            Task { costume = await CostumeLaunch(scenario: scenario, preview: DashboardPreview.today(scenario)) }
                        }
                        .accessibilityIdentifier("developer.commitment.\(scenario)")
                    }
                } header: {
                    Text("Milo costume progress")
                } footer: {
                    Text(
                        "A disposable account with 29 kept days of guitar practice already credited. "
                            + "On day 30 today's session is logged and the outfit unlocks."
                    )
                }
            }
            .navigationTitle("Goal periods")
            // Today, as that account sees it: day 29 shows one day to go, day 30 the unlock.
            .sheet(item: $costume) { launch in
                TodayView(viewModel: TodayViewModel(dependencies: launch.preview.dependencies), dependencies: launch.preview.dependencies)
                    .environment(\.dependencies, launch.preview.dependencies)
                    .overlay(alignment: .topTrailing) {
                        Button("Close") { costume = nil }
                            .buttonStyle(.inItTertiary)
                            .padding(Spacing.md)
                            .accessibilityIdentifier("developer.commitment.close")
                    }
            }
            .sheet(item: $opened) { loaded in
                NavigationStack {
                    VStack(spacing: 0) {
                        if !loaded.preview.notes.isEmpty {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                ForEach(loaded.preview.notes, id: \.self) { note in
                                    Text(note).font(Typography.caption).foregroundStyle(colors.textSecondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Spacing.md)
                            .background(colors.backgroundSoft)
                            .accessibilityIdentifier("developer.commitment.notes")
                        }
                        GoalDetailView(goal: loaded.preview.goal, dependencies: loaded.preview.dependencies)
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { opened = nil } } }
                }
                .environment(\.dependencies, loaded.preview.dependencies)
            }
        }
    }
#endif
