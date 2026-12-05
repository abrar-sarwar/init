import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
@Observable
public final class ProfileEditorViewModel {
    public var displayName: String
    public var handle: String
    public var bio: String
    public var themeID: String
    public var interests: Set<GoalCategory>
    public private(set) var avatarURL: URL?
    public private(set) var bannerURL: URL?
    public private(set) var handleAvailable = true
    public private(set) var errorMessage: String?
    public private(set) var isSaving = false
    private var original: UserProfile
    private let dependencies: AppDependencies
    /// Pictures stored while this editor is open that are not on the saved profile yet. Removed again on cancel.
    private var unsaved: Set<URL> = []

    public init(profile: UserProfile, dependencies: AppDependencies) {
        original = profile
        self.dependencies = dependencies
        displayName = profile.displayName
        handle = profile.handle
        bio = profile.bio ?? ""
        themeID = profile.themeID ?? Theme.matcha.id
        interests = Set(profile.interests)
        avatarURL = profile.avatarURL
        bannerURL = profile.bannerURL
    }

    public var bioRemaining: Int {
        160 - bio.count
    }

    public func checkHandle() async {
        guard UserProfile.isValidHandle(handle) else { handleAvailable = false
            return
        }
        handleAvailable = await (try? dependencies.profiles.isHandleAvailable(handle, excluding: original.id)) ?? false
    }

    /// Only the signed-in person's own profile can be edited.
    public var canEdit: Bool {
        original.id == dependencies.currentUserID
    }

    /// The photo and banner flow (choose, take, crop, remove). Changes land here and are saved with the rest.
    public var photoEditor: ProfilePhotoEditor {
        if let editor = madePhotoEditor {
            return editor
        }
        let editor = ProfilePhotoEditor(
            ownerID: original.id,
            service: ProfileMediaService(dependencies: dependencies),
            onStored: { [weak self] kind, url in
                guard let self else { throw ProfileMediaService.Failure.saveFailed }
                try stage(url, kind: kind)
            },
            onRemove: { [weak self] kind in self?.removeImage(kind: kind) }
        )
        madePhotoEditor = editor
        return editor
    }

    @ObservationIgnored private var madePhotoEditor: ProfilePhotoEditor?

    public func setImage(data: Data, kind: MediaKind) async {
        await photoEditor.storePrepared(data, kind: kind)
        if let message = photoEditor.errorMessage {
            errorMessage = message
        }
    }

    /// A newly stored picture, shown here until the profile is saved.
    public func stage(_ url: URL, kind: MediaKind) throws {
        guard canEdit else { throw ProfileMediaService.Failure.notOwner }
        let replaced = kind == .avatar ? avatarURL : bannerURL
        if let replaced, unsaved.contains(replaced) {
            unsaved.remove(replaced)
            let media = dependencies.media
            Task { await media.delete(replaced) }
        }
        unsaved.insert(url)
        if kind == .avatar {
            avatarURL = url
        } else {
            bannerURL = url
        }
    }

    public func removeImage(kind: MediaKind) {
        guard canEdit else { return }
        if kind == .avatar {
            avatarURL = nil
        } else {
            bannerURL = nil
        }
    }

    public var hasUnsavedPictures: Bool {
        !unsaved.isEmpty
    }

    /// A picture picked in this edit, uploaded when profile media is on the server; any other URL as it is.
    private func publishStaged(
        _ url: URL?,
        kind: MediaKind,
        service: ProfileMediaService,
        into published: inout [URL]
    ) async throws -> URL? {
        guard let url, unsaved.contains(url) else { return url }
        let saved = try await service.publish(url, kind: kind, owner: original.id)
        if let saved, saved != url {
            published.append(saved)
        }
        return saved
    }

    /// Cancel: pictures stored for this edit and never saved are removed again.
    public func discardUnsaved() async {
        let leftovers = unsaved
        unsaved = []
        for url in leftovers {
            await dependencies.media.delete(url)
        }
    }

