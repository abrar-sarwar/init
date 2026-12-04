import InItCore
import InItDesignSystem
import SwiftUI

/// Milo's place.
///
/// Opening this tab is a visit, not a chat window: your own Milo, at home, with what he has for
/// you today. The message field is always there at the bottom; say something and the screen
/// becomes the conversation, with a smaller Milo listening and thinking beside it.
@MainActor
public struct MiloView: View {
    @State private var viewModel: MiloViewModel
    private let onGoalCreated: () -> Void
    @State private var showCustomize = false
    /// Milo's challenge draft being reviewed in the editor.
    @State private var reviewing: GroupChallengeProposal?
    @State private var showRecap = false
    @State private var confirmClearConversation = false
    @FocusState private var composing: Bool
    @Environment(\.colors) private var colors
    @Environment(\.dependencies) private var dependencies
    @Environment(MiloLookModel.self) private var look: MiloLookModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: MiloViewModel, onGoalCreated: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: viewModel)
        self.onGoalCreated = onGoalCreated
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: Spacing.lg) {
                            if viewModel.isTalking {
                                conversation
                            } else {
                                home
                            }
                            Color.clear.frame(height: Spacing.sm).id("bottom")
                        }
                        .padding(.horizontal, Spacing.screenMargin)
                        .padding(.bottom, Spacing.md)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: viewModel.messages.count) { _, _ in scrollToBottom(proxy) }
                    .onChange(of: viewModel.isThinking) { _, thinking in
                        if thinking {
                            scrollToBottom(proxy)
                        }
                    }
                }
                if !viewModel.isTalking || viewModel.messages.count <= 1 {
                    prompts
                }
                composer
            }
            .background(colors.background)
            .navigationTitle("Milo")
            .clearingFloatingTabBar()
            .inlineTitle()
            .toolbar {
                if viewModel.isTalking {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { withAnimation(Motion.standard(reduceMotion: reduceMotion)) { viewModel.leaveConversation() } } label: {
                            Label("Milo's place", systemImage: "chevron.left")
                        }
                        .accessibilityIdentifier("milo.home")
                    }
                }
                if viewModel.messages.count > 1 {
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Clear conversation", systemImage: "trash") { confirmClearConversation = true }
                            .accessibilityIdentifier("milo.clearConversation")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showCustomize = true } label: { Image(systemName: "tshirt") }
                        .accessibilityLabel("Customize Milo")
                        .accessibilityIdentifier("milo.customize")
                }
            }
            .confirmationDialog("Clear this conversation?", isPresented: $confirmClearConversation, titleVisibility: .visible) {
                Button("Clear conversation", role: .destructive) {
                    composing = false
                    viewModel.clearConversation()
                }
            }
            .navigationDestination(isPresented: $showRecap) {
                RecapView(viewModel: RecapViewModel(dependencies: dependencies))
            }
        }
        .sheet(item: $reviewing) { proposal in
            GroupChallengeEditorView(viewModel: GroupChallengeEditorViewModel(dependencies: viewModel.dependencies, proposal: proposal))
        }
        // Looks like a goal the person already has: the editor asks what to do before anything is created.
        .sheet(item: $viewModel.proposalToReview) { proposal in
            GoalEditorView(viewModel: GoalEditorViewModel(dependencies: viewModel.dependencies, proposal: proposal)) { goal in
                viewModel.reviewedProposalSaved(goal)
                onGoalCreated()
            }
        }
        .sheet(isPresented: $showCustomize) {
            WardrobeView(viewModel: WardrobeViewModel(dependencies: dependencies, look: look ?? MiloLookModel(dependencies: dependencies)))
        }
        .task {
            viewModel.animator.reduceMotion = reduceMotion
            await viewModel.load()
        }
        .onChange(of: reduceMotion) { _, new in viewModel.animator.reduceMotion = new }
        .onChange(of: composing) { _, focused in viewModel.composing(focused) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.milo.accessibilityIdentifier)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(Motion.standard(reduceMotion: reduceMotion)) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    // MARK: Home

    @ViewBuilder private var home: some View {
        stage
        growthRow
        if let advice = viewModel.advice {
            adviceCard(advice)
        }
        doors
        if !viewModel.suggestedGoals.isEmpty {
            ideas
        }
        if viewModel.messages.count > 1 {
            Button { withAnimation(Motion.standard(reduceMotion: reduceMotion)) { viewModel.resumeConversation() } } label: {
                Label("Back to our conversation", systemImage: "bubble.left.and.bubble.right").frame(maxWidth: .infinity)
            }
            .buttonStyle(.inIt(.tertiary, fullWidth: true))
            .accessibilityIdentifier("milo.resume")
        }
        honesty
    }

    /// Milo in his spot: a patch of ground, a few leaves, his own backdrop if he has one.
    private var stage: some View {
        VStack(spacing: Spacing.sm) {
            SpeechBubble(viewModel.opener, tail: .bottom)
            Button { viewModel.animator.react(.waving) } label: {
                ZStack(alignment: .bottom) {
                    MiloGround()
                    MiloAvatarView(state: viewModel.animator.state, size: Size.miloHero, showsBackdrop: true, grounded: true)
                        .padding(.bottom, Spacing.md)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your Milo")
            .accessibilityHint("Milo waves")
            .accessibilityIdentifier("milo.hero")
        }
        .padding(.top, Spacing.sm)
    }

    /// Milo's growth as a companion: a stage name and a quiet bar. It only ever fills up.
    private var growthRow: some View {
        let growth = viewModel.growth
        return HStack(spacing: Spacing.md) {
            Image(systemName: growth.stage.symbolName)
                .font(Typography.title3).foregroundStyle(colors.accentStrong)
                .frame(width: 32, height: 32)
                .background(colors.surfaceTinted, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack {
                    Text(growth.stage.name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Spacer(minLength: 0)
                    Text(growth.next.map { "\(growth.pointsToNext) to \($0.name)" } ?? "Fully grown")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                ProgressView(value: growth.fraction).tint(colors.accent)
            }
        }
        .padding(Spacing.sm)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Milo is a \(growth.stage.name). \(growth.stage.blurb)")
        .accessibilityIdentifier("milo.growth")
    }

    private func adviceCard(_ advice: MiloSuggestion) -> some View {
        Card(style: .tinted) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Today's advice").eyebrowStyle().foregroundStyle(colors.textTertiary)
                Text(advice.headline).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(advice.body).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("milo.advice")
    }

    /// The places you can go from here.
    private var doors: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.sm), GridItem(.flexible(), spacing: Spacing.sm)], spacing: Spacing.sm) {
            door("Talk to Milo", detail: "Plan, reflect or just say hi", symbol: "bubble.left.fill", tint: .green, id: "talk") {
                composing = true
            }
            door(
                "My wardrobe",
                detail: viewModel.newWardrobeItems > 0 ? "\(viewModel.newWardrobeItems) new to try on" : "Colours, hats, outfits. All free",
                symbol: "tshirt.fill",
                tint: .lavender,
                id: "wardrobe"
            ) {
                showCustomize = true
            }
            door("My journey", detail: "Look how far you've grown", symbol: "leaf.fill", tint: .butter, id: "journey") {
                showRecap = true
            }
            door("Reflect on my week", detail: "What went well, what's next", symbol: "moon.stars.fill", tint: .sky, id: "reflect") {
                Task { await viewModel.send("How's my week going?") }
            }
        }
    }

    private func door(
        _ title: String,
        detail: String,
        symbol: String,
        tint: BadgeTint,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                IconBadge(systemImage: symbol, tint: tint, size: 40)
                Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("milo.door.\(id)")
    }

    private var ideas: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Ideas for you", subtitle: "From the interests on your profile")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(viewModel.suggestedGoals) { suggestion in
                        Button { withAnimation(Motion.standard(reduceMotion: reduceMotion)) { viewModel.propose(suggestion) } } label: {
                            HStack(spacing: Spacing.sm) {
                                IconBadge(systemImage: suggestion.category.symbolName, tint: suggestion.category.badgeTint, size: 34)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(suggestion.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                    Text(suggestion.summary(for: suggestion.suggested)).font(Typography.caption)
                                        .foregroundStyle(colors.textSecondary)
                                }
                            }
                            .padding(.horizontal, Spacing.md)
                            .padding(.vertical, Spacing.sm)
                            .background(colors.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(colors.border, lineWidth: Size.hairline))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("milo.idea.\(suggestion.id)")
                    }
                }
            }
        }
    }

    /// Says where Milo's words come from. Built-in rules are never passed off as AI.
    private var honesty: some View {
        Text(viewModel.isLiveModel
            ? "\(MiloPersonality.tagline)"
            : "\(MiloPersonality.tagline) Right now Milo answers from built-in rules on this device, not a live AI model.")
            .font(Typography.caption)
            .foregroundStyle(colors.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("milo.honesty")
    }

    // MARK: Conversation

    @ViewBuilder private var conversation: some View {
        HStack(spacing: Spacing.sm) {
            MiloAvatarView(state: viewModel.animator.state, size: 60)
                .accessibilityLabel("Milo")
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(viewModel.isThinking ? "Milo is thinking…" : (composing ? "Milo is listening" : "Milo"))
                    .font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(viewModel.isLiveModel ? "Suggests, never decides." : "Built-in replies, on this device.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Spacing.sm)
        ForEach(viewModel.messages) { message in
            bubble(message).id(message.id)
        }
        if viewModel.isThinking {
            typing.id("typing")
        }
    }

    @ViewBuilder
    private func bubble(_ message: MiloChatMessage) -> some View {
        let mine = message.role == .user
        VStack(alignment: mine ? .trailing : .leading, spacing: Spacing.sm) {
            HStack(alignment: .bottom, spacing: Spacing.sm) {
                if mine {
                    Spacer(minLength: 48)
                }
                Text(message.text)
                    .font(Typography.body)
                    .foregroundStyle(mine ? colors.textOnAccent : colors.textPrimary)
                    .padding(.horizontal, Spacing.md).padding(.vertical, Spacing.sm + Spacing.xxs)
                    .background(mine ? colors.accent : colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
                        mine ? Color.clear : colors.border,
                        lineWidth: Size.hairline
                    ))
                if !mine {
                    Spacer(minLength: 32)
                }
            }
            if let proposal = message.proposal {
                proposalCard(proposal, message: message)
            }
            if let challenge = message.challengeProposal {
                challengeCard(challenge)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func proposalCard(_ proposal: GoalProposal, message: MiloChatMessage) -> some View {
        Card(style: .tinted) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    IconBadge(systemImage: proposal.category.symbolName, tint: proposal.category.badgeTint, size: 34)
                    Text("Milo's suggestion").eyebrowStyle().foregroundStyle(colors.textTertiary)
                }
                Text(proposal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(proposal.rationale).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                FlowLayout(spacing: Spacing.xs) {
                    Chip(proposal.category.displayName, systemImage: proposal.category.symbolName)
                    Chip(ProgressFormatter.target(proposal.makeGoal(ownerID: dependencies.currentUserID)))
                    Chip("Private", systemImage: "lock")
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    ForEach(proposal.milestones, id: \.self) { milestone in
                        Label(milestone, systemImage: "flag").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                if message.proposalAccepted {
                    Chip("Added to Today", systemImage: "checkmark", tone: .selected)
                } else {
                    HStack(spacing: Spacing.sm) {
                        Button("Add this goal") { Task {
                            if await viewModel.approve(message) != nil {
                                onGoalCreated()
                            }
                        } }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("milo.approve")
                        Button("Not quite") { viewModel.dismissProposal(message) }.buttonStyle(.inItSecondary)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("milo.proposal")
    }

    /// A group challenge Milo drafted. Every action leads to the editor or to another idea; nothing
    /// here creates a challenge or invites anyone by itself.
    private func challengeCard(_ proposal: GroupChallengeProposal) -> some View {
        Card(style: .tinted) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    IconBadge(systemImage: proposal.category.symbolName, tint: proposal.category.badgeTint, size: 34)
                    Text("Group challenge idea").eyebrowStyle().foregroundStyle(colors.textTertiary)
                }
                Text(proposal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(proposal.reason).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                FlowLayout(spacing: Spacing.xs) {
                    Chip("\(proposal.days) days", systemImage: "calendar")
                    Chip(proposal.kind.title, systemImage: proposal.kind.symbolName)
                    Chip("\(proposal.suggestedPeople.lowerBound)–\(proposal.suggestedPeople.upperBound) people", systemImage: "person.3")
                }
                Text(proposal.commitment).font(Typography.footnote).foregroundStyle(colors.textPrimary)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    ForEach(proposal.milestones, id: \.self) { milestone in
                        Label(milestone, systemImage: "flag").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                HStack(spacing: Spacing.sm) {
                    Button("Create") { reviewing = proposal }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("milo.challenge.create")
                    Button("Customize") { reviewing = proposal }
                        .buttonStyle(.inItSecondary)
                        .accessibilityIdentifier("milo.challenge.customize")
                }
                HStack(spacing: Spacing.sm) {
                    Button("Suggest another") { Task { await viewModel.send("Suggest another challenge for me and my friends") } }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("milo.challenge.another")
                    Button(viewModel.isSaved(proposal) ? "Saved" : "Save for later") { viewModel.save(proposal) }
                        .buttonStyle(.inItTertiary)
                        .disabled(viewModel.isSaved(proposal))
                        .accessibilityIdentifier("milo.challenge.save")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("milo.challengeProposal")
    }

    private var typing: some View {
        HStack(spacing: Spacing.sm) {
            MiloAvatarView(state: .thinking, size: Size.miloInline)
            Text("Milo is thinking…").font(Typography.footnote).foregroundStyle(colors.textTertiary)
            Spacer()
        }
    }

    // MARK: Composer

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
            .padding(.horizontal, Spacing.screenMargin)
        }
        .padding(.vertical, Spacing.xs)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: Spacing.sm) {
            TextField("Message Milo", text: $viewModel.draft, axis: .vertical)
                .lineLimit(1 ... 4)
                .font(Typography.body)
                .padding(.horizontal, Spacing.lg).padding(.vertical, Spacing.md)
                .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
                    composing ? colors.accent : colors.border,
                    lineWidth: composing ? 2 : Size.hairline
                ))
                .focused($composing)
                .accessibilityIdentifier("milo.composer")
            Button { composing = false
                Task { await viewModel.send() }
            } label: {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(RoundIconButtonStyle(.primary))
            .disabled(viewModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isThinking)
            .accessibilityLabel("Send")
            .accessibilityIdentifier("milo.send")
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.sm)
        .background(colors.background)
    }
}

/// The ground Milo stands on at home: a soft mound with a couple of leaves. Decorative.
private struct MiloGround: View {
    @Environment(\.colors) private var colors

    var body: some View {
        ZStack(alignment: .bottom) {
            Ellipse().fill(colors.surfaceTinted).frame(height: 54)
            HStack(alignment: .bottom) {
                sprout(height: 34).padding(.leading, Spacing.xl)
                Spacer()
                sprout(height: 24).scaleEffect(x: -1).padding(.trailing, Spacing.xxl)
            }
            .padding(.bottom, Spacing.lg)
        }
        .frame(height: 70)
        .accessibilityHidden(true)
    }

    private func sprout(height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Capsule().fill(colors.highlight).frame(width: 4, height: height)
            LeafShape().fill(colors.highlight).frame(width: height * 0.55, height: height * 0.4)
                .offset(x: height * 0.26, y: -height * 0.6)
            LeafShape().fill(colors.progress).frame(width: height * 0.45, height: height * 0.32)
                .scaleEffect(x: -1)
                .offset(x: -height * 0.22, y: -height * 0.36)
        }
    }
}
