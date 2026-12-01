import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

// MARK: - Meet Milo

/// Milo pops in, waves and introduces himself. Tapping anywhere moves his introduction along, and
/// the main button always works, so nobody waits on an animation.
struct MeetMiloScene: View {
    let viewModel: OnboardingViewModel
    @State private var arrived = false
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    var body: some View {
        HeroScene {
            SpeechBubble(viewModel.line, tail: .bottom)
                .id(viewModel.line)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .opacity(arrived ? 1 : 0)
                .accessibilityIdentifier("onboarding.milo.line")
            ZStack(alignment: .bottom) {
                OnboardingVine(scene: .meetMilo, interests: [], hasGoal: false, isScene: true)
                    .padding(.bottom, Spacing.sm)
                MiloAvatarView(state: viewModel.animator.state, size: Size.miloHero, grounded: true)
                    .miloFlourish(viewModel.flourish?.value, trigger: viewModel.flourish?.count ?? 0)
                    .scaleEffect(arrived ? 1 : 0.2, anchor: .bottom)
                    .opacity(arrived ? 1 : 0)
                    .accessibilityHidden(true)
            }
            VStack(spacing: Spacing.xs) {
                Text("Good things start small.")
                    .font(Typography.display)
                    .multilineTextAlignment(.center)
                Text("Plant something you want to grow.")
                    .font(Typography.subheadline)
                    .foregroundStyle(colors.textSecondary)
            }
            .padding(.top, Spacing.lg)
            .opacity(arrived ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { viewModel.advanceDialogue() }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.line)
        .task {
            withAnimation(Motion.bouncy(reduceMotion: reduceMotion)) { arrived = true }
            // The second line follows by itself; a tap gets there sooner.
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 2.1))
            guard !Task.isCancelled, viewModel.dialogueIndex == 0 else { return }
            viewModel.advanceDialogue()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.meetMilo")
    }
}

// MARK: - Name

struct NameScene: View {
    @Bindable var viewModel: OnboardingViewModel
    #if canImport(PhotosUI) && os(iOS)
        @State private var photoItem: PhotosPickerItem?
    #endif
    @Environment(\.colors) private var colors

    var body: some View {
        PromptScene(viewModel: viewModel) {
            HStack(spacing: Spacing.lg) {
                Avatar(initials: viewModel.initials, url: viewModel.avatarURL, size: 68)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(viewModel.displayName.isEmpty ? "Your name" : viewModel.displayName)
                        .font(Typography.headline)
                        .foregroundStyle(viewModel.displayName.isEmpty ? colors.textTertiary : colors.textPrimary)
                    Text(viewModel.handle.isEmpty ? "@username" : "@\(viewModel.handle)")
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    photoControls
                }
            }
            InItTextField("Display name", text: $viewModel.displayName, systemImage: "person", identifier: "onboarding.displayName")
            VStack(alignment: .leading, spacing: Spacing.xs) {
                InItTextField("Username", text: $viewModel.handle, systemImage: "at", identifier: "onboarding.handle").plainTextField()
                handleHint
            }
            if let hint = viewModel.identityHint {
                if hint.avatarURL != nil, viewModel.photoURL == nil {
                    Toggle("Use my \(hint.provider.displayName) photo", isOn: $viewModel.useProviderPhoto)
                        .font(Typography.body)
                        .tint(colors.accent)
                        .accessibilityIdentifier("onboarding.useProviderPhoto")
                }
                if let email = hint.email {
                    Label("Signed in as \(email)", systemImage: "checkmark.seal").font(Typography.caption)
                        .foregroundStyle(colors.textTertiary)
                        .accessibilityIdentifier("onboarding.signedInAs")
                }
            }
        }
        .task(id: viewModel.handle) { await viewModel.checkHandle() }
        .task(id: viewModel.displayName) {
            // React once typing pauses, not on every letter.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            viewModel.nameSettled()
        }
        .onChange(of: viewModel.handle) { _, _ in viewModel.sanitizeHandle() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.name")
    }

