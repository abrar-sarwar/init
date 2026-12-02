import InItCore
import InItDesignSystem
import SwiftUI

/// Milo's wardrobe: a live preview on top, every category underneath. Everything is free.
@MainActor
public struct WardrobeView: View {
    @State private var viewModel: WardrobeViewModel
    @State private var focusedSlot: CosmeticSlot = .bodyColor
    @State private var showingProfile = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: WardrobeViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                categoryBar
                if let notice = viewModel.notice {
                    NoticeBanner(notice, kind: .info)
                        .padding(.horizontal, Spacing.screenMargin)
                        .accessibilityIdentifier("wardrobe.notice")
                }
                ScrollView {
                    Group {
                        if showingProfile {
                            profileSection
                        } else {
                            section(focusedSlot)
                        }
                    }
                    .padding(.horizontal, Spacing.screenMargin)
                    .padding(.vertical, Spacing.md)
                }
                .id(showingProfile ? "profile" : focusedSlot.rawValue)
                footer
            }
            .background(colors.background)
            .navigationTitle("Milo's wardrobe")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("wardrobe.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveAndClose() }
                        .disabled(viewModel.isSaving || !viewModel.isLoaded)
                        .accessibilityIdentifier("milo.customize.done")
                }
            }
        }
        .task { await viewModel.load() }
        .onDisappear { Task { await viewModel.markViewed(slot: showingProfile ? nil : focusedSlot) } }
        .hapticOnChange(viewModel.draft)
        .accessibilityIdentifier("screen.wardrobe")
    }

    private func saveAndClose() {
        Task {
            if await viewModel.save() {
                dismiss()
            }
        }
    }

    /// Milo on a little stage, wearing the look in progress and saying what he thinks of it.
    private var preview: some View {
        VStack(spacing: Spacing.xs) {
            SpeechBubble(viewModel.comment, tail: .bottom)
                .id(viewModel.comment)
                .transition(.opacity)
                .padding(.horizontal, Spacing.screenMargin)
                .accessibilityIdentifier("wardrobe.comment")
            Button { viewModel.cyclePreview() } label: {
                MiloAvatarView(
                    state: viewModel.previewState,
                    size: Size.miloStage - Spacing.lg,
                    style: viewModel.previewStyle,
                    showsBackdrop: true,
                    grounded: true
                )
                .miloFlourish(viewModel.flourish, trigger: viewModel.flourishCount)
                .frame(height: Size.miloStage + Spacing.sm)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Milo preview, \(viewModel.previewState.displayName)")
            .accessibilityHint("Shows the next mood")
            .accessibilityIdentifier("wardrobe.preview")
            Text("Tap Milo to try a mood · \(viewModel.previewState.displayName)")
                .font(Typography.caption).foregroundStyle(colors.textSecondary)
        }
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.sm)
        .frame(maxWidth: .infinity)
        .background(colors.surfaceTinted)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: viewModel.comment)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(viewModel.slots) { slot in
                    SelectableChip(slot.title, systemImage: slot.symbolName, isSelected: !showingProfile && focusedSlot == slot) {
                        leaveCategory()
                        focusedSlot = slot
                        showingProfile = false
                        viewModel.stopPreviewingLockedOutfit()
                    }
                    .overlay(alignment: .topTrailing) { newDot(viewModel.entries(in: slot).contains(where: \.isNew)) }
                    .accessibilityIdentifier("wardrobe.category.\(slot.rawValue)")
                }
                SelectableChip("Profile", systemImage: "person.crop.square", isSelected: showingProfile) {
                    leaveCategory()
                    showingProfile = true
                    viewModel.stopPreviewingLockedOutfit()
                }
                .overlay(alignment: .topTrailing) { newDot(viewModel.profileEntries.contains(where: \.isNew)) }
                .accessibilityIdentifier("wardrobe.category.profile")
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.sm)
        }
        .background(colors.background)
    }

    /// A small dot on a category that holds something not opened yet.
    @ViewBuilder private func newDot(_ show: Bool) -> some View {
        if show {
            Circle().fill(colors.accent).frame(width: Size.newDot, height: Size.newDot).offset(x: -2, y: 2)
                .accessibilityLabel("Has new items")
        }
    }

    /// Leaving a category counts as having looked at what was new in it.
    private func leaveCategory() {
        let slot: CosmeticSlot? = showingProfile ? nil : focusedSlot
        Task { await viewModel.markViewed(slot: slot) }
    }

    /// Frames and banners are collected here. Showing them on the profile screen is not built yet, and the
    /// copy says so instead of pretending.
    private var profileSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Profile frames and banners").font(Typography.headline).foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text("Earned as Milo grows. They'll show on your profile in a coming update.")
                .font(Typography.caption).foregroundStyle(colors.textSecondary)
            ForEach(viewModel.profileEntries) { entry in
                HStack(spacing: Spacing.md) {
                    ProfileRewardSwatch(reward: entry.reward, isOwned: entry.isOwned)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        HStack(spacing: Spacing.xs) {
                            Text(entry.reward.name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                            if entry.isNew {
                                NewBadge()
                            }
                        }
                        Text(entry.isOwned ? entry.reward.previewCopy : entry.reward.requirement)
                            .font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if !entry.isOwned {
                        Image(systemName: "lock.fill").foregroundStyle(colors.textTertiary)
                    }
                }
                .padding(Spacing.sm)
                .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                    colors.border,
                    lineWidth: Size.hairline
                ))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("wardrobe.profile.\(entry.reward.id)")
            }
        }
    }

    private func section(_ slot: CosmeticSlot) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(slot.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: slot == .bodyColor ? 52 : 76), spacing: Spacing.md)], spacing: Spacing.md) {
                ForEach(viewModel.entries(in: slot)) { entry in
                    Button { viewModel.select(entry) } label: {
                        WardrobeTile(
                            entry: entry,
                            isSelected: viewModel.isSelected(entry.item),
                            style: viewModel.tileStyle(for: entry.item)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(identifier(for: entry.item))
                    .accessibilityLabel(label(for: entry))
                    .accessibilityAddTraits(viewModel.isSelected(entry.item) ? .isSelected : [])
                }
            }
        }
    }

    /// Colour, outfit and accessory ids predate the wardrobe and are kept for UI tests.
    private func identifier(for item: CosmeticItem) -> String {
        switch item.slot {
        case .bodyColor: "milo.color.\(item.id)"
        default: "milo.\(item.slot.rawValue).\(item.id)"
        }
    }

    private func label(for entry: WardrobeViewModel.Entry) -> String {
        switch entry.state {
        case .owned: entry.isNew ? "\(entry.item.name), new" : entry.item.name
        case let .available(note): "\(entry.item.name). \(note)"
        case let .locked(requirement):
            if let progress = viewModel.costumeProgress.first(where: { entry.item.unlock == .consistency($0.track.id) }) {
                "\(entry.item.name), locked. \(progress.countLine). \(requirement)"
            } else {
                "\(entry.item.name), locked. \(requirement)"
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Spacing.sm) {
            Button("Reset") { viewModel.reset() }
                .buttonStyle(.inItSecondary)
                .disabled(viewModel.isDefault)
                .accessibilityIdentifier("wardrobe.reset")
            Button(viewModel.hasChanges ? "Save look" : "Saved") { saveAndClose() }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(!viewModel.hasChanges || viewModel.isSaving || !viewModel.isLoaded)
                .accessibilityIdentifier("wardrobe.save")
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.sm)
        .background(colors.background)
    }
}

