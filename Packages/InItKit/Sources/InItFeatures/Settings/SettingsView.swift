import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// Settings in native sections. Each row opens or changes something that already works elsewhere in the app;
/// see `SettingsViewModel.Row.action` for the full map.
@MainActor
public struct SettingsView: View {
    @State private var viewModel: SettingsViewModel
    private let session: SessionController?
    @State private var showEditor = false
    @State private var showRewards = false
    @State private var showTracking = false
    @State private var showDashboard = false
    @State private var showAchievements = false
    @State private var confirmDelete = false
    @State private var supportSheet: SupportSheet?
    @Environment(\.colors) private var colors
    @Environment(\.replayTutorial) private var replayTutorial
    @Environment(\.openURL) private var openURL
    @Environment(MiloViewModel.self) private var milo: MiloViewModel?
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.default.rawValue

    /// Set by the screen that pushed Settings: it closes Settings and starts the tour once Settings is gone, so the tour's
    /// first anchors are on screen. Without it the tour starts at once.
    private let onReplayTour: (@MainActor () -> Void)?

    public init(viewModel: SettingsViewModel, session: SessionController?, onReplayTour: (@MainActor () -> Void)? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.session = session
        self.onReplayTour = onReplayTour
    }

    private var dependencies: AppDependencies {
        viewModel.dependencies
    }

