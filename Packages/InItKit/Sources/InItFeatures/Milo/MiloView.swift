import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct MiloView: View {
    @State private var viewModel: MiloViewModel
    private let onGoalCreated: () -> Void
    @State private var showCustomize = false
    @FocusState private var composing: Bool
    @Environment(\.colors) private var colors

    public init(viewModel: MiloViewModel, onGoalCreated: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: viewModel)
        self.onGoalCreated = onGoalCreated
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: Spacing.md) {
                            hero
                            ForEach(viewModel.messages) { message in
                                bubble(message).id(message.id)
                            }
                            if viewModel.isThinking {
                                typing.id("typing")
                            }
                            Color.clear.frame(height: Spacing.sm).id("bottom")
                        }
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.md)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: viewModel.messages.count) { _, _ in
                        if let last = viewModel.messages.last {
                            Task { try? await Task.sleep(for: .milliseconds(250))
                                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                            }
                        }
                    }
                    .onChange(of: viewModel.isThinking) { _, thinking in
                        if thinking {
                            Task { try? await Task.sleep(for: .milliseconds(250))
                                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                            }
                        }
                    }
                }
                if viewModel.messages.count <= 1 {
                    prompts
                }
                composer
            }
            .background(colors.background)
            .navigationTitle("Milo")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showCustomize = true } label: { Image(systemName: "paintbrush.pointed.fill") }
                        .accessibilityLabel("Customize Milo")
                        .accessibilityIdentifier("milo.customize")
                }
            }
        }
        .sheet(isPresented: $showCustomize) {
            MiloCustomizeView(appearance: viewModel.appearance) { new in Task { await viewModel.setAppearance(new) } }
        }
        .task { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.milo.accessibilityIdentifier)
    }

    private var hero: some View {
        VStack(spacing: Spacing.xs) {
            MiloAvatarView(expression: viewModel.expression, size: 104, style: viewModel.style)
            Text(MiloPersonality.tagline).font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.sm)
    }

    @ViewBuilder
    private func bubble(_ message: MiloChatMessage) -> some View {
        let mine = message.role == .user
        VStack(alignment: mine ? .trailing : .leading, spacing: Spacing.sm) {
            HStack(alignment: .bottom, spacing: Spacing.sm) {
                if mine {
                    Spacer(minLength: 48)
                } else {
                    MiloAvatarView(expression: .happy, size: 26, style: viewModel.style)
                }
                Text(message.text)
                    .font(Typography.body)
                    .foregroundStyle(mine ? colors.textOnAccent : colors.textPrimary)
                    .padding(.horizontal, Spacing.md).padding(.vertical, Spacing.sm + Spacing.xxs)
                    .background(mine ? colors.accent : colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
                        mine ? Color.clear : colors.border,
                        lineWidth: 1
                    ))
                if !mine {
                    Spacer(minLength: 32)
                }
            }
            if let proposal = message.proposal {
                proposalCard(proposal, message: message)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func proposalCard(_ proposal: GoalProposal, message: MiloChatMessage) -> some View {
        Card(tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: proposal.category.symbolName).foregroundStyle(colors.accentStrong)
                    Text("Milo's suggestion").font(Typography.label).foregroundStyle(colors.textTertiary)
                }
                Text(proposal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(proposal.rationale).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                FlowLayout(spacing: Spacing.xs) {
                    Chip(proposal.category.displayName, systemImage: proposal.category.symbolName)
                    Chip(ProgressFormatter.rhythm(proposal.target.cadence))
                    Chip("Private", systemImage: "lock")
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    ForEach(proposal.milestones, id: \.self) { milestone in
                        Label(milestone, systemImage: "flag").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                if message.proposalAccepted {
                    Chip("Added to Today", systemImage: "checkmark", tone: .success)
                } else {
                    HStack(spacing: Spacing.sm) {
                        Button("Add this goal") { Task {
                            if await viewModel.approve(message) != nil {
                                onGoalCreated()
                            }
                        } }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("milo.approve")
                        Button("Not quite") { viewModel.dismissProposal(message) }.buttonStyle(.inItTertiary)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("milo.proposal")
    }

    private var typing: some View {
        HStack(spacing: Spacing.sm) {
            MiloAvatarView(expression: .thinking, size: 26, style: viewModel.style)
            Text("Milo is thinking…").font(Typography.footnote).foregroundStyle(colors.textTertiary)
            Spacer()
        }
    }

    private var prompts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(viewModel.suggestions, id: \.self) { prompt in
                    Button(prompt) { composing = false
                        Task { await viewModel.send(prompt) }
                    }
                    .buttonStyle(.inItTertiary)
                    .accessibilityIdentifier("milo.prompt.\(prompt)")
                }
            }
            .padding(.horizontal, Spacing.lg)
        }
        .padding(.vertical, Spacing.xs)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: Spacing.sm) {
            TextField("Message Milo", text: $viewModel.draft, axis: .vertical)
                .lineLimit(1 ... 4)
                .font(Typography.body)
                .padding(.horizontal, Spacing.md).padding(.vertical, Spacing.sm + Spacing.xxs)
                .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: 1))
                .focused($composing)
                .accessibilityIdentifier("milo.composer")
            Button { composing = false
                Task { await viewModel.send() }
            } label: {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(colors.textOnAccent)
                    .frame(width: 36, height: 36).background(colors.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isThinking)
            .accessibilityLabel("Send")
            .accessibilityIdentifier("milo.send")
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .background(colors.background)
    }
}

/// Free Milo looks: colour, outfit, accessory. Nothing here costs anything.
@MainActor
struct MiloCustomizeView: View {
    @State private var appearance: MiloAppearance
    let onChange: (MiloAppearance) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    init(appearance: MiloAppearance, onChange: @escaping (MiloAppearance) -> Void) {
        _appearance = State(initialValue: appearance)
        self.onChange = onChange
    }

    private var style: MiloStyle {
        MiloStyle(colorID: appearance.colorID, outfitID: appearance.outfitID, accessoryID: appearance.accessoryID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    MiloAvatarView(expression: .cheering, size: 150, style: style).frame(maxWidth: .infinity).padding(.top, Spacing.lg)
                    Text("Every look is free. Always.").font(Typography.caption).foregroundStyle(colors.textTertiary)
                        .frame(maxWidth: .infinity)
                    section("Colour") {
                        HStack(spacing: Spacing.md) {
                            ForEach(MiloStyle.bodyColors) { color in
                                Button { appearance.colorID = color.id } label: {
                                    Circle().fill(LinearGradient(
                                        colors: [color.top.color, color.bottom.color],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ))
                                    .frame(width: 40, height: 40)
                                    .overlay(Circle().strokeBorder(
                                        appearance.colorID == color.id ? colors.textPrimary : Color.clear,
                                        lineWidth: 3
                                    ))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(color.name)
                                .accessibilityIdentifier("milo.color.\(color.id)")
                            }
                        }
                    }
                    section("Outfit") {
                        FlowLayout(spacing: Spacing.sm) {
                            ForEach(MiloStyle.Outfit.allCases) { outfit in
                                SelectableChip(outfit.name, isSelected: appearance.outfitID == outfit.rawValue) {
                                    appearance.outfitID = outfit.rawValue
                                }
                                .accessibilityIdentifier("milo.outfit.\(outfit.rawValue)")
                            }
                        }
                    }
                    section("Accessory") {
                        FlowLayout(spacing: Spacing.sm) {
                            ForEach(MiloStyle.Accessory.allCases) { accessory in
                                SelectableChip(accessory.name, isSelected: appearance.accessoryID == accessory.rawValue) {
                                    appearance.accessoryID = accessory.rawValue
                                }
                                .accessibilityIdentifier("milo.accessory.\(accessory.rawValue)")
                            }
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .navigationTitle("Customize Milo")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("milo.customize.done") }
            }
            .onChange(of: appearance) { _, new in onChange(new) }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            content()
        }
    }
}

#if os(iOS)
    #Preview("Milo") {
        MiloView(viewModel: MiloViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
