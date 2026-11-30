import InItCore
import InItDesignSystem
import SwiftUI

/// Milo's wardrobe: a live preview on top, every category underneath. Everything is free.
@MainActor
public struct WardrobeView: View {
    @State private var viewModel: WardrobeViewModel
    @State private var focusedSlot: CosmeticSlot = .bodyColor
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
                ScrollViewReader { proxy in
                    categoryBar(proxy)
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.xl) {
                            if let notice = viewModel.notice {
                                NoticeBanner(notice, kind: .info).accessibilityIdentifier("wardrobe.notice")
                            }
                            ForEach(viewModel.slots) { slot in
                                section(slot).id(slot)
                            }
                            Text("Every look is free. Always. Some pieces are earned by showing up, never bought.")
                                .font(Typography.caption).foregroundStyle(colors.textTertiary)
                        }
                        .padding(.horizontal, Spacing.screenMargin)
                        .padding(.vertical, Spacing.lg)
                    }
                }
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
                    size: Size.miloStage,
                    style: viewModel.style,
                    showsBackdrop: true,
                    grounded: true
                )
                .miloFlourish(viewModel.flourish, trigger: viewModel.flourishCount)
                .frame(height: Size.miloStage + Spacing.xxxl)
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
        .animation(.easeOut(duration: 0.18), value: viewModel.comment)
    }

    private func categoryBar(_ proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(viewModel.slots) { slot in
                    SelectableChip(slot.title, systemImage: slot.symbolName, isSelected: focusedSlot == slot) {
                        focusedSlot = slot
                        withAnimation(Motion.standard(reduceMotion: reduceMotion)) { proxy.scrollTo(slot, anchor: .top) }
                    }
                    .accessibilityIdentifier("wardrobe.category.\(slot.rawValue)")
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.sm)
        }
        .background(colors.background)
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
        case .owned: entry.item.name
        case let .available(note): "\(entry.item.name). \(note)"
        case let .locked(requirement): "\(entry.item.name), locked. \(requirement)"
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
                        .frame(width: 40, height: 37)
                } else {
                    MiloAvatarView(
                        state: MiloAnimationState(rawValue: entry.item.slot == .expression ? entry.item.id : "happy") ?? .happy,
                        size: 38,
                        style: style,
                        showsBackdrop: entry.item.slot == .background,
                        animated: false
                    )
                    .frame(width: 66, height: 66)
                }
            }
            .opacity(isLocked ? 0.45 : 1)
            .overlay(alignment: .topTrailing) { badge }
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
                .strokeBorder(isSelected ? colors.accentStrong : colors.border, lineWidth: isSelected ? 2 : Size.hairline)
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

#if os(iOS)
    #Preview("Wardrobe") {
        WardrobeView(viewModel: WardrobeViewModel(dependencies: .preview, look: MiloLookModel(dependencies: .preview))).theme(.matcha)
    }
#endif