    public func save() async -> UserProfile? {
        guard canEdit else { errorMessage = ProfileMediaService.Failure.notOwner.errorDescription
            return nil
        }
        let name = displayName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { errorMessage = "Your name can't be empty."
            return nil
        }
        guard UserProfile.isValidHandle(handle), handleAvailable else { errorMessage = "Pick an available username (3–20 letters, numbers, _ or .)."
            return nil
        }
        guard bio.count <= 160 else { errorMessage = "Keep your bio under 160 characters."
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        // Edit the latest stored profile, not the copy this screen opened with: fields this editor
        // doesn't own (Milo's look) may have changed since.
        var profile = await (try? dependencies.profiles.profile(for: original.id)) ?? original
        profile.displayName = name
        profile.handle = handle
        profile.bio = bio.isEmpty ? nil : bio
        profile.themeID = themeID
        profile.interests = Array(interests)
        // With profile media on the server, new pictures are uploaded first and the profile saves their https URLs;
        // the files on this device stay as the owner's cached copies. A failed upload changes nothing.
        let service = ProfileMediaService(dependencies: dependencies)
        let owner = original.id
        var published: [URL] = []
        let newAvatar: URL?
        let newBanner: URL?
        do {
            newAvatar = try await publishStaged(avatarURL, kind: .avatar, service: service, into: &published)
            newBanner = try await publishStaged(bannerURL, kind: .banner, service: service, into: &published)
        } catch {
            for url in published {
                await service.unpublish(url, owner: owner)
            }
            errorMessage = ProfilePhotoEditor.message(for: error)
            return nil
        }
        let replaced = [profile.avatarURL, profile.bannerURL].compactMap(\.self).filter { $0 != newAvatar && $0 != newBanner }
        let changedAvatar = profile.avatarURL != newAvatar
        let changedBanner = profile.bannerURL != newBanner
        profile.avatarURL = newAvatar
        profile.bannerURL = newBanner
        do {
            try await dependencies.profiles.update(profile)
            // Each changed picture is written on its own (a whole-profile save on the server leaves pictures alone).
            if changedAvatar {
                try await dependencies.profiles.setPicture(newAvatar, kind: .avatar, for: owner)
            }
            if changedBanner {
                try await dependencies.profiles.setPicture(newBanner, kind: .banner, for: owner)
            }
            original = profile
            // The pictures this save replaced, and any picked during this edit and then removed or replaced, are no
            // longer used anywhere.
            let kept = Set([avatarURL, bannerURL, newAvatar, newBanner].compactMap(\.self))
            let unused = Set(replaced).union(unsaved).subtracting(kept)
            unsaved = []
            for url in unused {
                await service.removePicture(url, owner: owner)
            }
            NotificationEventBridge.shared.confirm(MicroFeedback("Profile saved.", symbolName: "checkmark", tone: .saved))
            return profile
        } catch {
            // Take back uploads the profile does not point to (an answer lost after a write that landed keeps its picture).
            let current = try? await dependencies.profiles.profile(for: owner)
            for url in published where url != current?.avatarURL && url != current?.bannerURL {
                await service.unpublish(url, owner: owner)
            }
            errorMessage = "Couldn't save your profile."
            return nil
        }
    }
}

@MainActor
public struct ProfileEditorView: View {
    @State private var viewModel: ProfileEditorViewModel
    private let onSaved: (UserProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: ProfileEditorViewModel, onSaved: @escaping (UserProfile) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onSaved = onSaved
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    media
                    section("About you") {
                        InItTextField(
                            "Display name",
                            text: $viewModel.displayName,
                            systemImage: "person",
                            identifier: "profile.displayName"
                        )
                        InItTextField("Username", text: $viewModel.handle, systemImage: "at").plainTextField()
                            .onChange(of: viewModel.handle) { _, new in
                                viewModel.handle = new.lowercased().filter { "abcdefghijklmnopqrstuvwxyz0123456789_.".contains($0) }
                                Task { await viewModel.checkHandle() }
                            }
                        if !viewModel.handleAvailable {
                            Text("That username isn't available.").font(Typography.caption).foregroundStyle(colors.danger)
                        }
                        InItTextField("Bio", text: $viewModel.bio, systemImage: "text.quote", identifier: "profile.bio")
                        Text("\(viewModel.bioRemaining) characters left").font(Typography.caption)
                            .foregroundStyle(viewModel.bioRemaining < 0 ? colors.danger : colors.textTertiary)
                    }
                    section("Theme") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.md) {
                                ForEach(Theme.builtIn) { theme in
                                    ThemeSwatch(theme: theme, isSelected: viewModel.themeID == theme.id) { viewModel.themeID = theme.id }
                                        .accessibilityIdentifier("profile.theme.\(theme.id)")
                                }
                            }
                            .padding(.horizontal, 1)
                        }
                    }
                    section("Interests") {
                        FlowLayout(spacing: Spacing.sm) {
                            ForEach(GoalCategory.interestOptions) { category in
                                SelectableChip(
                                    category.displayName,
                                    systemImage: category.symbolName,
                                    isSelected: viewModel.interests.contains(category)
                                ) {
                                    if viewModel.interests.contains(category) {
                                        viewModel.interests.remove(category)
                                    } else {
                                        viewModel.interests.insert(category)
                                    }
                                }
                            }
                        }
                    }
                    if let message = viewModel.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(colors.background)
            .navigationTitle("Edit profile")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") {
                    Task {
                        await viewModel.discardUnsaved()
                        dismiss()
                    }
                } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task {
                        if let p = await viewModel.save() {
                            onSaved(p)
                            dismiss()
                        }
                    } }
                    .disabled(viewModel.isSaving)
                    .accessibilityIdentifier("profile.save")
                }
            }
        }
        // A new picture is either saved or cancelled (which removes it), never swiped away and left behind.
        .interactiveDismissDisabled(viewModel.hasUnsavedPictures)
        .profilePhotoEditing(viewModel.photoEditor, hasPicture: { kind in
            (kind == .avatar ? viewModel.avatarURL : viewModel.bannerURL) != nil
        })
        .theme(Theme.builtIn(id: viewModel.themeID))
    }

    private var media: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                if let url = viewModel.bannerURL {
                    RemoteImage(url: url, contentMode: .fill, resolvesProfilePicture: true).frame(height: 150).clipped()
                } else {
                    Banner(seed: Banner.seed(for: viewModel.handle), height: 150)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(alignment: .topTrailing) { mediaPicker(kind: .banner, label: "Change banner").padding(Spacing.sm) }
            HStack(alignment: .bottom) {
                ZStack(alignment: .bottomTrailing) {
                    Avatar(initials: initials, url: viewModel.avatarURL, size: 84)
                    mediaPicker(kind: .avatar, label: "Change photo", compact: true)
                }
                .offset(x: Spacing.lg, y: Spacing.xl)
            }
        }
        .padding(.bottom, Spacing.xl)
    }

    private var initials: String {
        PersonInitials.display(for: viewModel.displayName)
    }

    private func mediaPicker(kind: MediaKind, label: String, compact: Bool = false) -> some View {
        Button { viewModel.photoEditor.begin(kind) } label: {
            Image(systemName: "camera.fill")
                .font(compact ? .caption.weight(.bold) : .body.weight(.semibold))
                .foregroundStyle(colors.textOnAccent)
                .padding(compact ? Spacing.sm : Spacing.sm + Spacing.xxs)
                .background(colors.accentStrong, in: Circle())
                .overlay(Circle().strokeBorder(colors.surface, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("profile.pick.\(kind.rawValue)")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            content()
        }
    }
}

/// A small preview tile for a theme.
struct ThemeSwatch: View {
    let theme: Theme
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = theme.palette(isDark: scheme == .dark)
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                ZStack {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(p.background.color)
                    VStack(spacing: 6) {
                        Capsule().fill(p.accent.color).frame(width: 44, height: 10)
                        Capsule().fill(p.textPrimary.color.opacity(0.7)).frame(width: 36, height: 6)
                        Capsule().fill(p.accentSoft.color).frame(width: 40, height: 6)
                    }
                }
                .frame(width: 84, height: 64)
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                    isSelected ? p.accentStrong.color : p.border.color,
                    lineWidth: isSelected ? 2.5 : 1
                ))
                Text(theme.name).font(Typography.caption).foregroundStyle(p.textPrimary.color)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.name) theme")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
