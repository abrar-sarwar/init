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
    public var emoji = "🌱"
    public var limitText = ""
    public var leaderboardEnabled = false
    public var leaderboardAllowed: Bool {
        !categories.contains(where: \.isSensitiveByDefault)
    }

    public private(set) var avatarURL: URL?
    public private(set) var bannerURL: URL?
    public private(set) var errorMessage: String?
    public private(set) var isSaving = false
    public let isEditing: Bool
    private let existing: InItCore.Circle?
    private let dependencies: AppDependencies

    public static let emojiOptions = ["🌱", "🔥", "📚", "🏃", "🎸", "💻", "🎨", "🧘", "⚽️", "💰", "✍️", "🌙", "🧠", "🚀", "☕️", "🏔️"]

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
            emoji = circle.emoji ?? "🌱"
            limitText = circle.memberLimit.map(String.init) ?? ""
            leaderboardEnabled = circle.leaderboardEnabled ?? false
            avatarURL = circle.avatarURL
            bannerURL = circle.bannerURL
        }
    }

    public func setImage(data: Data, kind: MediaKind) async {
        do {
            let url = try await dependencies.media.store(data, kind: kind, fileExtension: "jpg", ownerID: dependencies.currentUserID)
            if kind == .circleAvatar {
                avatarURL = url
            } else {
                bannerURL = url
            }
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
        circle.emoji = emoji
        circle.memberLimit = limit
        circle.leaderboardEnabled = leaderboardEnabled && leaderboardAllowed
        circle.avatarURL = avatarURL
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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.miloStyle) private var miloStyle
    #if canImport(PhotosUI)
        @State private var bannerItem: PhotosPickerItem?
    #endif

    public init(viewModel: CircleEditorViewModel, onSaved: @escaping (InItCore.Circle) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onSaved = onSaved
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    preview
                    section("Identity") {
                        InItTextField("Circle name", text: $viewModel.name, systemImage: "person.3").accessibilityIdentifier("circle.name")
                        InItTextField("Tagline", text: $viewModel.tagline, systemImage: "quote.bubble")
                        InItTextField("About (optional)", text: $viewModel.about, systemImage: "text.alignleft")
                        emojiPicker
                    }
                    section("Look") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.md) {
                                ForEach(Theme.builtIn) { theme in
                                    ThemeSwatch(theme: theme, isSelected: viewModel.themeID == theme.id) { viewModel.themeID = theme.id }
                                }
                            }.padding(.horizontal, 1)
                        }
                        bannerPicker
                    }
                    section("Pod") {
                        podPicker
                    }
                    section("Who can join") {
                        ForEach(CircleVisibility.allCases, id: \.self) { option in
                            Button { viewModel.visibility = option } label: {
                                Card(padding: Spacing.md, tinted: viewModel.visibility == option) {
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
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("circle.visibility.\(option.rawValue)")
                        }
                        InItTextField("Member limit (optional)", text: $viewModel.limitText, systemImage: "person.2").numberPad()
                    }
                    section("Focus") {
                        FlowLayout(spacing: Spacing.sm) {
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
                    }
                    section("Friendly leaderboard") {
                        Toggle(isOn: Binding(
                            get: { viewModel.leaderboardEnabled && viewModel.leaderboardAllowed },
                            set: { viewModel.leaderboardEnabled = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text("Rank by consistency").font(Typography.bodyEmphasis)
                                Text(viewModel
                                    .leaderboardAllowed ? "Off by default. Ranks how consistently members hit their own targets." :
                                    "Not available for circles about money, recovery, habits, wellness or sleep. Those stay supportive, never competitive.")
                                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
                            }
                        }
                        .tint(colors.accentStrong)
                        .disabled(!viewModel.leaderboardAllowed)
                        .accessibilityIdentifier("circle.leaderboardToggle")
                    }
                    section("Rules (optional)") {
                        InItTextField("Be kind. Show up. No shaming.", text: $viewModel.rules, systemImage: "list.bullet")
                    }
                    if let message = viewModel.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                    Button {
                        Task {
                            if let circle = await viewModel.save() {
                                onSaved(circle)
                                dismiss()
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
        }
        .theme(Theme.builtIn(id: viewModel.themeID))
    }

    private var preview: some View {
        CircleHeader(
            name: viewModel.name.isEmpty ? "Your circle" : viewModel.name,
            tagline: viewModel.tagline,
            emoji: viewModel.emoji,
            avatarURL: viewModel.avatarURL,
            bannerURL: viewModel.bannerURL,
            seed: viewModel.name.hashValue
        )
    }

    private var emojiPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(CircleEditorViewModel.emojiOptions, id: \.self) { e in
                    Button { viewModel.emoji = e } label: {
                        Text(e).font(.title2).frame(width: 44, height: 44)
                            .background(viewModel.emoji == e ? colors.accentSoft : colors.surface, in: Circle())
                            .overlay(Circle().strokeBorder(
                                viewModel.emoji == e ? colors.accentStrong : colors.border,
                                lineWidth: viewModel.emoji == e ? 2 : 1
                            ))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Emoji \(e)")
                }
            }.padding(.horizontal, 1)
        }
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
                    ForEach(MiloStyle.Decoration.allCases) { decoration in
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
                        await viewModel.setImage(data: jpeg, kind: .circleBanner)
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

/// Banner + emoji/avatar + name block shared by the editor preview and the detail screen.
struct CircleHeader: View {
    let name: String
    let tagline: String
    let emoji: String?
    let avatarURL: URL?
    let bannerURL: URL?
    let seed: Int
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let bannerURL {
                    RemoteImage(url: bannerURL).frame(height: 140).clipped()
                } else {
                    Banner(seed: seed, height: 140)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            HStack(alignment: .bottom, spacing: Spacing.md) {
                ZStack {
                    if let avatarURL {
                        RemoteImage(url: avatarURL).frame(width: 64, height: 64).clipShape(Circle())
                    } else {
                        Circle().fill(colors.surface).frame(width: 64, height: 64)
                        Text(emoji ?? "🌱").font(.system(size: 30))
                    }
                }
                .overlay(Circle().strokeBorder(colors.surface, lineWidth: 3))
                .offset(y: -Spacing.lg)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(name).font(Typography.title2).foregroundStyle(colors.textPrimary)
                    if !tagline.isEmpty {
                        Text(tagline).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    }
                }
                .padding(.bottom, Spacing.xs)
            }
            .padding(.horizontal, Spacing.md)
        }
    }
}