    @ViewBuilder private var photoControls: some View {
        #if canImport(PhotosUI) && os(iOS)
            HStack(spacing: Spacing.md) {
                PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                    Text(viewModel.photoURL == nil ? "Add a photo" : "Change photo").font(Typography.caption)
                }
                .accessibilityIdentifier("onboarding.photo.pick")
                if viewModel.photoURL != nil {
                    Button("Remove") { viewModel.removePhoto() }.font(Typography.caption)
                }
            }
            .foregroundStyle(colors.accentStrong)
            .padding(.top, Spacing.xxs)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let jpeg = ImageDownscaler.jpegData(from: data, maxDimension: 512) {
                        await viewModel.setPhoto(data: jpeg)
                    }
                    photoItem = nil
                }
            }
        #endif
    }

    @ViewBuilder private var handleHint: some View {
        switch viewModel.handleStatus {
        case .idle:
            Text("3–20 characters: letters, numbers, _ or .").font(Typography.caption).foregroundStyle(colors.textTertiary)
        case .checking:
            Text("Checking…").font(Typography.caption).foregroundStyle(colors.textTertiary)
        case .available:
            Label("Available", systemImage: "checkmark.circle.fill").font(Typography.caption).foregroundStyle(colors.success)
                .accessibilityIdentifier("onboarding.handle.available")
        case .taken:
            Label("Already taken", systemImage: "xmark.circle.fill").font(Typography.caption).foregroundStyle(colors.danger)
        case .invalid:
            Label("Use 3–20 letters, numbers, _ or .", systemImage: "exclamationmark.circle").font(Typography.caption)
                .foregroundStyle(colors.warning)
        case .unverifiable:
            Label("Couldn't check this name. Try again in a moment.", systemImage: "wifi.exclamationmark").font(Typography.caption)
                .foregroundStyle(colors.warning)
        }
    }
}

// MARK: - Interests

struct InterestsScene: View {
    let viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors

    private let columns = [GridItem(.flexible(), spacing: Spacing.sm), GridItem(.flexible(), spacing: Spacing.sm)]

