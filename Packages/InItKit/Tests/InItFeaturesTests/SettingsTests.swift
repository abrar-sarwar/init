import Foundation
import InItCore
import InItDesignSystem
import InItFixtures
import Testing
@testable import InItFeatures

@MainActor
@Suite("Settings")
struct SettingsTests {
    private let everything = SettingsViewModel.Capabilities(
        hasSession: true, hasNotifications: true, hasCircles: true, hasHelp: true, hasReportAddress: true,
        hasMilo: true, hasFeedback: true
    )

    @Test("every row belongs to one section, in the spec's order, and says what it does")
    func everyRowHasAnAction() {
        let layout = SettingsViewModel.layout(for: everything)
        #expect(layout.map(\.section) == [.account, .healthAndTracking, .notifications, .appearance, .privacy, .support])
        let rows = layout.flatMap(\.rows)
        #expect(rows == SettingsViewModel.Row.allCases, "with everything available, every row is shown once")
        for row in rows {
            #expect(!row.action.isEmpty)
            #expect(layout.first { $0.rows.contains(row) }?.section == row.section)
        }
    }

    @Test("rows with nothing behind them are not shown")
    func hiddenWithoutService() {
        let bare = SettingsViewModel.Capabilities(hasSession: false, hasNotifications: false, hasCircles: false)
        let rows = SettingsViewModel.layout(for: bare).flatMap(\.rows)
        #expect(!rows.contains(.signOut) && !rows.contains(.deleteAccount) && !rows.contains(.signedInAs))
        #expect(!rows.contains(.notificationPermission) && !rows.contains(.goalReminders))
        #expect(!rows.contains(.circleActivity))
        #expect(!rows.contains(.miloAndAI) && !rows.contains(.feedback), "no Milo or feedback service, no row")
        #expect(!SettingsViewModel.layout(for: bare).map(\.section).contains(.notifications), "an empty section is left out")
        #expect(rows.contains(.editProfile) && rows.contains(.version) && rows.contains(.blockedPeople))
    }

    @Test("loading reads the profile, notification permission, reminders and circles")
    func load() async {
        var deps = AppDependencies.preview
        deps.reminders = InMemoryReminderScheduler()
        let model = SettingsViewModel(dependencies: deps, hasSession: true)
        await model.load()
        #expect(model.profile?.id == deps.currentUserID)
        #expect(model.versionText == "0.0.0 (0)")
        #expect(model.capabilities.hasNotifications)
        #expect(model.capabilities.hasCircles == !model.circles.isEmpty)
        for entry in model.reminderGoals {
            #expect(!entry.times.isEmpty && !entry.goal.isArchived)
        }
        let withoutReminders = SettingsViewModel(dependencies: .preview, hasSession: false)
        await withoutReminders.load()
        #expect(!withoutReminders.sections.flatMap(\.rows).contains(.goalReminders))
    }

    @Test("theme and Milo visibility are saved on the stored profile through the session's writer")
    func profileSettingsPersist() async throws {
        let deps = AppDependencies.preview
        let writes = Writes()
        let profiles = deps.profiles
        let model = SettingsViewModel(dependencies: deps, hasSession: true, persist: { profile in
            await writes.add(profile)
            try await profiles.update(profile)
        })
        await model.load()
        let other = try #require(Theme.builtIn.first { $0.id != model.profile?.themeID })
        await model.setTheme(other.id)
        #expect(try await deps.profiles.profile(for: deps.currentUserID).themeID == other.id)
        #expect(model.themeName == other.name)
        await model.setShowsMilo(false)
        #expect(try await deps.profiles.profile(for: deps.currentUserID).sharesMilo == false)
        #expect(await writes.count == 2, "both went through the given writer")
    }

    @Test("blocked people lists only blocks this person made, and unblocks")
    func blockedPeople() async {
        let deps = AppDependencies.preview
        let me = deps.currentUserID
        let blockedByMe = DevelopmentFixtures.sampleMemberIDs[0]
        let blockedMe = DevelopmentFixtures.sampleMemberIDs[1]
        await deps.blocks.setBlocked(true, user: blockedByMe, by: me)
        await deps.blocks.setBlocked(true, user: me, by: blockedMe)
        let model = BlockedPeopleViewModel(dependencies: deps)
        await model.load()
        #expect(model.people.map(\.id) == [blockedByMe], "someone who blocked you is never named")
        #expect(model.people.first?.handle != nil)
        await model.unblock(blockedByMe)
        #expect(model.people.isEmpty)
        #expect(await deps.blocks.isBlocked(blockedByMe, by: me) == false)
        #expect(await deps.blocks.isBlocked(me, by: blockedMe), "their block on you is untouched")
    }
}

private actor Writes {
    private(set) var count = 0
    func add(_: UserProfile) {
        count += 1
    }
}
