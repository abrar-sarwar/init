import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

@MainActor
@Observable
public final class CircleEditorViewModel {
    public var name = ""
    public var tagline = ""
    public var about = ""
    public var rules = ""
    public var visibility: CircleVisibility = .private
    public var categories: Set<GoalCategory> = []
    public var themeID: String = Theme.matcha.id
    /// The pod's colour. `nil` follows the theme.
    public var podStyleID: String?
    /// A seasonal decoration around the pod. `nil` draws none.
    public var podDecorationID: String?
    public var identity: CircleIdentity = .default
    /// Set once a circle has been created, to show the celebration.
    public private(set) var createdCircle: InItCore.Circle?
    public var limitText = ""
    public var leaderboardEnabled = false
    public var leaderboardAllowed: Bool {
        !categories.contains(where: \.isSensitiveByDefault)
    }

    public private(set) var bannerURL: URL?
    public private(set) var errorMessage: String?
    public private(set) var isSaving = false
    public let isEditing: Bool
    private let existing: InItCore.Circle?
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies, circle: InItCore.Circle? = nil) {
        self.dependencies = dependencies
        existing = circle
        isEditing = circle != nil
        if let circle {
            name = circle.name
            tagline = circle.tagline ?? ""
            about = circle.about ?? ""
            rules = circle.rules ?? ""
            visibility = circle.visibility
            categories = Set(circle.focusCategories)
            themeID = circle.themeID ?? Theme.matcha.id
            podStyleID = circle.podStyleID
            podDecorationID = circle.podDecorationID
            identity = circle.resolvedIdentity
            limitText = circle.memberLimit.map(String.init) ?? ""
            leaderboardEnabled = circle.leaderboardEnabled ?? false
            bannerURL = circle.bannerURL
        }
    }

    /// Whether this person may change the circle's identity. New circles: always (they own it).
    public private(set) var canEditIdentity = true
    /// Decorations this circle earned (`"fireflies"`), read from its achievements. The others of that kind are not offered.
    public private(set) var ownedDecorationIDs: Set<String> = []

    /// What the pod may wear: everything free, plus what the circle earned (and what it already wears).
    public var availableDecorations: [MiloStyle.Decoration] {
        MiloStyle.Decoration.allCases.filter {
            !CircleAchievementCatalog.earnedDecorationIDs.contains($0.rawValue) || ownedDecorationIDs.contains($0.rawValue)
                || $0.rawValue == existing?.podDecorationID
        }
    }

    public func refreshPermissions() async {
        guard let existing, let manager = dependencies.circleManager else { return }
        if let state = try? await dependencies.circleAchievements.states(viewer: dependencies.currentUserID, circleID: existing.id).first {
            ownedDecorationIDs = Set(state.ownedRewardIDs.map { String($0.drop(while: { $0 != ":" }).dropFirst()) })
        }
        if case let .member(role) = await manager.membership(of: dependencies.currentUserID, in: existing.id) {
            canEditIdentity = role == .owner || role == .admin
        } else {
            canEditIdentity = false
        }
    }

    public func makeIdentityEditor() -> CircleIdentityEditorViewModel {
        CircleIdentityEditorViewModel(
            identity: identity,
            circleName: name.trimmingCharacters(in: .whitespacesAndNewlines),
            circleID: existing?.id,
            media: dependencies.media,
            ownerID: dependencies.currentUserID
        )
    }

    public func setBanner(data: Data) async {
        do {
            bannerURL = try await dependencies.media.store(
                data,
                kind: .circleBanner,
                fileExtension: "jpg",
                ownerID: dependencies.currentUserID
            )
        } catch {
            errorMessage = (error as? MediaError)?.errorDescription ?? "Couldn't save the image."
        }
    }

    public func save() async -> InItCore.Circle? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2 ... 40).contains(trimmed.count) else { errorMessage = "Name your circle (2–40 characters)."
            return nil
        }
        var limit: Int?
        if !limitText.isEmpty {
            guard let n = Int(limitText), n >= 2 else { errorMessage = "Member limit must be at least 2."
                return nil
            }
            limit = n
        }
        guard let manager = dependencies.circleManager else { errorMessage = "Circles can't be created right now."
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        var circle = existing ?? InItCore.Circle(name: trimmed, ownerID: dependencies.currentUserID)
        circle.name = trimmed
        circle.tagline = tagline.isEmpty ? nil : tagline
        circle.about = about.isEmpty ? nil : about
        circle.rules = rules.isEmpty ? nil : rules
        circle.visibility = visibility
        circle.focusCategories = Array(categories)
        circle.themeID = themeID
        circle.podStyleID = podStyleID
        circle.podDecorationID = podDecorationID
        circle.identity = identity
        circle.avatarURL = identity.kind == .image ? identity.imageURL : nil
        circle.memberLimit = limit
        circle.leaderboardEnabled = leaderboardEnabled && leaderboardAllowed
        circle.bannerURL = bannerURL
        do {
            if isEditing {
                try await manager.update(circle, by: dependencies.currentUserID)
            } else {
                try await manager.create(
                    circle,
                    ownerID: dependencies.currentUserID
                )
            }
            // A replaced or removed picture's file is no longer needed.
            if let old = existing?.resolvedIdentity.imageURL, old != identity.imageURL {
                await dependencies.media.delete(old)
            }
            if !isEditing {
                createdCircle = circle
            }
            return circle
        } catch let error as CircleError {
            errorMessage = error.errorDescription
            return nil
        } catch {
            errorMessage = "Couldn't save the circle."
            return nil
        }
    }
}

