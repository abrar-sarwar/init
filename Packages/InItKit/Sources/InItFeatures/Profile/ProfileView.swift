import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct ProfileView: View {
    @State private var viewModel: ProfileViewModel
    private let session: SessionController?
    private let dependencies: AppDependencies
    @State private var showEditor = false
    @State private var confirmDelete = false
    @State private var archived: [Goal] = []
    @State private var showWardrobe = false
    @State private var showTracking = false
    @State private var showAchievements = false
    @Environment(MiloLookModel.self) private var look: MiloLookModel?
    @Environment(\.colors) private var colors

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
                    }
                    miloSection
                    achievementsRow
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
            .largeTitleIfAvailable()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showEditor = true } label: { Image(systemName: "pencil.circle.fill").font(.title2) }
                        .accessibilityLabel("Edit profile")
                        .accessibilityIdentifier("profile.edit")
                }
            }
            .navigationDestination(for: Goal.self) { goal in
                GoalDetailView(goal: goal, dependencies: dependencies) { Task { await reload() } }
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
        .sheet(isPresented: $showTracking) {
            TrackingSettingsView(viewModel: TrackingSettingsViewModel(dependencies: dependencies))
        }
        .sheet(isPresented: $showWardrobe) {
            WardrobeView(viewModel: WardrobeViewModel(dependencies: dependencies, look: look ?? MiloLookModel(dependencies: dependencies)))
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

    private func header(_ content: ProfileViewModel.Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let url = content.profile.bannerURL {
                    RemoteImage(url: url).frame(height: 150).clipped()
                } else {
                    Banner(seed: content.profile.handle.hashValue, height: 150)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            HStack(alignment: .bottom) {
                Avatar(initials: content.profile.initials, url: content.profile.avatarURL, size: 84)
                    .offset(y: -Spacing.xl)
                Spacer()
                Button("Edit profile") { showEditor = true }.buttonStyle(.inItSecondary)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(content.profile.displayName).font(Typography.title2).foregroundStyle(colors.textPrimary)
                Text("@\(content.profile.handle)").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                if let bio = content.profile.bio {
                    Text(bio).font(Typography.body).foregroundStyle(colors.textPrimary).padding(.top, Spacing.xs)
                }
                if let participation = content.profile.participation {
                    Chip(participation.title, systemImage: "figure.walk").padding(.top, Spacing.xs)
                }
            }
            .padding(.horizontal, Spacing.xs)
        }
    }

    private func stats(_ content: ProfileViewModel.Content) -> some View {
        HStack(spacing: Spacing.md) {
            StatTile(value: "\(content.goalCount)", label: "Active goals")
            StatTile(value: "\(content.circleCount)", label: "Circles")
            StatTile(value: "\(content.checkInCount)", label: "Check-ins")
        }
    }

    private func interests(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Interests")
            FlowLayout(spacing: Spacing.xs) {
                ForEach(profile.interests) { Chip($0.displayName, systemImage: $0.symbolName) }
            }
        }
    }

    private var miloSection: some View {
        Button { showWardrobe = true } label: {
            Card(padding: Spacing.md, tinted: true) {
                HStack(spacing: Spacing.md) {
                    MiloAvatarView(state: .waving, size: 56)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Milo's wardrobe").font(Typography.headline).foregroundStyle(colors.textPrimary)
                        Text("Outfits, hats, colours and more. All free.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(colors.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.wardrobe")
    }

    private var achievementsRow: some View {
        Button { showAchievements = true } label: {
            Card(padding: Spacing.md) {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "medal.fill").font(.title2).foregroundStyle(colors.accentStrong).frame(width: 56)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Achievements").font(Typography.headline).foregroundStyle(colors.textPrimary)
                        Text("Milestones you've earned, and what they unlock.").font(Typography.footnote)
                            .foregroundStyle(colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(colors.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.achievements")
    }

    private var archivedSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Archived goals", subtitle: "Tap to review or restore")
            ForEach(archived) { goal in
                NavigationLink(value: goal) {
                    Card(padding: Spacing.md) {
                        HStack {
                            Image(systemName: goal.category.symbolName).foregroundStyle(colors.textTertiary)
                            Text(goal.title).font(Typography.body).foregroundStyle(colors.textSecondary)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(colors.textTertiary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Settings")
            Card(padding: 0) {
                VStack(spacing: 0) {
                    Button { showEditor = true } label: { SettingsRow(
                        systemImage: "paintpalette",
                        title: "Appearance & theme",
                        detail: Theme.builtIn(id: viewModel.state.value?.profile.themeID).name
                    ) }.buttonStyle(.plain)
                    Divider().padding(.leading, Spacing.xxxl)
                    SettingsRow(systemImage: "lock.shield", title: "Privacy", detail: "Goals private by default")
                    Divider().padding(.leading, Spacing.xxxl)
                    SettingsRow(systemImage: "bell", title: "Notifications", detail: "Off")
                    Divider().padding(.leading, Spacing.xxxl)
                    Button { showTracking = true } label: {
                        SettingsRow(systemImage: "heart.text.square", title: "Health & location access", detail: "Manage")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("profile.tracking")
                }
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
                .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete everything", role: .destructive) { Task { await session?.deleteAccount() } }
                } message: {
                    Text("Your goals, check-ins and profile on this device are removed. This can't be undone.")
                }
        }
    }

    private var developerSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Development", subtitle: "Only visible in development builds")
            Card(tinted: true) {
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

private struct StatTile: View {
    let value: String
    let label: String
    @Environment(\.colors) private var colors

    var body: some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(value).font(Typography.numeral).foregroundStyle(colors.textPrimary)
                Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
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
