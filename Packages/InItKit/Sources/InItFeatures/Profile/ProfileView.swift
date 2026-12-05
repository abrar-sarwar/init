import InItCore
import InItDesignSystem
import SwiftUI

/// Your profile: you first (photo, name, what you're into), with your Milo beside you as a second,
/// playful identity. The photo is always yours to set; Milo never replaces it.
@MainActor
public struct ProfileView: View {
    @State private var viewModel: ProfileViewModel
    private let session: SessionController?
    private let dependencies: AppDependencies
    @State private var showEditor = false
    @State private var confirmDelete = false
    @State private var archived: [Goal] = []
    @State private var showWardrobe = false
    @State private var showProfileRewards = false
    @State private var showTracking = false
    #if DEBUG
        @State private var showDeveloperTools = false
    #endif
    @State private var showAchievements = false
    @State private var showRecap = false
    @State private var clipCollection: ClipsFeedViewModel.Collection?
    @Environment(MiloLookModel.self) private var look: MiloLookModel?
    @Environment(MiloViewModel.self) private var milo: MiloViewModel?
    @Environment(\.colors) private var colors
    @Environment(\.replayTutorial) private var replayTutorial
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.default.rawValue

    public init(viewModel: ProfileViewModel, dependencies: AppDependencies, session: SessionController? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
        self.session = session
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    LoadStateView(viewModel.state, retry: viewModel.load) { content in
                        header(content)
                        stats(content)
                        if !content.profile.interests.isEmpty {
                            interests(content.profile)
                        }
                        miloSection(content.profile)
                    }
                    journeyRow
                    if dependencies.videos != nil {
                        HStack(spacing: Spacing.sm) {
                            Button("Your clips", systemImage: "play.rectangle") { clipCollection = .published }
                                .buttonStyle(.inItSecondary)
                            Button("Saved clips", systemImage: "bookmark") { clipCollection = .saved }
                                .buttonStyle(.inItSecondary)
                        }
                    }
                    achievementsRow
                    AchievementShowcaseStrip(dependencies: dependencies)
                    if !archived.isEmpty {
                        archivedSection
                    }
                    settings
                    if session != nil {
                        accountActions
                    }
                    if viewModel.buildInfo.isDevelopment {
                        developerSection
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .navigationTitle("Profile")
            .clearingFloatingTabBar()
            .largeTitleIfAvailable()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showEditor = true } label: { Image(systemName: "pencil") }
                        .tutorialTarget(.editProfile)
                        .accessibilityLabel("Edit profile")
                        .accessibilityIdentifier("profile.edit")
                }
                #if DEBUG
                    if viewModel.buildInfo.showsDeveloperTools {
                        ToolbarItem(placement: .automatic) {
                            Button { showDeveloperTools = true } label: { Image(systemName: "hammer") }
                                .accessibilityLabel("Developer Tools")
                                .accessibilityIdentifier("profile.developerTools")
                        }
                    }
                #endif
            }
            .navigationDestination(for: Goal.self) { goal in
                GoalDetailView(goal: goal, dependencies: dependencies) { Task { await reload() } }
            }
            .navigationDestination(isPresented: $showRecap) {
                RecapView(viewModel: RecapViewModel(dependencies: dependencies))
            }
        }
        .sheet(isPresented: $showEditor) {
            if let profile = viewModel.state.value?.profile {
                ProfileEditorView(viewModel: ProfileEditorViewModel(profile: profile, dependencies: dependencies)) { updated in
                    Task {
                        try? await session?.updateProfile(updated)
                        await reload()
                    }
                }
            }
        }
        .sheet(isPresented: $showAchievements) {
            AchievementsView(viewModel: AchievementsViewModel(dependencies: dependencies))
        }
        #if DEBUG
        .sheet(isPresented: $showDeveloperTools) {
            if viewModel.buildInfo.showsDeveloperTools {
                DeveloperToolsView(tracking: TrackingCoordinator(dependencies: dependencies))
            }
        }
        #endif
        .sheet(isPresented: $showTracking) {
            TrackingSettingsView(viewModel: TrackingSettingsViewModel(dependencies: dependencies))
        }
        .sheet(isPresented: $showWardrobe, onDismiss: { Task { await reload() } }) {
            WardrobeView(viewModel: WardrobeViewModel(dependencies: dependencies, look: look ?? MiloLookModel(dependencies: dependencies)))
        }
        .sheet(isPresented: $showProfileRewards, onDismiss: { Task { await reload() } }) {
            ProfileRewardsView(viewModel: ProfileRewardsViewModel(dependencies: dependencies))
        }
        .sheet(item: $clipCollection) { collection in
            ClipsFeedView(
                viewModel: ClipsFeedViewModel(dependencies: dependencies, collection: collection),
                dependencies: dependencies
            )
        }
        .task { await reload() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.profile.accessibilityIdentifier)
    }

    private func reload() async {
        await viewModel.load()
        if let local = dependencies.goalMaintenance {
            archived = await local.archivedGoals(ownedBy: dependencies.currentUserID)
        }
    }

    // MARK: Identity

    private func header(_ content: ProfileViewModel.Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if ProfileBannerStyle(rewardID: content.profile.equippedBannerID) != nil {
                        ProfileBannerView(rewardID: content.profile.equippedBannerID, height: 150)
                    } else if let url = content.profile.bannerURL {
                        RemoteImage(url: url).frame(height: 150).clipped()
                    } else {
                        Banner(seed: content.profile.handle.hashValue, height: 150)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                // The person's own Milo, standing at the edge of their banner.
                Button { showWardrobe = true } label: {
                    MiloAvatarView(state: .waving, size: 72)
                }
                .buttonStyle(.plain)
                .offset(x: -Spacing.sm, y: Spacing.xxl)
                .accessibilityLabel("Your Milo")
                .accessibilityHint("Opens Milo's wardrobe")
                .accessibilityIdentifier("profile.milo")
            }
            FramedAvatar(
                initials: content.profile.initials, url: content.profile.avatarURL, size: 84, frameID: content.profile.equippedFrameID
            )
            .offset(y: -Spacing.xl)
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, -Spacing.lg)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(content.profile.displayName).font(Typography.title).foregroundStyle(colors.textPrimary)
                Text("@\(content.profile.handle)").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                if let bio = content.profile.bio {
                    Text(bio).font(Typography.body).foregroundStyle(colors.textPrimary).padding(.top, Spacing.xs)
                }
                if let participation = content.profile.participation {
                    Chip(ParticipationScene.title(participation), systemImage: "leaf").padding(.top, Spacing.xs)
                }
            }
            .padding(.horizontal, Spacing.xs)
        }
    }

    /// Three plain figures in a row. No boxes, no charts.
    private func stats(_ content: ProfileViewModel.Content) -> some View {
        HStack(alignment: .top, spacing: 0) {
            stat("\(content.goalCount)", content.goalCount == 1 ? "active goal" : "active goals")
            stat("\(content.circleCount)", content.circleCount == 1 ? "circle" : "circles")
            stat("\(content.checkInCount)", content.checkInCount == 1 ? "check-in" : "check-ins")
        }
        .padding(.vertical, Spacing.md)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: Spacing.xxs) {
            Text(value).font(Typography.numeral).foregroundStyle(colors.textPrimary)
            Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func interests(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Into")
            FlowLayout(spacing: Spacing.xs) {
                ForEach(profile.interests) { Chip($0.displayName, systemImage: $0.symbolName) }
            }
        }
    }

    // MARK: Milo

    private func miloSection(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("My Milo")
            VStack(spacing: 0) {
                Button { showWardrobe = true } label: {
                    HStack(spacing: Spacing.md) {
                        MiloAvatarView(state: .happy, size: 56, animated: false)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Milo's wardrobe").font(Typography.headline).foregroundStyle(colors.textPrimary)
                            Text("Outfits, hats, colours and more. All free.").font(Typography.footnote)
                                .foregroundStyle(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.wardrobe")
                Divider().padding(.leading, Spacing.md)
                Button { showProfileRewards = true } label: {
                    HStack(spacing: Spacing.md) {
                        FramedAvatar(
                            initials: profile.initials, url: profile.avatarURL, size: Size.minimumTouchTarget,
                            frameID: profile.equippedFrameID
                        )
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            HStack(spacing: Spacing.xs) {
                                Text("Frames & banners").font(Typography.headline).foregroundStyle(colors.textPrimary)
                                if viewModel.newProfileRewards > 0 {
                                    Circle().fill(colors.accent).frame(width: Size.newDot, height: Size.newDot)
                                        .accessibilityLabel("Has new items")
                                }
                            }
                            Text("Try one on, then wear it. Earned, never bought.").font(Typography.footnote)
                                .foregroundStyle(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.rewards")
                Divider().padding(.leading, Spacing.md)
                Toggle(isOn: Binding(
                    get: { profile.sharesMilo },
                    set: { shows in Task { await viewModel.setShowsMilo(shows) } }
                )) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Show my Milo to others").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        Text(profile.sharesMilo
                            ? "People in your circles see your Milo in the pod."
                            : "Your circles see a plain count for you instead. You still see your own Milo.")
                            .font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                .tint(colors.accent)
                .padding(Spacing.md)
                .accessibilityIdentifier("profile.showMilo")
            }
            .background(colors.surfaceTinted, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
    }

    // MARK: Rows

    private func row(_ title: String, detail: String, symbol: String, tint: BadgeTint) -> some View {
        HStack(spacing: Spacing.md) {
            IconBadge(systemImage: symbol, tint: tint)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(detail).font(Typography.footnote).foregroundStyle(colors.textSecondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
    }

    private var journeyRow: some View {
        Button { showRecap = true } label: {
            row("My journey", detail: "A recap of what you've done, ready to keep or share.", symbol: "leaf.fill", tint: .butter)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.recap")
    }

    private var achievementsRow: some View {
        Button { showAchievements = true } label: {
            row("Achievements", detail: "Milestones you've earned, and what they unlock.", symbol: "flag.fill", tint: .sky)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.achievements")
    }

    private var archivedSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Archived goals", subtitle: "Tap to review or restore")
            ForEach(archived) { goal in
                NavigationLink(value: goal) {
                    HStack {
                        Image(systemName: goal.category.symbolName).foregroundStyle(colors.textTertiary)
                        Text(goal.title).font(Typography.body).foregroundStyle(colors.textSecondary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Settings")
            VStack(spacing: 0) {
                AnyView(settingsRowsTop)
                Divider().padding(.leading, Spacing.xxxl)
                AnyView(settingsRowsBottom)
            }
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
            Label("Goals are private until you choose to share one.", systemImage: "lock.shield")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    private var settingsRowsTop: some View {
        VStack(spacing: 0) {
            Button { showEditor = true } label: { SettingsRow(
                systemImage: "paintpalette",
                title: "Appearance & theme",
                detail: Theme.builtIn(id: viewModel.state.value?.profile.themeID).name
            ) }.buttonStyle(.plain)
            Divider().padding(.leading, Spacing.xxxl)
            Button { showTracking = true } label: {
                SettingsRow(systemImage: "heart.text.square", title: "Health & location access", detail: "Manage")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.tracking")
            Divider().padding(.leading, Spacing.xxxl)
            // The full log of everything recorded, and where entries are corrected or removed.
            // A goal's own history stays on its page.
            NavigationLink { ActivityLogView(dependencies: dependencies) } label: {
                SettingsRow(systemImage: "list.bullet.rectangle", title: "Activity & history", detail: "View and edit")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.activityLog")
            Divider().padding(.leading, Spacing.xxxl)
            // Optional and private. Existing meal records are kept; it's simply no longer on Today.
            NavigationLink { NutritionView(dependencies: dependencies) } label: {
                SettingsRow(systemImage: "fork.knife", title: "Meals & water", detail: "Optional")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.nutrition")
        }
    }

    private var settingsRowsBottom: some View {
        VStack(spacing: 0) {
            NavigationLink { FriendsView(dependencies: dependencies) } label: {
                SettingsRow(
                    systemImage: "person.2",
                    title: "Friends",
                    detail: dependencies.friends == nil ? "Needs an account" : "Find and manage"
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.friends")
            if let milo {
                Divider().padding(.leading, Spacing.xxxl)
                NavigationLink { MiloSettingsView(viewModel: milo) } label: {
                    SettingsRow(
                        systemImage: "bubble.left.and.text.bubble.right",
                        title: "Milo & AI",
                        detail: milo.offersAI ? (milo.aiSettings.externalProcessing ? "AI on" : "AI off") : "Conversations"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.miloSettings")
            }
            Divider().padding(.leading, Spacing.xxxl)
            NavigationLink { NotificationSettingsView(dependencies: dependencies) } label: {
                SettingsRow(systemImage: "bell", title: "Notifications", detail: "Choose what reaches you")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.notifications")
            Divider().padding(.leading, Spacing.xxxl)
            Menu {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppearancePreference.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                SettingsRow(
                    systemImage: "circle.lefthalf.filled",
                    title: "Appearance",
                    detail: (AppearancePreference(rawValue: appearance) ?? .default).title
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.appearance")
            Divider().padding(.leading, Spacing.xxxl)
            Button { replayTutorial() } label: {
                SettingsRow(systemImage: "sparkles", title: "Replay the tour", detail: "20 seconds")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.replayTutorial")
            if let feedback = dependencies.feedback, let diagnostics = dependencies.diagnostics {
                Divider().padding(.leading, Spacing.xxxl)
                NavigationLink {
                    FeedbackView(model: FeedbackViewModel(
                        service: feedback,
                        user: session?.phase.session?.userID,
                        context: diagnostics.deviceContext
                    ))
                } label: {
                    SettingsRow(systemImage: "envelope.open", title: "Send feedback", detail: "Beta")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.feedback")
            }
        }
    }

    private var accountActions: some View {
        VStack(spacing: Spacing.sm) {
            Button("Sign out") { Task { await session?.signOut() } }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("profile.signOut")
            Button("Delete account") { confirmDelete = true }
                .buttonStyle(.inIt(.destructive, fullWidth: true))
                .accessibilityIdentifier("profile.delete")
                .sheet(isPresented: $confirmDelete) {
                    AccountDeletionSheet(viewModel: AccountDeletionViewModel(
                        handle: viewModel.state.value?.profile.handle,
                        perform: { await session?.deleteAccount() ?? .ignored }
                    ))
                }
        }
    }

    private var developerSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Development", subtitle: "Only visible in development builds")
            Card(style: .soft) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    LabeledContent("Environment", value: viewModel.buildInfo.environmentName)
                    LabeledContent("Backend", value: viewModel.buildInfo.backendDescription)
                    LabeledContent("Version", value: "\(viewModel.buildInfo.version) (\(viewModel.buildInfo.build))")
                    if let auth = viewModel.state.value?.authState {
                        LabeledContent("Auth", value: ProfileViewModel.authDescription(auth))
                    }
                }
                .font(Typography.footnote)
                .foregroundStyle(colors.textSecondary)
            }
        }
    }
}

private struct SettingsRow: View {
    let systemImage: String
    let title: String
    let detail: String
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: systemImage).foregroundStyle(colors.accentStrong).frame(width: 24)
            Text(title).font(Typography.body).foregroundStyle(colors.textPrimary)
            Spacer()
            Text(detail).font(Typography.footnote).foregroundStyle(colors.textTertiary)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(colors.textTertiary)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .frame(minHeight: Size.minimumTouchTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

#if os(iOS)
    #Preview("Profile") {
        ProfileView(viewModel: ProfileViewModel(dependencies: .preview), dependencies: .preview).theme(.matcha)
    }
#endif