    var body: some View {
        PromptScene(viewModel: viewModel) {
            Text("Pick as many as you like. It shapes what you see first.")
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            LazyVGrid(columns: columns, spacing: Spacing.sm) {
                ForEach(GoalCategory.interestOptions) { category in
                    InterestCard(category: category, isSelected: viewModel.interests.contains(category)) {
                        viewModel.toggleInterest(category)
                    }
                    .accessibilityIdentifier("onboarding.interest.\(category.rawValue)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.interests")
    }
}

private struct InterestCard: View {
    let category: GoalCategory
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                IconBadge(systemImage: category.symbolName, tint: category.badgeTint, size: 38, isSelected: isSelected)
                Text(category.displayName)
                    .font(Typography.bodyEmphasis)
                    .foregroundStyle(isSelected ? colors.textOnSelected : colors.textPrimary)
                    // A single word shrinks to fit rather than breaking with a hyphen.
                    .lineLimit(category.displayName.contains(" ") ? 2 : 1)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(Spacing.sm + Spacing.xxs)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(isSelected ? colors.selected : colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                isSelected ? Color.clear : colors.border,
                lineWidth: Size.hairline
            ))
            .rotationEffect(.degrees(isSelected && !reduceMotion ? -1.2 : 0))
            .animation(Motion.snappy(reduceMotion: reduceMotion), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.displayName)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - First goal and commitment

struct FirstGoalScene: View {
    @Bindable var viewModel: OnboardingViewModel
    let openEditor: () -> Void
    @State private var showsAll = false
    @Environment(\.colors) private var colors

    var body: some View {
        PromptScene(viewModel: viewModel) {
            if let suggestion = viewModel.suggestion {
                commitment(suggestion)
            } else if let goal = viewModel.goal, !viewModel.isChangingGoal {
                saved(goal)
            } else {
                if let goal = viewModel.goal {
                    // Picking again: the saved goal stays until a replacement is confirmed.
                    Button("Keep “\(goal.title)”") { viewModel.keepGoal() }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("onboarding.goal.keep")
                }
                picker
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.firstGoal")
    }

    /// A handful to start with, so typing your own is never a scroll away.
    private var shownSuggestions: [GoalSuggestion] {
        showsAll ? viewModel.suggestions : Array(viewModel.suggestions.prefix(4))
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ForEach(shownSuggestions) { suggestion in
                Button { viewModel.choose(suggestion) } label: {
                    HStack(spacing: Spacing.md) {
                        IconBadge(systemImage: suggestion.category.symbolName, tint: suggestion.category.badgeTint, size: 40)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(suggestion.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                                .multilineTextAlignment(.leading)
                            Text("Start with \(suggestion.summary(for: suggestion.suggested))")
                                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                        colors.border,
                        lineWidth: Size.hairline
                    ))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.goal.suggestion.\(suggestion.id)")
            }
            if !showsAll, viewModel.suggestions.count > shownSuggestions.count {
                Button("More ideas") { showsAll = true }
                    .buttonStyle(.plain)
                    .font(Typography.footnote)
                    .foregroundStyle(colors.accentStrong)
                    .frame(minHeight: Size.minimumTouchTarget)
                    .accessibilityIdentifier("onboarding.goal.more.ideas")
            }
            Text("Or in your own words").font(Typography.label).foregroundStyle(colors.textTertiary)
                .padding(.top, Spacing.xs)
            HStack(spacing: Spacing.sm) {
                InItTextField("I want to…", text: $viewModel.customGoalTitle, systemImage: "pencil", identifier: "onboarding.goal.custom")
                Button {
                    Task { await viewModel.proposeCustomGoal() }
                } label: { Image(systemName: "arrow.right") }
                    .buttonStyle(RoundIconButtonStyle(.primary))
                    .disabled(viewModel.customGoalTitle.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.isWorking)
                    .accessibilityLabel("Shape this goal")
                    .accessibilityIdentifier("onboarding.goal.custom.go")
            }
            Button("Set every detail myself", action: openEditor)
                .buttonStyle(.plain)
                .font(Typography.footnote)
                .foregroundStyle(colors.accentStrong)
                .frame(minHeight: Size.minimumTouchTarget)
                .accessibilityIdentifier("onboarding.goal.editor")
        }
    }

    private func commitment(_ suggestion: GoalSuggestion) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Card(style: .tinted) {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    HStack(spacing: Spacing.md) {
                        IconBadge(systemImage: suggestion.category.symbolName, tint: suggestion.category.badgeTint)
                        Text(suggestion.title).font(Typography.title3).foregroundStyle(colors.textPrimary)
                    }
                    HStack(spacing: Spacing.md) {
                        if suggestion.isAdjustable {
                            Button { viewModel.stepCommitment(-1) } label: { Image(systemName: "minus") }
                                .buttonStyle(RoundIconButtonStyle(.soft))
                                .disabled(viewModel.commitment <= (suggestion.options.first ?? 0))
                                .accessibilityLabel("Less")
                                .accessibilityIdentifier("onboarding.goal.less")
                        }
                        Text(suggestion.summary(for: viewModel.commitment))
                            .font(Typography.title2)
                            .foregroundStyle(colors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("onboarding.goal.summary")
                        if suggestion.isAdjustable {
                            Button { viewModel.stepCommitment(1) } label: { Image(systemName: "plus") }
                                .buttonStyle(RoundIconButtonStyle(.soft))
                                .disabled(viewModel.commitment >= (suggestion.options.last ?? 0))
                                .accessibilityLabel("More")
                                .accessibilityIdentifier("onboarding.goal.more")
                        }
                    }
                    if suggestion.isAdjustable, suggestion.options.count > 2 {
                        Slider(
                            value: Binding(
                                get: { Double(suggestion.options.firstIndex(of: viewModel.commitment) ?? 0) },
                                set: { index in
                                    let current = suggestion.options.firstIndex(of: viewModel.commitment) ?? 0
                                    viewModel.stepCommitment(Int(index) - current)
                                }
                            ),
                            in: 0 ... Double(suggestion.options.count - 1),
                            step: 1
                        )
                        .tint(colors.accentStrong)
                        .accessibilityLabel("Commitment")
                        .accessibilityValue(suggestion.summary(for: viewModel.commitment))
                        .accessibilityIdentifier("onboarding.goal.commitmentSlider")
                    }
                    Text("Private to you until you choose to share it. You can change any of this later.")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
            // Accepting is the main button at the bottom of the screen.
            Button("Pick something else") { viewModel.clearSuggestion() }
                .buttonStyle(.inIt(.tertiary, fullWidth: true))
                .accessibilityIdentifier("onboarding.goal.back")
        }
    }

    private func saved(_ goal: Goal) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Card(style: .selected) {
                HStack(spacing: Spacing.md) {
                    IconBadge(systemImage: goal.category.symbolName, tint: .neutral)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(goal.title).font(Typography.headline)
                        Text(ProgressFormatter.target(goal)).font(Typography.footnote)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill").font(.title3)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("onboarding.goal.saved")
            Button("Change it") { viewModel.changeGoal() }
                .buttonStyle(.inItTertiary)
                .accessibilityIdentifier("onboarding.goal.change")
        }
    }
}

// MARK: - How to grow

struct ParticipationScene: View {
    let viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors

    var body: some View {
        PromptScene(viewModel: viewModel) {
            ForEach(ParticipationPreference.allCases, id: \.self) { option in
                Button { viewModel.choose(option) } label: {
                    card(option)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.title(option)). \(Self.detail(option))")
                .accessibilityAddTraits(viewModel.participation == option ? [.isSelected] : [])
                .accessibilityIdentifier("onboarding.participation.\(option.rawValue)")
            }
            Text("Whatever you pick, nothing is shared and nobody is invited unless you choose to. You can change this any time.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.participation")
    }

    static func title(_ option: ParticipationPreference) -> String {
        switch option {
        case .independently: "Grow on my own"
        case .withFriends: "Grow with friends"
        case .findCommunity: "Find my people"
        }
    }

    static func detail(_ option: ParticipationPreference) -> String {
        switch option {
        case .independently: "Start with personal goals and Milo."
        case .withFriends: "Create a circle or invite friends when you're ready."
        case .findCommunity: "Discover communities around your interests and goals."
        }
    }

    private func card(_ option: ParticipationPreference) -> some View {
        let isSelected = viewModel.participation == option
        return HStack(spacing: Spacing.md) {
            ParticipationArt(option: option, style: viewModel.style)
                .frame(width: 104, height: 76)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(Self.title(option)).font(Typography.headline)
                Text(Self.detail(option)).font(Typography.footnote)
                    .foregroundStyle(isSelected ? colors.textOnSelected.opacity(0.85) : colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? colors.textOnSelected : colors.textTertiary)
        }
        .foregroundStyle(isSelected ? colors.textOnSelected : colors.textPrimary)
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? colors.selected : colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
            isSelected ? Color.clear : colors.border,
            lineWidth: Size.hairline
        ))
    }
}

/// The little picture on each choice: one Milo, a pod of friends, or a couple of pods.
/// The other peas are illustrations, drawn in fixed sample looks; they are not people.
struct ParticipationArt: View {
    let option: ParticipationPreference
    let style: MiloStyle

    private var me: PodMember {
        PodMember(id: "you", name: "You", style: style, isViewer: true)
    }

    var body: some View {
        switch option {
        case .independently:
            MiloAvatarView(state: .happy, size: 54, style: style, animated: false, grounded: true)
        case .withFriends:
            PodView(members: [OnboardingSamples.members[0], me, OnboardingSamples.members[1]], animated: false, width: 104)
        case .findCommunity:
            VStack(spacing: -Spacing.xs) {
                PodView(members: Array(OnboardingSamples.members.prefix(3)), style: .sky, animated: false, width: 76)
                    .offset(x: -14)
                PodView(members: [OnboardingSamples.members[2], me, OnboardingSamples.members[3]], style: .plum, animated: false, width: 76)
                    .offset(x: 14)
            }
        }
    }
}

// MARK: - Ready

struct ReadyScene: View {
    let viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    var body: some View {
        HeroScene {
            HeroTitle("Look what we’ve started", alignment: .center)
            SpeechBubble(viewModel.line, tail: .bottom, emphasized: true)
                .id(viewModel.line)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .accessibilityIdentifier("onboarding.milo.line")
            ZStack(alignment: .bottom) {
                OnboardingVine(scene: .ready, interests: viewModel.interests, hasGoal: viewModel.goal != nil, isScene: true)
                    .padding(.bottom, Spacing.sm)
                MiloAvatarView(state: viewModel.animator.state, size: Size.miloStage, grounded: true)
                    .accessibilityLabel("Your Milo")
                    .padding(.bottom, Spacing.md)
            }
            if let goal = viewModel.goal {
                Card {
                    HStack(spacing: Spacing.md) {
                        IconBadge(systemImage: goal.category.symbolName, tint: goal.category.badgeTint)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Your first goal").eyebrowStyle().foregroundStyle(colors.textTertiary)
                            Text(goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                            Text(ProgressFormatter.target(goal)).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("onboarding.ready.goal")
            } else {
                Text("No goal yet, and that's fine. Add one from Today whenever something comes to mind.")
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
            }
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.line)
        .task {
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 1.9))
            guard !Task.isCancelled, viewModel.dialogueIndex == 0 else { return }
            viewModel.advanceDialogue()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.ready")
    }
}

// MARK: - Shared

/// Fixed sample looks for onboarding illustrations. Not people: nothing here stands for a real or
/// fictional user, and none of it is stored.
enum OnboardingSamples {
    static let members: [PodMember] = [
        PodMember(id: "sample-glasses", name: "Example", style: MiloStyle(colorID: "peach", accessoryID: "glasses")),
        PodMember(id: "sample-beanie", name: "Example", style: MiloStyle(colorID: "sky", hatID: "beanie")),
        PodMember(id: "sample-headphones", name: "Example", style: MiloStyle(colorID: "lilac", accessoryID: "headphones")),
        PodMember(id: "sample-bow", name: "Example", style: MiloStyle(colorID: "butter", accessoryID: "bow")),
    ]
}

extension GoalCategory {
    /// The soft colour behind this category's icon. Purely decorative.
    var badgeTint: BadgeTint {
        switch self {
        case .fitness, .sports: .butter
        case .education, .reading, .career: .sky
        case .programming, .technology, .personalProjects: .lavender
        case .creative, .music, .hobby, .relationships: .coral
        case .finance, .other: .green
        case .sleep, .wellness, .habitReduction, .recovery: .mint
        }
    }
}