@MainActor
public struct CircleEditorView: View {
    @State private var viewModel: CircleEditorViewModel
    private let onSaved: (InItCore.Circle) -> Void
    private let onEnter: ((InItCore.Circle) -> Void)?
    private let dependencies: AppDependencies?
    @State private var showIdentityEditor = false
    @State private var showCelebration = false
    @State private var showMore: Bool
    @State private var inviteCode: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.miloStyle) private var miloStyle
    #if canImport(PhotosUI)
        @State private var bannerItem: PhotosPickerItem?
    #endif

    /// - Parameters:
    ///   - onEnter: called from the creation celebration's "Enter the circle".
    public init(
        viewModel: CircleEditorViewModel,
        dependencies: AppDependencies? = nil,
        onSaved: @escaping (InItCore.Circle) -> Void,
        onEnter: ((InItCore.Circle) -> Void)? = nil
    ) {
        _viewModel = State(initialValue: viewModel)
        _showMore = State(initialValue: viewModel.isEditing)
        self.dependencies = dependencies
        self.onSaved = onSaved
        self.onEnter = onEnter
    }

    public var body: some View {
        NavigationStack {
            if let created = viewModel.createdCircle, showCelebration {
                CircleCreatedCelebrationView(
                    circle: created,
                    inviteCode: inviteCode,
                    onEnter: {
                        onEnter?(created)
                        dismiss()
                    },
                    onClose: { dismiss() }
                )
                .task {
                    inviteCode = await dependencies?.circleManager?.inviteCode(for: created.id, requestedBy: created.ownerID)
                }
            } else {
                form
            }
        }
        .theme(Theme.builtIn(id: viewModel.themeID))
        .task { await viewModel.refreshPermissions() }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                identityHeader
                VStack(spacing: Spacing.sm) {
                    InItTextField("Circle name", text: $viewModel.name, systemImage: "person.3").accessibilityIdentifier("circle.name")
                    InItTextField("Description (optional)", text: $viewModel.tagline, systemImage: "text.alignleft")
                        .accessibilityIdentifier("circle.description")
                }
                section("Interests (optional)") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.sm) {
                            ForEach(GoalCategory.interestOptions) { category in
                                SelectableChip(
                                    category.displayName,
                                    systemImage: category.symbolName,
                                    isSelected: viewModel.categories.contains(category)
                                ) {
                                    if viewModel.categories.contains(category) {
                                        viewModel.categories.remove(category)
                                    } else {
                                        viewModel.categories.insert(category)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 1)
                    }
                }
                section("Who can join") {
                    VStack(spacing: Spacing.xs) {
                        ForEach(CircleVisibility.allCases, id: \.self) { option in
                            visibilityRow(option)
                        }
                        if viewModel.visibility == .private {
                            privateHint
                        }
                    }
                }
                DisclosureGroup(isExpanded: $showMore) {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        section("About") {
                            InItTextField("About (optional)", text: $viewModel.about, systemImage: "text.alignleft")
                        }
                        section("Member limit") {
                            InItTextField("Member limit (optional)", text: $viewModel.limitText, systemImage: "person.2").numberPad()
                        }
                        section("Look") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Spacing.md) {
                                    ForEach(Theme.builtIn) { theme in
                                        ThemeSwatch(theme: theme, isSelected: viewModel.themeID == theme.id) { viewModel.themeID = theme.id
                                        }
                                    }
                                }.padding(.horizontal, 1)
                            }
                            bannerPicker
                        }
                        section("Pod") { podPicker }
                        section("Friendly leaderboard") { leaderboard }
                        section("Rules (optional)") {
                            InItTextField("Be kind. Show up. No shaming.", text: $viewModel.rules, systemImage: "list.bullet")
                        }
                    }
                    .padding(.top, Spacing.md)
                } label: {
                    Text("More options").font(Typography.headline).foregroundStyle(colors.textPrimary)
                }
                .tint(colors.textSecondary)
                .accessibilityIdentifier("circle.moreOptions")
                if let message = viewModel.errorMessage {
                    NoticeBanner(message, kind: .error)
                }
                Button {
                    Task {
                        if let circle = await viewModel.save() {
                            onSaved(circle)
                            if viewModel.isEditing {
                                dismiss()
                            } else {
                                showCelebration = true
                            }
                        }
                    }
                } label: {
                    HStack {
                        if viewModel.isSaving {
                            ProgressView().tint(colors.textOnAccent)
                        }
                        Text(viewModel.isEditing ? "Save changes" : "Create circle")
                    }
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("circle.save")
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(colors.background)
        .navigationTitle(viewModel.isEditing ? "Edit circle" : "New circle")
        .inlineTitle()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .sheet(isPresented: $showIdentityEditor) {
            CircleIdentityEditorView(viewModel: viewModel.makeIdentityEditor()) { viewModel.identity = $0 }
        }
    }

    /// The circle's picture, large, with the way to change it. Tapping opens the identity editor.
    private var identityHeader: some View {
        VStack(spacing: Spacing.sm) {
            Button { showIdentityEditor = true } label: {
                CircleAvatar(identity: viewModel.identity, name: viewModel.name, size: .hero)
                    .overlay(alignment: .bottomTrailing) {
                        if viewModel.canEditIdentity {
                            Image(systemName: "pencil")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(colors.textOnAccent)
                                .frame(width: 30, height: 30)
                                .background(colors.accentStrong, in: Circle())
                                .overlay(Circle().strokeBorder(colors.background, lineWidth: 3))
                        }
                    }
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canEditIdentity)
            .accessibilityLabel("Circle picture")
            .accessibilityHint(viewModel.canEditIdentity ? "Opens the picture editor" : "Only owners and admins can change it")
            .accessibilityIdentifier("circle.identity.open")
            Text(viewModel.canEditIdentity ? "Change picture" : "Only owners and admins can change the picture")
                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.sm)
    }

    /// A private circle has no invite code, and friends can't join it by themselves. Said once, plainly, with the one tap
    /// that fixes it, so nobody finishes creating a circle and then looks for a code that doesn't exist.
    private var privateHint: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("A private circle has no invite code, so friends can't join it. Want to invite friends?")
                .font(Typography.caption)
                .foregroundStyle(colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { viewModel.visibility = .inviteOnly } label: { Label("Use an invite code", systemImage: "link") }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("circle.visibility.useInviteCode")
        }
        .padding(.top, Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("circle.privateHint")
    }

    private func visibilityRow(_ option: CircleVisibility) -> some View {
        Button { viewModel.visibility = option } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: option.symbol).foregroundStyle(colors.accentStrong).frame(width: 24)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(option.displayName).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text(option.detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                Spacer()
                Image(systemName: viewModel.visibility == option ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(colors.accentStrong)
            }
            .padding(.horizontal, Spacing.md).padding(.vertical, Spacing.sm)
            .background(
                viewModel.visibility == option ? colors.accentSoft : colors.surface,
                in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(viewModel.visibility == option ? [.isSelected] : [])
        .accessibilityIdentifier("circle.visibility.\(option.rawValue)")
    }

    private var leaderboard: some View {
        Toggle(isOn: Binding(
            get: { viewModel.leaderboardEnabled && viewModel.leaderboardAllowed },
            set: { viewModel.leaderboardEnabled = $0 }
        )) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Rank by consistency").font(Typography.bodyEmphasis)
                Text(viewModel.leaderboardAllowed
                    ? "Off by default. Ranks how consistently members hit their own targets."
                    :
                    "Not available for circles about money, recovery, habits, wellness or sleep. Those stay supportive, never competitive.")
                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
        }
        .tint(colors.accentStrong)
        .disabled(!viewModel.leaderboardAllowed)
        .accessibilityIdentifier("circle.leaderboardToggle")
    }

    /// The pod's colour and seasonal decoration. Only the pod changes: every member keeps their own Milo.
    private var podPicker: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            PodView(
                members: [PodMember(id: "you", name: "You", style: miloStyle, isViewer: true)],
                style: PodStyle.resolve(id: viewModel.podStyleID, themeID: viewModel.themeID),
                animated: false,
                width: 220,
                decorationID: viewModel.podDecorationID
            )
            .frame(maxWidth: .infinity)
            .padding(.top, Spacing.xl)
            .accessibilityLabel("Pod preview with your Milo")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    SelectableChip("Match theme", isSelected: viewModel.podStyleID == nil) { viewModel.podStyleID = nil }
                        .accessibilityIdentifier("circle.pod.theme")
                    ForEach(PodStyle.all) { style in
                        Button { viewModel.podStyleID = style.id } label: {
                            HStack(spacing: Spacing.xs) {
                                Circle().fill(style.front.color).frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(style.back.color, lineWidth: 3))
                                Text(style.name).font(Typography.bodyEmphasis)
                            }
                            .padding(.horizontal, Spacing.md)
                            .frame(minHeight: 40)
                            .foregroundStyle(viewModel.podStyleID == style.id ? colors.textOnSelected : colors.textPrimary)
                            .background(viewModel.podStyleID == style.id ? colors.selected : colors.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(
                                viewModel.podStyleID == style.id ? Color.clear : colors.border,
                                lineWidth: Size.hairline
                            ))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(viewModel.podStyleID == style.id ? [.isSelected] : [])
                        .accessibilityIdentifier("circle.pod.\(style.id)")
                    }
                }
                .padding(.horizontal, 1)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(viewModel.availableDecorations) { decoration in
                        let id: String? = decoration == .none ? nil : decoration.rawValue
                        SelectableChip(
                            decoration == .none ? "No decoration" : decoration.rawValue.capitalized,
                            isSelected: viewModel.podDecorationID == id
                        ) {
                            viewModel.podDecorationID = id
                        }
                        .accessibilityIdentifier("circle.pod.decoration.\(decoration.rawValue)")
                    }
                }
                .padding(.horizontal, 1)
            }
            Text(
                "This only changes the pod. Everyone in the circle keeps their own Milo, exactly as they made it. Free, like everything here."
            )
            .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    private var bannerPicker: some View {
        #if canImport(PhotosUI)
            PhotosPicker(selection: $bannerItem, matching: .images) {
                Label(viewModel.bannerURL == nil ? "Add a banner photo" : "Change banner photo", systemImage: "photo")
            }
            .buttonStyle(.inItTertiary)
            .onChange(of: bannerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let jpeg = ImageDownscaler.jpegData(
                        from: data,
                        maxDimension: 1600
                    ) {
                        await viewModel.setBanner(data: jpeg)
                    }
                }
            }
        #else
            EmptyView()
        #endif
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            content()
        }
    }
}
