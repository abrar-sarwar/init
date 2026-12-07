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
    @State private var showArchived = false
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
                    }
                    AchievementShowcaseStrip(dependencies: dependencies)
                    if let profile = viewModel.state.value?.profile {
                        places(profile)
                    }
                    Label("Goals are private until you choose to share one.", systemImage: "lock.shield")
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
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
                if !content.profile.interests.isEmpty {
                    Text("Into " + content.profile.interests.map(\.displayName).formatted(.list(type: .and)))
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary).padding(.top, Spacing.xs)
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
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: Spacing.xxs) {
            Text(value).font(Typography.numeral).foregroundStyle(colors.textPrimary)
            Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Places to go

    /// Everything else about you, as one plain list: one line each, no descriptions.
    private func places(_ profile: UserProfile) -> some View {
        VStack(spacing: 0) {
            NavigationLink { FriendsView(dependencies: dependencies) } label: {
                PlaceRow(systemImage: "person.2", title: "Friends", detail: dependencies.friends == nil ? "Needs an account" : nil)
            }
            .accessibilityIdentifier("profile.friends")
            divider
            Button { showRecap = true } label: { PlaceRow(systemImage: "leaf", title: "My journey") }
                .accessibilityIdentifier("profile.recap")
            divider
            Button { showAchievements = true } label: { PlaceRow(systemImage: "flag", title: "Achievements") }
                .accessibilityIdentifier("profile.achievements")
            divider
            Button { showWardrobe = true } label: { PlaceRow(systemImage: "tshirt", title: "Milo's wardrobe") }
                .accessibilityIdentifier("profile.wardrobe")
            divider
            Button { showProfileRewards = true } label: {
                PlaceRow(systemImage: "person.crop.square", title: "Frames & banners", isNew: viewModel.newProfileRewards > 0)
            }
            .accessibilityIdentifier("profile.rewards")
            if dependencies.videos != nil {
                divider
                // One row for both collections.
                Menu {
                    Button("Your clips", systemImage: "play.rectangle") { clipCollection = .published }
                    Button("Saved clips", systemImage: "bookmark") { clipCollection = .saved }
                } label: {
                    PlaceRow(systemImage: "play.rectangle.on.rectangle", title: "Clips")
                }
                .accessibilityIdentifier("profile.clips")
            }
            if !archived.isEmpty {
                divider
                Button { withAnimation { showArchived.toggle() } } label: {
                    PlaceRow(systemImage: "archivebox", title: "Archived goals", detail: "\(archived.count)", isExpanded: showArchived)
                }
                .accessibilityIdentifier("profile.archived")
                if showArchived {
                    ForEach(archived) { goal in
                        NavigationLink(value: goal) { PlaceRow(systemImage: goal.category.symbolName, title: goal.title) }
                            .padding(.leading, Spacing.xl)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        Divider().padding(.leading, Spacing.xxl)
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

private struct PlaceRow: View {
    let systemImage: String
    let title: String
    var detail: String?
    var isNew = false
    /// Set for a row that opens in place instead of going somewhere.
    var isExpanded: Bool?
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: systemImage).foregroundStyle(colors.accentStrong).frame(width: Spacing.xl)
            Text(title).font(Typography.body).foregroundStyle(colors.textPrimary).multilineTextAlignment(.leading)
            if isNew {
                Circle().fill(colors.accent).frame(width: Size.newDot, height: Size.newDot)
                    .accessibilityLabel("Has new items")
            }
            Spacer()
            if let detail {
                Text(detail).font(Typography.footnote).foregroundStyle(colors.textTertiary)
            }
            Image(systemName: isExpanded.map { $0 ? "chevron.up" : "chevron.down" } ?? "chevron.right")
                .font(Typography.footnote).foregroundStyle(colors.textTertiary)
        }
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
