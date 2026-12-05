import Foundation
import InItCore
import InItDesignSystem
import InItFixtures
import Testing
@testable import InItFeatures

/// Req 16: each Settings row with logic behind it does what `SettingsViewModel.Row.action` says. `SettingsTests` covers
/// the row map and hiding; `SupportRowsTests` covers Help and Report a problem. Rows that only push a screen are
/// checked by building that screen's model from the same dependencies Settings passes (see SettingsView).
@MainActor
@Suite("Req 16: Settings rows perform their actions")
struct SettingsActionsTests {
    // MARK: Appearance

    @Test("Theme: picking one saves it on the latest stored profile and leaves the rest of the profile alone")
    func themeSavesOnLatestProfile() async throws {
        let deps = AppDependencies.preview
        let me = deps.currentUserID
        let model = SettingsViewModel(dependencies: deps, hasSession: true)
        await model.load()
        // Something else changed the profile after Settings loaded it: the theme change must not undo that.
        var elsewhere = try await deps.profiles.profile(for: me)
        elsewhere.bio = "Changed on the profile screen"
        try await deps.profiles.update(elsewhere)

        let other = try #require(Theme.builtIn.first { $0.id != model.profile?.themeID })
        await model.setTheme(other.id)
        let stored = try await deps.profiles.profile(for: me)
        #expect(stored.themeID == other.id)
        #expect(stored.bio == "Changed on the profile screen")
        #expect(model.profile?.themeID == other.id && model.themeName == other.name)
        #expect(model.errorMessage == nil)
    }

    @Test("Theme: a failed save says so and keeps showing the theme that is really saved")
    func themeFailureIsReported() async throws {
        let deps = AppDependencies.preview
        let model = SettingsViewModel(dependencies: deps, hasSession: true, persist: { _ in throw URLError(.notConnectedToInternet) })
        await model.load()
        let before = model.profile?.themeID
        let other = try #require(Theme.builtIn.first { $0.id != before })
        await model.setTheme(other.id)
        #expect(model.errorMessage == "Couldn't save that change. Try again.")
        #expect(model.profile?.themeID == before)
        #expect(try await deps.profiles.profile(for: deps.currentUserID).themeID == before)
        model.clearError()
        #expect(model.errorMessage == nil)
    }

    // MARK: Privacy

    @Test("Show my Milo: off hides him from others, on shows him again, each saved on the profile")
    func showMiloToggles() async throws {
        let deps = AppDependencies.preview
        let model = SettingsViewModel(dependencies: deps, hasSession: true)
        await model.load()
        await model.setShowsMilo(false)
        #expect(try await deps.profiles.profile(for: deps.currentUserID).sharesMilo == false)
        #expect(model.profile?.sharesMilo == false)
        await model.setShowsMilo(true)
        #expect(try await deps.profiles.profile(for: deps.currentUserID).sharesMilo == true)
        #expect(model.profile?.sharesMilo == true)
    }

    @Test("Blocked people: the screen Settings opens lists this account's blocks and unblocking removes one")
    func blockedPeopleDestination() async {
        let deps = AppDependencies.preview
        let me = deps.currentUserID
        let first = DevelopmentFixtures.sampleMemberIDs[0]
        let second = DevelopmentFixtures.sampleMemberIDs[1]
        await deps.blocks.setBlocked(true, user: first, by: me)
        await deps.blocks.setBlocked(true, user: second, by: me)
        let settings = SettingsViewModel(dependencies: deps, hasSession: true)
        // SettingsView builds the screen as `BlockedPeopleViewModel(dependencies: viewModel.dependencies)`.
        let blocked = BlockedPeopleViewModel(dependencies: settings.dependencies)
        await blocked.load()
        #expect(Set(blocked.people.map(\.id)) == [first, second])
        await blocked.unblock(first)
        #expect(blocked.people.map(\.id) == [second])
        #expect(await deps.blocks.isBlocked(first, by: me) == false)
        #expect(await deps.blocks.isBlocked(second, by: me))
    }

    // MARK: Account