private struct WardrobeTile: View {
    let entry: WardrobeViewModel.Entry
    let isSelected: Bool
    let style: MiloStyle
    @Environment(\.colors) private var colors

    private var isLocked: Bool {
        !entry.state.isSelectable
    }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            ZStack {
                if entry.item.slot == .bodyColor {
                    // A swatch in Milo's own shape, flat like he is.
                    PeaBodyShape().fill(style.body.fill.color)
                        .frame(width: Size.bodySwatchWidth, height: Size.bodySwatchHeight)
                } else {
                    MiloAvatarView(
                        state: MiloAnimationState(rawValue: entry.item.slot == .expression ? entry.item.id : "happy") ?? .happy,
                        size: 38,
                        style: style,
                        showsBackdrop: entry.item.slot == .background,
                        animated: false
                    )
                    .frame(width: Size.itemPreview, height: Size.itemPreview)
                }
            }
            .opacity(isLocked ? 0.45 : 1)
            .overlay(alignment: .topTrailing) { badge }
            .overlay(alignment: .topLeading) {
                if entry.isNew {
                    NewBadge()
                }
            }
            if entry.item.slot != .bodyColor {
                Text(entry.item.name.replacingOccurrences(of: " Milo", with: ""))
                    .font(Typography.label)
                    .foregroundStyle(isSelected ? colors.textOnSelected : (isLocked ? colors.textTertiary : colors.textSecondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(entry.item.slot == .bodyColor ? Spacing.sm : Spacing.sm)
        .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget)
        .background(
            isSelected ? colors.selected : colors.surface,
            in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(
                    isSelected ? colors.accentStrong : colors.border,
                    lineWidth: isSelected ? Size.selectionStroke : Size.hairline
                )
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var badge: some View {
        switch entry.state {
        case .owned:
            EmptyView()
        case .available:
            // In season: can be picked up now and kept.
            Image(systemName: "leaf.fill").font(Typography.label).foregroundStyle(colors.textOnAccent)
                .padding(Spacing.xs).background(colors.accent, in: Circle())
        case .locked:
            Image(systemName: "lock.fill").font(Typography.label).foregroundStyle(colors.textSecondary)
                .padding(Spacing.xs).background(colors.surfaceTinted, in: Circle())
        }
    }
}

/// "New": owned and not opened yet.
private struct NewBadge: View {
    @Environment(\.colors) private var colors

    var body: some View {
        Text("New").font(Typography.label).foregroundStyle(colors.textOnAccent)
            .padding(.horizontal, Spacing.xs).padding(.vertical, Size.hairline)
            .background(colors.accent, in: Capsule())
            .accessibilityHidden(true)
    }
}

/// A ring or a banner swatch for a profile reward, drawn from tokens.
private struct ProfileRewardSwatch: View {
    let reward: RewardDefinition
    let isOwned: Bool
    @Environment(\.colors) private var colors

    var body: some View {
        ZStack {
            if reward.kind == .profileBanner {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(LinearGradient(
                        colors: [colors.accent.opacity(0.35), colors.surfaceTinted],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(width: Size.swatchWidth, height: Size.bannerSwatchHeight)
            } else {
                Circle().strokeBorder(colors.accent, lineWidth: reward.rarity >= .epic ? Size.ringStrokeHeavy : Size.ringStroke)
                    .frame(width: Size.iconBadge, height: Size.iconBadge)
                Image(systemName: "person.fill").foregroundStyle(colors.textTertiary)
            }
        }
        .frame(width: Size.swatchWidth, height: Size.swatchHeight)
        .opacity(isOwned ? 1 : 0.45)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
    #Preview("Wardrobe") {
        WardrobeView(viewModel: WardrobeViewModel(dependencies: .preview, look: MiloLookModel(dependencies: .preview))).theme(.matcha)
    }
#endif
