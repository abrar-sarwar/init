import Foundation
import InItCore
import InItDesignSystem
import Observation

/// Settings: one place for the app's preferences. Every row here does something that already exists in the app;
/// a preference with nothing behind it is left out rather than shown as a toggle that does nothing.
@MainActor
@Observable
public final class SettingsViewModel {
    public enum Section: String, CaseIterable, Sendable, Identifiable {
        case account
        case healthAndTracking
        case notifications
        case appearance
        case privacy
        case support

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .account: "Account"
            case .healthAndTracking: "Health and Tracking"
            case .notifications: "Notifications"
            case .appearance: "Appearance"
            case .privacy: "Privacy"
            case .support: "Support"
            }
        }
    }

    /// A row and what it does. The view handles every case (the switch is exhaustive), so a row cannot exist
    /// without an action.
    public enum Row: String, CaseIterable, Sendable, Identifiable {
        // Account
        case editProfile
        case profilePhoto
        case framesAndBanners
        case signedInAs
        case signOut
        case deleteAccount
        // Health and Tracking
        case healthAndSources
        case activityLog
        case mealsAndWater
        // Notifications
        case notificationPermission
        case goalReminders
        case circleActivity
        // Appearance
        case theme
        case colorScheme
        case dashboard
        // Privacy
        case showMilo
        case achievementVisibility
        case blockedPeople
        case miloAndAI
        // Support
        case help
        case reportProblem
        case feedback
        case replayTour
        case version

        public var id: String {
            rawValue
        }

        public var section: Section {
            switch self {
            case .editProfile, .profilePhoto, .framesAndBanners, .signedInAs, .signOut, .deleteAccount: .account
            case .healthAndSources, .activityLog, .mealsAndWater: .healthAndTracking
            case .notificationPermission, .goalReminders, .circleActivity: .notifications
            case .theme, .colorScheme, .dashboard: .appearance
            case .showMilo, .achievementVisibility, .blockedPeople, .miloAndAI: .privacy
            case .help, .reportProblem, .feedback, .replayTour, .version: .support
            }
        }

        /// What the row does, in words. Shown nowhere; it documents the mapping and is checked by tests.
        public var action: String {
            switch self {
            case .editProfile: "Opens the profile editor (name, username, bio, interests, photo, banner)"
            case .profilePhoto: "Changes or removes the profile photo (library, camera, crop)"
            case .framesAndBanners: "Opens earned frames and banners (wear or take off)"
            case .signedInAs: "Shows the account's sign-in email"
            case .signOut: "Signs out and clears Health and location data from this device"
            case .deleteAccount: "Deletes the account after confirmation"
            case .healthAndSources: "Opens Apple Health, tracking sources, sync and gym places"
            case .activityLog: "Opens the activity log to review, correct or remove entries"
            case .mealsAndWater: "Opens optional meal and water tracking"
            case .notificationPermission: "Shows whether iOS allows InIt's notifications and opens iOS Settings"
            case .goalReminders: "Lists goals with reminders; each opens the goal where its reminders are set"
            case .circleActivity: "Opens each circle's activity and notification preferences"
            case .theme: "Sets the profile theme (saved to the profile)"
            case .colorScheme: "Sets dark, light or system appearance (this device)"
            case .dashboard: "Opens the Today dashboard editor"
            case .showMilo: "Sets whether others see this person's Milo"
            case .achievementVisibility: "Opens achievements, where each one's visibility is chosen"
            case .blockedPeople: "Lists blocked people and unblocks them"
            case .miloAndAI: "Opens Milo's conversations and the AI choice (on or off)"
            case .help: "Opens the help page (build configuration) in the app"
            case .reportProblem: "Writes a problem report: version, build, iOS version and device model only"
            case .feedback: "Sends beta feedback to the project (when this build collects it)"
            case .replayTour: "Replays the app tour"
            case .version: "Shows the app version and build"
            }
        }
    }

    /// What this build and account can actually do. Rows whose service is missing are not shown.
    public struct Capabilities: Sendable, Hashable {
        public var hasSession: Bool
        public var hasNotifications: Bool
        public var hasCircles: Bool
        /// A help page and a problem-report address are set in build configuration.
        public var hasHelp: Bool
        public var hasReportAddress: Bool
        /// Milo is running in this app (his conversations and the AI choice have somewhere to live).
        public var hasMilo: Bool
        /// This build sends beta feedback to the project.
        public var hasFeedback: Bool

        public init(
            hasSession: Bool,
            hasNotifications: Bool,
            hasCircles: Bool,
            hasHelp: Bool = false,
            hasReportAddress: Bool = false,
            hasMilo: Bool = false,
            hasFeedback: Bool = false
        ) {
            self.hasMilo = hasMilo
            self.hasFeedback = hasFeedback
            self.hasSession = hasSession
            self.hasNotifications = hasNotifications
            self.hasCircles = hasCircles
            self.hasHelp = hasHelp
            self.hasReportAddress = hasReportAddress
        }
    }

    /// The rows to show, by section, for what is available. A section with nothing to show is left out.
    public static func layout(for capabilities: Capabilities) -> [(section: Section, rows: [Row])] {
        let visible = Row.allCases.filter { row in
            switch row {
            case .signedInAs, .signOut, .deleteAccount: capabilities.hasSession
            case .notificationPermission, .goalReminders: capabilities.hasNotifications
            case .circleActivity: capabilities.hasCircles
            case .help: capabilities.hasHelp
            case .reportProblem: capabilities.hasReportAddress
            case .miloAndAI: capabilities.hasMilo
            case .feedback: capabilities.hasFeedback
            default: true
            }
        }
        return Section.allCases.compactMap { section in
            let rows = visible.filter { $0.section == section }
            return rows.isEmpty ? nil : (section, rows)
        }
    }

    public struct ReminderGoal: Identifiable, Sendable, Hashable {
        public let goal: Goal
        public let times: [ReminderTime]

        public var id: GoalID {
            goal.id
        }
    }

    public private(set) var profile: UserProfile?
    public private(set) var email: String?
    public private(set) var notificationAuthorization: ReminderAuthorization = .unavailable
    public private(set) var reminderGoals: [ReminderGoal] = []
    public private(set) var circles: [InItCore.Circle] = []
    public private(set) var errorMessage: String?
    public let buildInfo: BuildInfo
    public let dependencies: AppDependencies
    private let hasSession: Bool
    private let persist: @Sendable (UserProfile) async throws -> Void
    private let persistPicture: (@Sendable (URL?, MediaKind, UserID) async throws -> Void)?

    /// - Parameters:
    ///   - persist: how a changed profile is saved. The app passes the session's `updateProfile`, so the theme and
    ///     everything else that reads the session's profile change at once.
    ///   - persistPicture: how one changed picture is saved (the session's `setPicture`).
    public init(
        dependencies: AppDependencies,
        hasSession: Bool,
        persist: (@Sendable (UserProfile) async throws -> Void)? = nil,
        persistPicture: (@Sendable (URL?, MediaKind, UserID) async throws -> Void)? = nil
    ) {
        self.persistPicture = persistPicture
        self.dependencies = dependencies
        self.hasSession = hasSession
        buildInfo = dependencies.buildInfo
        let profiles = dependencies.profiles
        self.persist = persist ?? { try await profiles.update($0) }
    }

    /// Changing the profile photo from here: saved at once, like tapping the photo on the profile.
    public var photoEditor: ProfilePhotoEditor {
        if let editor = madePhotoEditor {
            return editor
        }
        let editor = makePhotoEditor()
        madePhotoEditor = editor
        return editor
    }

    @ObservationIgnored private var madePhotoEditor: ProfilePhotoEditor?

    private func makePhotoEditor() -> ProfilePhotoEditor {
        let service = ProfileMediaService(dependencies: dependencies, persistPicture: persistPicture)
        let owner = dependencies.currentUserID
        return ProfilePhotoEditor(
            ownerID: owner,
            service: service,
            // The change is always applied (service and owner are held strongly): if this screen went away mid-save,
            // the picture is still saved, or, when saving fails, its file is removed. Only showing it needs `self`.
            onStored: { [weak self] kind, url in
                let saved = try await service.apply(url, kind: kind, to: owner)
                self?.profile = saved
            },
            onRemove: { [weak self] kind in
                let saved = try await service.apply(nil, kind: kind, to: owner)
                self?.profile = saved
            }
        )
    }

    public var capabilities: Capabilities {
        Capabilities(
            hasSession: hasSession,
            hasNotifications: dependencies.reminders != nil,
            hasCircles: !circles.isEmpty,
            hasHelp: buildInfo.supportURL != nil,
            hasReportAddress: buildInfo.supportEmail != nil,
            hasFeedback: dependencies.feedback != nil && dependencies.diagnostics != nil
        )
    }

    /// The rows to show, given whether Milo is running in this app (he lives in the environment, not here).
    public func sections(hasMilo: Bool) -> [(section: Section, rows: [Row])] {
        var available = capabilities
        available.hasMilo = hasMilo
        return Self.layout(for: available)
    }

    /// The prefilled problem report for this device.
    public var problemReport: ProblemReport {
        ProblemReport.current(buildInfo: buildInfo)
    }

    public var sections: [(section: Section, rows: [Row])] {
        Self.layout(for: capabilities)
    }

    public var versionText: String {
        "\(buildInfo.version) (\(buildInfo.build))"
    }

    public var themeName: String {
        Theme.builtIn(id: profile?.themeID).name
    }

    public var notificationStatusText: String {
        switch notificationAuthorization {
        case .authorized: "Allowed"
        case .denied: "Off in iOS Settings"
        case .notDetermined: "Not asked yet"
        case .unavailable: "Not available"
        }
    }

    public func load() async {
        let me = dependencies.currentUserID
        profile = try? await dependencies.profiles.profile(for: me)
        email = await dependencies.auth.currentState().session?.email
        if let reminders = dependencies.reminders {
            notificationAuthorization = await reminders.authorization()
        }
        let goals = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
        reminderGoals = goals
            .filter { !$0.isArchived && !($0.schedule?.reminders.isEmpty ?? true) }
            .map { ReminderGoal(goal: $0, times: $0.schedule?.reminders ?? []) }
        circles = await (try? dependencies.circles.circles(containing: me)) ?? []
    }

    /// Saves the theme on the latest stored profile, so nothing else on it is disturbed.
    public func setTheme(_ id: String) async {
        await change { $0.themeID = id }
    }

    /// Whether other people see this person's Milo (on their profile and in shared pods).
    public func setShowsMilo(_ shows: Bool) async {
        await change { $0.showsMiloToOthers = shows }
    }

    public func clearError() {
        errorMessage = nil
    }

    private func change(_ edit: (inout UserProfile) -> Void) async {
        guard var latest = try? await dependencies.profiles.profile(for: dependencies.currentUserID) else {
            errorMessage = "Couldn't load your profile. Try again."
            return
        }
        edit(&latest)
        do {
            try await persist(latest)
            profile = latest
        } catch {
            errorMessage = "Couldn't save that change. Try again."
        }
    }
}