    @Test("Sign out: ends the session and clears Health and location data, but not the account's own data")
    func signOutWiresTheWipe() async {
        let wiped = WipeLog()
        var deps = AppDependencies.preview
        let me = deps.currentUserID
        deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: me, email: "sam@example.com", expiresAt: nil))
        deps.dataWipers = LocalDataWipers(
            health: [RecordingWiper(name: "health", log: wiped)],
            account: [RecordingWiper(name: "account", log: wiped)]
        )
        let session = SessionController(dependencies: deps)
        await session.refresh()
        #expect(session.phase.session?.userID == me)
        let settings = SettingsViewModel(dependencies: deps, hasSession: session.phase.session != nil)
        #expect(settings.sections.flatMap(\.rows).contains(.signOut), "the row is there while signed in")

        // What the Sign out row runs.
        await session.signOut()
        #expect(session.phase.session == nil)
        #expect(await wiped.events == ["health:\(me.description)"], "Health and places go; goals and the account stay")
        let signedOut = SettingsViewModel(dependencies: deps, hasSession: session.phase.session != nil)
        #expect(!signedOut.sections.flatMap(\.rows).contains(.signOut))
    }

    @Test("Delete account: the sheet Settings opens is armed by the loaded username and deletes through the session")
    func deleteAccountWiring() async throws {
        let wiped = WipeLog()
        var deps = AppDependencies.preview
        let me = deps.currentUserID
        deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: me, email: "sam@example.com", expiresAt: nil))
        deps.dataWipers = LocalDataWipers(
            health: [RecordingWiper(name: "health", log: wiped)],
            account: [RecordingWiper(name: "account", log: wiped)]
        )
        let session = SessionController(dependencies: deps)
        await session.refresh()
        let settings = SettingsViewModel(dependencies: deps, hasSession: true)
        await settings.load()
        let handle = try #require(settings.profile?.handle)

        // SettingsView: AccountDeletionViewModel(handle: viewModel.profile?.handle, perform: { await session?.deleteAccount() })
        let sheet = AccountDeletionViewModel(handle: settings.profile?.handle, perform: { await session.deleteAccount() })
        sheet.typed = "not it"
        #expect(!sheet.canConfirm)
        await sheet.confirm()
        #expect(sheet.phase == .confirming && session.phase.session != nil, "nothing happens unarmed")
        sheet.typed = handle
        #expect(sheet.canConfirm)
        await sheet.confirm()
        #expect(sheet.phase == .deleted)
        #expect(session.phase.session == nil)
        #expect(await wiped.events == ["health:\(me.description)", "account:\(me.description)"])
    }

    // MARK: Notifications

    @Test("Notification permission: the row reads iOS's answer and words each state")
    func notificationPermissionStates() async {
        let cases: [(ReminderAuthorization, String)] = [
            (.authorized, "Allowed"), (.denied, "Off in iOS Settings"), (.notDetermined, "Not asked yet"), (.unavailable, "Not available"),
        ]
        for (authorization, text) in cases {
            var deps = AppDependencies.preview
            deps.reminders = InMemoryReminderScheduler(authorization: authorization)
            let model = SettingsViewModel(dependencies: deps, hasSession: true)
            await model.load()
            #expect(model.notificationAuthorization == authorization)
            #expect(model.notificationStatusText == text)
            #expect(model.sections.flatMap(\.rows).contains(.notificationPermission))
        }
        let none = SettingsViewModel(dependencies: .preview, hasSession: true)
        await none.load()
        #expect(none.notificationStatusText == "Not available")
    }

    @Test("Goal reminders: lists exactly the active goals that have reminders, with their times")
    func goalRemindersListing() async throws {
        var deps = AppDependencies.preview
        let me = UserID()
        deps.currentUserID = me
        // A repository that also returns archived goals (a server read can), so Settings' own filter is what is tested.
        deps.goals = EveryGoal()
        deps.reminders = InMemoryReminderScheduler()
        let target = GoalTarget(metric: .completion, value: 1, cadence: .daily)
        let morning = Goal(
            ownerID: me,
            title: "Stretch",
            category: .wellness,
            target: target,
            schedule: GoalSchedule(reminders: [ReminderTime(hour: 7, minute: 0), ReminderTime(hour: 21, minute: 30)])
        )
        let silent = Goal(ownerID: me, title: "Journal", category: .wellness, target: target, schedule: GoalSchedule(reminders: []))
        let unscheduled = Goal(ownerID: me, title: "Walk", category: .fitness, target: target)
        let archived = Goal(
            ownerID: me,
            title: "Old habit",
            category: .other,
            target: target,
            isArchived: true,
            schedule: GoalSchedule(reminders: [ReminderTime(hour: 8, minute: 0)])
        )
        let someoneElses = Goal(
            ownerID: UserID(),
            title: "Not mine",
            category: .other,
            target: target,
            schedule: GoalSchedule(reminders: [ReminderTime(hour: 9, minute: 0)])
        )
        for goal in [morning, silent, unscheduled, archived, someoneElses] {
            try await deps.goals.save(goal)
        }
        let model = SettingsViewModel(dependencies: deps, hasSession: true)
        await model.load()
        #expect(model.reminderGoals.map(\.goal.id) == [morning.id])
        #expect(model.reminderGoals.first?.times == [ReminderTime(hour: 7, minute: 0), ReminderTime(hour: 21, minute: 30)])
        #expect(model.sections.flatMap(\.rows).contains(.goalReminders))
    }

    @Test("Circle activity: shown once the person is in a circle; the screen it opens saves that circle's preferences")
    func circleActivity() async {
        var stranger = AppDependencies.preview
        stranger.currentUserID = UserID()
        let lonely = SettingsViewModel(dependencies: stranger, hasSession: true)
        await lonely.load()
        #expect(lonely.circles.isEmpty && !lonely.sections.flatMap(\.rows).contains(.circleActivity))

        let deps = AppDependencies.preview
        let model = SettingsViewModel(dependencies: deps, hasSession: true)
        await model.load()
        let circle = DevelopmentFixtures.commitmentCircle.id
        #expect(model.circles.map(\.id).contains(circle))
        #expect(model.sections.flatMap(\.rows).contains(.circleActivity))

        // CircleActivitySettingsList opens CircleActivityFeedViewModel(circleID:dependencies:) for the picked circle.
        let preferences = CircleActivityFeedViewModel(circleID: circle, dependencies: model.dependencies)
        await preferences.load()
        await preferences.setLevel(.muted)
        #expect(preferences.notice == nil)
        let reloaded = CircleActivityFeedViewModel(circleID: circle, dependencies: model.dependencies)
        await reloaded.load()
        #expect(reloaded.preference.level == .muted, "saved, not just shown")
    }

    // MARK: Milo & AI, and feedback

    @Test("Milo & AI: shown only where Milo runs; the screen it opens turns AI on and off for this person")
    func miloAndAI() async {
        var deps = AppDependencies.preview
        deps.ai = AIServices(
            gateway: MockAIGateway(behavior: .normal),
            settings: InMemoryAISettingsStore([deps.currentUserID: .off]),
            memories: InMemoryMiloMemoryRepository(),
            label: "Development mock (no AI model)",
            isMock: true,
            now: { DevelopmentFixtures.referenceDate }
        )
        let settings = SettingsViewModel(dependencies: deps, hasSession: true)
        #expect(!settings.sections(hasMilo: false).flatMap(\.rows).contains(.miloAndAI))
        #expect(settings.sections(hasMilo: true).flatMap(\.rows).contains(.miloAndAI))
        #expect(settings.sections(hasMilo: true).first { $0.rows.contains(.miloAndAI) }?.section == .privacy)

        // MiloSettingsView works on the app's MiloViewModel, built from the same dependencies.
        let milo = MiloViewModel(dependencies: settings.dependencies)
        await milo.load()
        #expect(milo.offersAI && !milo.aiSettings.externalProcessing, "AI starts off")
        #expect(await milo.updateAISettings(AISettings(externalProcessing: true, memoryEnabled: false)))
        #expect(milo.aiSettings.externalProcessing && milo.isLiveModel)
        let reread = MiloViewModel(dependencies: settings.dependencies)
        await reread.load()
        #expect(reread.aiSettings.externalProcessing, "saved for this person, not just on screen")
        #expect(await reread.updateAISettings(.off))
        #expect(!reread.isLiveModel)
    }

    @Test("Send feedback: shown only when this build has both the feedback service and diagnostics")
    func feedbackRow() {
        let context = DeviceContext(appVersion: "0.1.0", build: "7", osVersion: "iOS 18.2", deviceModel: "iPhone15,3")
        let diagnostics = DiagnosticsReporter(uploader: nil, queue: NoQueue(), context: context)
        func rows(feedback: (any FeedbackSubmitting)?, diagnostics: DiagnosticsReporter?) -> [SettingsViewModel.Row] {
            var deps = AppDependencies.preview
            deps.feedback = feedback
            deps.diagnostics = diagnostics
            return SettingsViewModel(dependencies: deps, hasSession: true).sections.flatMap(\.rows)
        }
        #expect(!rows(feedback: nil, diagnostics: nil).contains(.feedback))
        #expect(!rows(feedback: NoFeedback(), diagnostics: nil).contains(.feedback))
        #expect(!rows(feedback: nil, diagnostics: diagnostics).contains(.feedback))
        #expect(rows(feedback: NoFeedback(), diagnostics: diagnostics).contains(.feedback))
        #expect(rows(feedback: NoFeedback(), diagnostics: diagnostics).last == .version, "Support still ends with the version")
    }

    // MARK: Pure navigation

    @Test("Rows that only open a screen build it from Settings' own dependencies")
    func navigationDestinations() async {
        let deps = AppDependencies.preview
        let arranged = DashboardConfiguration(modules: [DashboardModule(.water), DashboardModule(.reading)], isCustomized: true)
        await deps.dashboards.save(arranged, for: deps.currentUserID)
        await deps.dashboards.save(DashboardConfiguration(modules: [DashboardModule(.sleep)], isCustomized: true), for: UserID())
        let settings = SettingsViewModel(dependencies: deps, hasSession: true)
        await settings.load()
        // Today dashboard: EditDashboardView(viewModel: DashboardEditorViewModel(dependencies: dependencies)).
        let dashboard = DashboardEditorViewModel(dependencies: settings.dependencies)
        await dashboard.load()
        #expect(dashboard.chosen == arranged.modules, "the editor opens on this account's own arrangement")
        #expect(settings.dependencies.currentUserID == deps.currentUserID)
        #expect(settings.versionText == "\(deps.buildInfo.version) (\(deps.buildInfo.build))")
    }
}

private actor WipeLog {
    private(set) var events: [String] = []
    func add(_ event: String) {
        events.append(event)
    }
}

private struct RecordingWiper: LocalDataWiping {
    let name: String
    let log: WipeLog
    func wipeLocalData(for userID: UserID) async {
        await log.add("\(name):\(userID.description)")
    }
}

/// Returns every goal of the owner, archived ones included.
private actor EveryGoal: GoalRepository {
    private var stored: [Goal] = []
    func goals(ownedBy userID: UserID) async throws -> [Goal] {
        stored.filter { $0.ownerID == userID }
    }

    func goal(id: GoalID) async throws -> Goal {
        guard let goal = stored.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        return goal
    }

    func save(_ goal: Goal) async throws {
        stored.removeAll { $0.id == goal.id }
        stored.append(goal)
    }

    func entries(for _: GoalID) async throws -> [ProgressEntry] {
        []
    }

    func record(_: ProgressEntry) async throws {}
}

private struct NoFeedback: FeedbackSubmitting {
    func submit(_: FeedbackReport, from _: UserID) async throws {}
}

private actor NoQueue: DiagnosticsQueueStoring {
    func load() async -> [DiagnosticReport] {
        []
    }

    func save(_: [DiagnosticReport]) async {}
}
