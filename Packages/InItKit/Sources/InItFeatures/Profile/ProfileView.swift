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
    @State private var showSettings = false
    /// Replay the tour once Settings has closed (its anchors are on Profile and the tabs, not in Settings).
    @State private var replayAfterSettings = false
    @Environment(\.replayTutorial) private var replayTutorial
    @State private var archived: [Goal] = []
    @State private var showWardrobe = false
    @State private var showProfileRewards = false
    #if DEBUG
        @State private var showDeveloperTools = false
    #endif
    @State private var showAchievements = false
    @State private var showRecap = false
    @State private var clipCollection: ClipsFeedViewModel.Collection?
    @Environment(MiloLookModel.self) private var look: MiloLookModel?
    @Environment(\.colors) private var colors
    @State private var photoEditor: ProfilePhotoEditor

    public init(viewModel: ProfileViewModel, dependencies: AppDependencies, session: SessionController? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
        self.session = session
        // Tapping your own photo or banner changes it, saved at once through the session so every screen sees it.
        let service = ProfileMediaService(dependencies: dependencies, persistPicture: session.map { session in
            { @Sendable url, kind, owner in try await session.setPicture(url, kind: kind, for: owner) }
        })
        let owner = dependencies.currentUserID
        _photoEditor = State(initialValue: ProfilePhotoEditor(
            ownerID: owner,
            service: service,
            onStored: { kind, url in
                try await service.apply(url, kind: kind, to: owner)
                await viewModel.load()
            },
            onRemove: { kind in
                try await service.apply(nil, kind: kind, to: owner)
                await viewModel.load()
            }
        ))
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
                        // One control for both collections, not two buttons side by side.
                        Menu {
                            Button("Your clips", systemImage: "play.rectangle") { clipCollection = .published }
                            Button("Saved clips", systemImage: "bookmark") { clipCollection = .saved }
                        } label: {
                            Label("Clips", systemImage: "play.rectangle.on.rectangle")
                        }
                        .buttonStyle(.inIt(.secondary, fullWidth: true))
                        .accessibilityIdentifier("profile.clips")
                    }
                    achievementsRow
                    AchievementShowcaseStrip(dependencies: dependencies)
                    if !archived.isEmpty {
                        archivedSection
                    }
                    settings
                    if viewModel.buildInfo.showsDeveloperTools {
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
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                        .accessibilityIdentifier("profile.settings")
                }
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
            .navigationDestination(isPresented: $showSettings) {
                SettingsView(
                    viewModel: SettingsViewModel(
                        dependencies: dependencies,
                        hasSession: session != nil,
                        persist: session.map { session in
                            { @Sendable profile in try await session.updateProfile(profile) }
                        },
                        persistPicture: session.map { session in
                            { @Sendable url, kind, owner in try await session.setPicture(url, kind: kind, for: owner) }
                        }
                    ),
                    session: session,
                    onReplayTour: {
                        replayAfterSettings = true
                        showSettings = false
                    }
                )
                .onDisappear {
                    if replayAfterSettings {
                        replayAfterSettings = false
                        replayTutorial()
                    }
                    Task { await reload() }
                }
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
        .profilePhotoEditing(
            photoEditor,
            hasPicture: { kind in
                let profile = viewModel.state.value?.profile
                return (kind == .avatar ? profile?.avatarURL : profile?.bannerURL) != nil
            },
            bannerNote: viewModel.state.value?.profile.equippedBannerID == nil ? nil
                : "You're wearing an earned banner, so it shows instead of a photo. Take it off in Frames & banners to show your photo."
        )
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
                Button { photoEditor.begin(.banner) } label: {
                    Group {
                        if ProfileBannerStyle(rewardID: content.profile.equippedBannerID) != nil {
                            ProfileBannerView(rewardID: content.profile.equippedBannerID, height: 150)
                        } else if let url = content.profile.bannerURL {
                            RemoteImage(url: url, resolvesProfilePicture: true).frame(height: 150).clipped()
                        } else {
                            Banner(seed: Banner.seed(for: content.profile.handle), height: 150)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Profile banner")
                .accessibilityHint("Change or remove your banner")
                .accessibilityIdentifier("profile.banner")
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
            Button { photoEditor.begin(.avatar) } label: {
                FramedAvatar(
                    initials: content.profile.initials, url: content.profile.avatarURL, size: 84, frameID: content.profile.equippedFrameID
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile photo")
            .accessibilityHint("Change or remove your photo")
            .accessibilityIdentifier("profile.avatar")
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

    /// Friends and the way into Settings, where every preference now lives.
    private var settings: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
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
                Divider().padding(.leading, Spacing.xxxl)
                Button { showSettings = true } label: {
                    SettingsRow(systemImage: "gearshape", title: "Settings", detail: "Account, privacy, more")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.settingsRow")
            }
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
            Label("Goals are private until you choose to share one.", systemImage: "lock.shield")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    private var developerSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Development", subtitle: "Only in debug builds made on the Mac")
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