    public var body: some View {
        Form {
            ForEach(viewModel.sections(hasMilo: milo != nil), id: \.section) { entry in
                Section {
                    ForEach(entry.rows) { row in
                        self.row(row).listRowBackground(colors.surface)
                    }
                } header: {
                    Text(entry.section.title)
                } footer: {
                    footer(for: entry.section)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background)
        .tint(colors.accentStrong)
        .navigationTitle("Settings")
        .inlineTitle()
        .task { await viewModel.load() }
        .profilePhotoEditing(viewModel.photoEditor, hasPicture: { kind in
            (kind == .avatar ? viewModel.profile?.avatarURL : viewModel.profile?.bannerURL) != nil
        })
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: {
                if !$0 {
                    viewModel.clearError()
                }
            })
        ) {
            Button("OK", role: .cancel) { viewModel.clearError() }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .sheet(isPresented: $showEditor, onDismiss: { Task { await viewModel.load() } }) {
            if let profile = viewModel.profile {
                ProfileEditorView(viewModel: ProfileEditorViewModel(profile: profile, dependencies: dependencies)) { updated in
                    Task { try? await session?.updateProfile(updated) }
                }
            }
        }
        .sheet(isPresented: $showRewards, onDismiss: { Task { await viewModel.load() } }) {
            ProfileRewardsView(viewModel: ProfileRewardsViewModel(dependencies: dependencies))
        }
        .sheet(isPresented: $showTracking) {
            TrackingSettingsView(viewModel: TrackingSettingsViewModel(dependencies: dependencies))
        }
        .sheet(isPresented: $showDashboard) {
            EditDashboardView(viewModel: DashboardEditorViewModel(dependencies: dependencies))
        }
        .sheet(isPresented: $showAchievements) {
            AchievementsView(viewModel: AchievementsViewModel(dependencies: dependencies))
        }
        .sheet(isPresented: $confirmDelete) {
            AccountDeletionSheet(viewModel: AccountDeletionViewModel(
                handle: viewModel.profile?.handle,
                perform: { await session?.deleteAccount() ?? .ignored }
            ))
        }
        .supportSheet($supportSheet)
        .accessibilityIdentifier("screen.settings")
    }

    // MARK: Rows

    /// Every row is handled here (the switch is exhaustive), so a row cannot exist without an action.
    @ViewBuilder
    private func row(_ row: SettingsViewModel.Row) -> some View {
        switch row {
        case .editProfile, .profilePhoto, .framesAndBanners, .signedInAs, .signOut, .deleteAccount:
            accountRow(row)
        case .healthAndSources, .activityLog, .mealsAndWater, .notificationPermission, .goalReminders, .circleActivity:
            trackingRow(row)
        case .help, .reportProblem:
            supportRow(row)
        case .miloAndAI, .feedback:
            miloAndFeedbackRow(row)
        case .theme, .colorScheme, .dashboard, .showMilo, .achievementVisibility, .blockedPeople, .replayTour, .version:
            preferenceRow(row)
        }
    }

    /// Milo's conversations and the AI choice, and beta feedback. Both only appear when there is something behind them.
    @ViewBuilder
    private func miloAndFeedbackRow(_ row: SettingsViewModel.Row) -> some View {
        switch row {
        case .miloAndAI:
            if let milo {
                NavigationLink { MiloSettingsView(viewModel: milo) } label: {
                    LabeledContent {
                        Text(milo.offersAI ? (milo.aiSettings.externalProcessing ? "AI on" : "AI off") : "Conversations")
                            .foregroundStyle(colors.textSecondary)
                    } label: {
                        label("Milo & AI", systemImage: "bubble.left.and.text.bubble.right")
                    }
                }
                .accessibilityIdentifier("profile.miloSettings")
            }
        case .feedback:
            if let feedback = dependencies.feedback, let diagnostics = dependencies.diagnostics {
                NavigationLink {
                    FeedbackView(model: FeedbackViewModel(
                        service: feedback,
                        user: session?.phase.session?.userID,
                        context: diagnostics.deviceContext
                    ))
                } label: {
                    LabeledContent {
                        Text("Beta").foregroundStyle(colors.textSecondary)
                    } label: {
                        label("Send feedback", systemImage: "envelope.open")
                    }
                }
                .accessibilityIdentifier("profile.feedback")
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func accountRow(_ row: SettingsViewModel.Row) -> some View {
        switch row {
        case .editProfile:
            button("Name, username and bio", systemImage: "person.text.rectangle", detail: viewModel.profile.map { "@\($0.handle)" }) {
                showEditor = true
            }
            .accessibilityIdentifier("settings.editProfile")
        case .profilePhoto:
            button("Profile photo", systemImage: "person.crop.circle", detail: viewModel.profile?.avatarURL == nil ? "Initials" : "Photo") {
                viewModel.photoEditor.begin(.avatar)
            }
            .accessibilityIdentifier("settings.profilePhoto")
        case .framesAndBanners:
            button("Frames and banners", systemImage: "rectangle.on.rectangle", detail: nil) { showRewards = true }
                .accessibilityIdentifier("settings.rewards")
        case .signedInAs:
            LabeledContent {
                Text(viewModel.email ?? "Signed in").foregroundStyle(colors.textSecondary)
            } label: {
                label("Signed in as", systemImage: "key")
            }
            .accessibilityIdentifier("settings.signedInAs")
        case .signOut:
            Button { Task { await session?.signOut() } } label: {
                label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .accessibilityIdentifier("profile.signOut")
        case .deleteAccount:
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Delete account", systemImage: "trash").foregroundStyle(colors.danger)
            }
            .accessibilityIdentifier("profile.delete")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func trackingRow(_ row: SettingsViewModel.Row) -> some View {
        switch row {
        case .healthAndSources:
            button("Apple Health, sources and location", systemImage: "heart.text.square", detail: nil) { showTracking = true }
                .accessibilityIdentifier("profile.tracking")
        case .activityLog:
            NavigationLink { ActivityLogView(dependencies: dependencies) } label: {
                label("Activity log and history", systemImage: "list.bullet.rectangle")
            }
            .accessibilityIdentifier("profile.activityLog")
        case .mealsAndWater:
            NavigationLink { NutritionView(dependencies: dependencies) } label: {
                label("Meals and water", systemImage: "fork.knife")
            }
            .accessibilityIdentifier("profile.nutrition")
        case .notificationPermission:
            notificationPermissionRow
        case .goalReminders:
            NavigationLink { GoalRemindersView(goals: viewModel.reminderGoals, dependencies: dependencies) } label: {
                LabeledContent {
                    Text(viewModel.reminderGoals.isEmpty ? "None" : "\(viewModel.reminderGoals.count)")
                } label: {
                    label("Goal reminders", systemImage: "bell")
                }
            }
            .accessibilityIdentifier("settings.goalReminders")
        case .circleActivity:
            NavigationLink { CircleActivitySettingsList(circles: viewModel.circles, dependencies: dependencies) } label: {
                label("Circle activity", systemImage: "person.3")
            }
            .accessibilityIdentifier("settings.circleActivity")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func preferenceRow(_ row: SettingsViewModel.Row) -> some View {
        switch row {
        case .theme:
            Picker(selection: Binding(
                get: { viewModel.profile?.themeID ?? Theme.matcha.id },
                set: { id in Task { await viewModel.setTheme(id) } }
            )) {
                ForEach(Theme.builtIn) { Text($0.name).tag($0.id) }
            } label: {
                label("Theme", systemImage: "paintpalette")
            }
            .accessibilityIdentifier("settings.theme")
        case .colorScheme:
            Picker(selection: $appearance) {
                ForEach(AppearancePreference.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                label("Light or dark", systemImage: "circle.lefthalf.filled")
            }
            .accessibilityIdentifier("profile.appearance")
        case .dashboard:
            button("Today dashboard", systemImage: "square.grid.2x2", detail: "Edit") { showDashboard = true }
                .accessibilityIdentifier("settings.dashboard")
        case .showMilo:
            Toggle(isOn: Binding(
                get: { viewModel.profile?.sharesMilo ?? true },
                set: { shows in Task { await viewModel.setShowsMilo(shows) } }
            )) {
                label("Show my Milo to others", systemImage: "eye")
            }
            .accessibilityIdentifier("settings.showMilo")
        case .achievementVisibility:
            button("Who sees my achievements", systemImage: "flag", detail: nil) { showAchievements = true }
                .accessibilityIdentifier("settings.achievements")
        case .blockedPeople:
            NavigationLink { BlockedPeopleView(viewModel: BlockedPeopleViewModel(dependencies: dependencies)) } label: {
                label("Blocked people", systemImage: "hand.raised")
            }
            .accessibilityIdentifier("settings.blocked")
        case .replayTour:
            Button { (onReplayTour ?? replayTutorial)() } label: {
                label("Replay the tour", systemImage: "sparkles")
            }
            .accessibilityIdentifier("profile.replayTutorial")
        case .version:
            LabeledContent {
                Text(viewModel.versionText).foregroundStyle(colors.textSecondary)
            } label: {
                label("Version", systemImage: "info.circle")
            }
            .accessibilityIdentifier("settings.version")
        default:
            EmptyView()
        }
    }

    private var notificationPermissionRow: some View {
        #if canImport(UIKit)
            Button {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            } label: {
                LabeledContent {
                    Text(viewModel.notificationStatusText).foregroundStyle(colors.textSecondary)
                } label: {
                    label("Notifications in iOS Settings", systemImage: "app.badge")
                }
            }
            .accessibilityHint("Opens iOS Settings")
            .accessibilityIdentifier("settings.notifications")
        #else
            LabeledContent {
                Text(viewModel.notificationStatusText)
            } label: {
                label("Notifications", systemImage: "app.badge")
            }
        #endif
    }

    @ViewBuilder
    private func footer(for section: SettingsViewModel.Section) -> some View {
        switch section {
        case .healthAndTracking:
            Text("Read-only access to Apple Health. Health data and gym places stay on this device and are never used for ads.")
        case .notifications:
            Text("Reminders are set on each goal. Circle activity settings change what each circle shows you in the app.")
        case .privacy:
            Text("Goals are private until you choose to share one.")
        case .account, .appearance, .support:
            EmptyView()
        }
    }

    private func label(_ title: String, systemImage: String) -> some View {
        Label {
            Text(title).font(Typography.body).foregroundStyle(colors.textPrimary)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(colors.accentStrong)
        }
    }

    /// Help and Report a problem. Each is shown only when its value is set in build configuration (see `capabilities`).
    @ViewBuilder
    private func supportRow(_ row: SettingsViewModel.Row) -> some View {
        let info = viewModel.buildInfo
        if row == .help, let url = info.supportURL {
            button("Help", systemImage: "questionmark.circle", detail: nil) { supportSheet = .help(url) }
                .accessibilityIdentifier("settings.help")
        } else if row == .reportProblem, let address = info.supportEmail {
            button("Report a problem", systemImage: "exclamationmark.bubble", detail: nil) {
                let report = viewModel.problemReport
                if SupportMail.canCompose {
                    supportSheet = .report(address: address, report: report)
                } else if let url = report.mailtoURL(to: address) {
                    openURL(url)
                }
            }
            .accessibilityIdentifier("settings.reportProblem")
        }
    }

    private func button(_ title: String, systemImage: String, detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                label(title, systemImage: systemImage)
                Spacer(minLength: Spacing.sm)
                if let detail {
                    Text(detail).font(Typography.footnote).foregroundStyle(colors.textTertiary)
                }
                Image(systemName: "chevron.right").font(Typography.footnoteStrong).foregroundStyle(colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Goals that have reminders, with their times. Each opens the goal, where its reminders are changed.
struct GoalRemindersView: View {
    let goals: [SettingsViewModel.ReminderGoal]
    let dependencies: AppDependencies
    @Environment(\.colors) private var colors

    var body: some View {
        List {
            Section {
                if goals.isEmpty {
                    Text("No reminders yet. Add one from a goal's schedule.").foregroundStyle(colors.textSecondary)
                }
                ForEach(goals) { entry in
                    NavigationLink { GoalDetailView(goal: entry.goal, dependencies: dependencies) } label: {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(entry.goal.title).font(Typography.body).foregroundStyle(colors.textPrimary)
                            Text(entry.times.map(Self.format).joined(separator: ", "))
                                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                    }
                    .listRowBackground(colors.surface)
                }
            } footer: {
                Text("Reminders are delivered by this device. Nothing about them is sent to a server.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background)
        .navigationTitle("Goal reminders")
        .inlineTitle()
    }

    static func format(_ time: ReminderTime) -> String {
        var components = DateComponents()
        components.hour = time.hour
        components.minute = time.minute
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// The person's circles; each opens that circle's activity and notification preferences.
struct CircleActivitySettingsList: View {
    let circles: [InItCore.Circle]
    let dependencies: AppDependencies
    @State private var selected: InItCore.Circle?
    @Environment(\.colors) private var colors

    var body: some View {
        List {
            ForEach(circles) { circle in
                Button { selected = circle } label: {
                    HStack {
                        Text(circle.name).font(Typography.body).foregroundStyle(colors.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right").font(Typography.footnoteStrong).foregroundStyle(colors.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(colors.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background)
        .navigationTitle("Circle activity")
        .inlineTitle()
        .sheet(item: $selected) { circle in
            CircleActivityPreferencesHost(circleID: circle.id, dependencies: dependencies)
        }
    }
}

/// Loads a circle's stored preferences, then shows the circle's own settings screen.
private struct CircleActivityPreferencesHost: View {
    @State private var model: CircleActivityFeedViewModel

    init(circleID: CircleID, dependencies: AppDependencies) {
        _model = State(initialValue: CircleActivityFeedViewModel(circleID: circleID, dependencies: dependencies))
    }

    var body: some View {
        CircleNotificationSettingsView(model: model).task { await model.load() }
    }
}

#if os(iOS)
    #Preview("Settings") {
        NavigationStack {
            SettingsView(viewModel: SettingsViewModel(dependencies: .preview, hasSession: true), session: nil)
        }
        .theme(.matcha)
    }
#endif
