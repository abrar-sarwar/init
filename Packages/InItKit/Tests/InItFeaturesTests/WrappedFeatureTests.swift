import Foundation
import InItCore
import InItDesignSystem
import InItFeatures
import InItFixtures
import Testing

@Suite("Wrapped in the app: loading, share flow, preferences")
@MainActor
struct WrappedFeatureTests {
    private let now = DevelopmentFixtures.referenceDate // Thursday 3 December 2026, 09:00 UTC

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        return calendar
    }

    private func dependencies(
        events: [AchievementEvent] = [],
        preferences: (any WrappedPreferencesStoring)? = nil
    ) async -> AppDependencies {
        var deps = AppDependencies.preview
        deps.engine = ProgressionEngine(calendar: calendar)
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        if let preferences {
            deps.wrapped.preferences = preferences
        }
        let me = deps.currentUserID
        let ledger = deps.achievementLedger
        await ledger.update(for: me) { ledger in
            ledger.apply(events, definitions: [], now: DevelopmentFixtures.referenceDate)
            return []
        }
        return deps
    }

    private func healthEvents() -> [AchievementEvent] {
        let day = DayKey(now, calendar: calendar)
        return [
            AchievementEvent.healthDayTotal(.steps, dayKey: day, value: 9000, at: now),
            AchievementEvent.workoutCompleted(dayKey: day, verified: true, at: now),
            AchievementEvent.focusSessionCompleted(sessionID: "f1", minutes: 40, at: now, dayKey: day),
            AchievementEvent.challengeCompleted(challengeID: "c1", collective: false, at: now),
        ]
    }

    private func loaded(_ deps: AppDependencies, kind: WrappedPeriodKind = .week, offset: Int = 0) async -> WrappedViewModel {
        let model = WrappedViewModel(dependencies: deps, kind: kind)
        await model.load()
        model.setOffset(offset)
        return model
    }

    @Test("Loading from the preview fixtures produces a report for the chosen period")
    func loadsFromFixtures() async throws {
        let model = await loaded(dependencies(events: healthEvents()))
        #expect(model.loadState.value == true)
        let report = try #require(model.report)
        #expect(report.period.interval.start == calendar.date(from: DateComponents(year: 2026, month: 11, day: 29)))
        #expect(report.stat("focus.time")?.value == "40m")
        #expect(model.subjects.first == .personal)
        model.setKind(.year)
        #expect(model.report?.period.kind == .year)
        model.setOffset(-1)
        #expect(model.report?.period.interval.start == calendar.date(from: DateComponents(year: 2025, month: 1, day: 1)))
    }

    @Test("Nothing can be exported before the preview has been shown, and a new period needs a new preview")
    func previewBeforeShare() async {
        let model = await loaded(dependencies(events: healthEvents()))
        #expect(!model.gate.canExport)
        #expect(model.cardContent != nil, "building the content to show in the preview is not an export")
        #expect(!model.gate.canExport)
        model.previewShown()
        #expect(model.gate.canExport)
        model.setKind(.month)
        #expect(!model.gate.canExport, "a different period is a different card and must be seen first")
    }

    #if canImport(UIKit)
        @Test("The view model hands out no image until the preview has been shown")
        func noImageBeforePreview() async {
            let model = await loaded(dependencies(events: healthEvents()))
            #expect(model.exportImage(shape: .story, palette: .podLight) == nil)
            model.previewShown()
            #expect(model.exportImage(shape: .story, palette: .podLight) != nil)
        }
    #endif

    @Test("Health-derived stats are off on the card until the person switches one on")
    func healthOffOnTheCard() async throws {
        let model = await loaded(dependencies(events: healthEvents()))
        let steps = try #require(model.stats.first { $0.id == "health.steps" })
        #expect(steps.sensitivity == .healthDerived)
        #expect(model.cardContent?.stats.contains { $0.label == "steps" } == false)
        #expect(model.cardContent?.stats.contains { $0.label.contains("focus") } == true)
        model.setIncluded("health.steps", true)
        #expect(model.cardContent?.stats.contains { $0.label == "steps" } == true)
        model.setIncluded("health.steps", false)
        model.setIncluded("focus.time", false)
        #expect(model.cardContent?.stats.contains { $0.label.contains("focus") } == false)
    }

    @Test("A circle Wrapped carries collective stats only and the viewer's own Milo")
    func circleSubject() async throws {
        let model = await loaded(dependencies())
        let circle = try #require(model.subjects.compactMap { subject -> WrappedViewModel.Subject? in
            if case .circle = subject {
                subject
            } else {
                nil
            }
        }.first)
        model.setSubject(circle)
        let report = try #require(model.circleReport)
        let dump = String(describing: report)
        for profile in DevelopmentFixtures.sampleProfiles {
            #expect(!dump.contains(profile.id.description))
            #expect(!dump.contains(profile.displayName))
        }
        #expect(model.cardContent?.layout == .circle)
    }

    @Test("Preferences are saved per account and read back by a new view model, as after a relaunch")
    func preferencesPersist() async {
        let store = InMemoryWrappedPreferencesStore()
        let first = await loaded(dependencies(preferences: store))
        first.setCategory(.milo, enabled: false)
        first.setIncludesNames(true)
        first.setKind(.month)
        try? await Task.sleep(for: .milliseconds(100))
        let second = await WrappedViewModel(dependencies: dependencies(preferences: store))
        await second.load()
        #expect(!second.preferences.enabledCategories.contains(.milo))
        #expect(second.preferences.includesCommitmentNames)
        #expect(second.kind == .month, "reopens on the period last looked at")
    }

    @Test("Ready notifications are off by default, planned when switched on and cleared when switched off")
    func readyNotifications() async {
        let scheduler = InMemoryWrappedReadyScheduler()
        var deps = await dependencies()
        deps.wrapped.readyScheduler = scheduler
        let model = WrappedViewModel(dependencies: deps)
        await model.load()
        let me = deps.currentUserID
        #expect(await scheduler.applied[me] == nil, "nothing is scheduled until the person asks")
        await model.setReadyNotification(.week, enabled: true)
        #expect(await scheduler.applied[me]?.map(\.kind) == [.week])
        await model.setReadyNotification(.week, enabled: false)
        #expect(await scheduler.applied[me]?.isEmpty == true)
    }

    @Test("A denied notification permission is reported and still saves the person's choice")
    func notificationsDenied() async {
        var deps = await dependencies()
        deps.wrapped.readyScheduler = InMemoryWrappedReadyScheduler(authorization: .denied)
        let model = WrappedViewModel(dependencies: deps)
        await model.load()
        await model.setReadyNotification(.week, enabled: true)
        #expect(model.notificationsDenied && model.preferences.weeklyReadyNotification)
    }
}
