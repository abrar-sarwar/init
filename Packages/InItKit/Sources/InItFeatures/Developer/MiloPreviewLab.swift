#if DEBUG
    import InItCore
    import InItDesignSystem
    import SwiftUI

    @MainActor
    struct MiloPreviewLab: View {
        @State private var animation: MiloAnimationState = .happy
        @State private var expression: MiloExpression?
        @State private var appearance = MiloAppearance.default
        @State private var flourish: MiloFlourish = .hop
        @State private var replay = 0
        @State private var animator = MiloAnimator(resting: .happy)
        @Environment(\.reducedMotionEnabled) private var reduceMotion
        @State private var scene: OnboardingScene = .meetMilo
        @State private var growLeaves = false

        var body: some View {
            Form {
                Section("Milo") {
                    MiloAvatarView(state: animator.state, size: Size.miloStage, style: MiloStyle(appearance))
                        .id(replay)
                        .miloFlourish(flourish, trigger: replay)
                        .frame(maxWidth: .infinity)
                    Picker("Expression", selection: $expression) {
                        Text("Use animation state").tag(nil as MiloExpression?)
                        ForEach(MiloExpression.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                    }
                    Picker("Animation state", selection: $animation) {
                        ForEach(MiloAnimationState.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .disabled(expression != nil)
                    ForEach([CosmeticSlot.bodyColor, .outfit, .hat, .accessory]) { slot in
                        Picker(slot.title, selection: Binding(get: { appearance[slot] }, set: { appearance[slot] = $0 })) {
                            ForEach(CosmeticCatalog.standard.items(in: slot)) { Text($0.name).tag($0.id) }
                        }
                    }
                    Picker("Flourish", selection: $flourish) {
                        ForEach([MiloFlourish.hop, .spin, .hatDrop, .adjustGlasses, .musicNotes, .confetti], id: \.self) {
                            Text($0.rawValue.capitalized).tag($0)
                        }
                    }
                    Button("Replay Milo animation") {
                        animator.rest(in: .idle)
                        animator.settle()
                        animator.react(expression?.animationState ?? animation)
                        replay += 1
                    }
                }
                Section("Character sheet") {
                    NavigationLink("Expressions, poses and outfits") { MiloCharacterSheet() }
                        .accessibilityIdentifier("developer.milo.sheet")
                }
                Section("Growing vine") {
                    OnboardingVine(
                        scene: scene,
                        interests: growLeaves ? [.fitness, .reading, .music, .sleep] : [],
                        hasGoal: scene.index >= OnboardingScene.firstGoal.index
                    )
                    Picker("Growth stage", selection: $scene) {
                        ForEach(OnboardingScene.allCases) { Text($0.previewTitle).tag($0) }
                    }
                    Toggle("Grow leaves", isOn: $growLeaves)
                    Button("Restart vine") {
                        scene = .meetMilo
                        growLeaves = false
                    }
                }
            }
            .navigationTitle("Milo Preview")
            .onChange(of: expression?.animationState ?? animation) { _, state in
                animator.rest(in: state)
                animator.settle()
            }
            .onChange(of: reduceMotion, initial: true) { _, enabled in animator.reduceMotion = enabled }
            .onDisappear { animator.settle() }
        }
    }

    private struct MiloCharacterSheet: View {
        @Environment(\.colors) private var colors
        private let columns = [GridItem(.adaptive(minimum: Size.miloStage - Spacing.md))]
        private let expressions: [MiloAnimationState] = [.idle, .happy, .curious, .focused, .sleepy, .proud, .excited]
        private let poses: [MiloAnimationState] = [.waving, .walking, .celebrating]
        private let outfits = ["gym", "scholar", "chef", "runner", "bookworm", "astronaut"]

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    SectionHeader("Default Milo")
                    MiloAvatarView(state: .idle, size: Size.miloStage, style: MiloStyle(.default), animated: false, grounded: true)
                        .frame(maxWidth: .infinity)
                    SectionHeader("Expressions")
                    moodGrid(expressions)
                    SectionHeader("Poses")
                    moodGrid(poses)
                    SectionHeader("Costume fit")
                    LazyVGrid(columns: columns, spacing: Spacing.md) {
                        ForEach(outfits, id: \.self) { id in
                            cell(
                                CosmeticCatalog.standard.item(.outfit, id)?.name ?? id,
                                state: .idle,
                                appearance: MiloAppearance(outfitID: id)
                            )
                        }
                    }
                }
                .padding(Spacing.screenMargin)
            }
            .navigationTitle("Milo character sheet")
            .background(colors.background)
            .accessibilityIdentifier("developer.milo.characterSheet")
        }

        private func moodGrid(_ moods: [MiloAnimationState]) -> some View {
            LazyVGrid(columns: columns, spacing: Spacing.md) {
                ForEach(moods) { mood in
                    cell(mood == .idle ? "Neutral" : mood.displayName, state: mood, appearance: .default)
                }
            }
        }

        private func cell(_ title: String, state: MiloAnimationState, appearance: MiloAppearance) -> some View {
            VStack(spacing: Spacing.sm) {
                MiloAvatarView(state: state, size: Size.miloRow + Spacing.md, style: MiloStyle(appearance), animated: state == .walking)
                Text(title).font(Typography.caption).foregroundStyle(colors.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(Spacing.sm)
        }
    }

    @MainActor
    struct PodPreviewLab: View {
        @State private var count = 3
        @State private var styleID: String?
        @State private var theme = Theme.matcha
        @State private var closed = false
        @State private var visibleCount = 3
        @State private var mood: PreviewMood = .calm
        @State private var replay = 0
        @State private var playEntrance = false
        @Environment(\.reducedMotionEnabled) private var reduceMotion

        private let looks: [MiloAppearance] = [
            MiloAppearance(colorID: "peach", accessoryID: "glasses"),
            MiloAppearance(colorID: "sky", hatID: "beanie"),
            MiloAppearance(colorID: "lilac", accessoryID: "headphones"),
            MiloAppearance(colorID: "butter", accessoryID: "bow"),
            MiloAppearance(colorID: "oat", outfitID: "explorer"),
            MiloAppearance(colorID: "berry", hatID: "flower"),
            MiloAppearance(colorID: "cocoa", outfitID: "scholar"),
            MiloAppearance(colorID: "matcha", outfitID: "gym"),
        ]

        private var seatCount: Int {
            count > PodLayout.maximumVisible ? PodLayout.representativeCount : count
        }

        private var members: [PodMember] {
            looks.prefix(visibleCount).enumerated().map { index, look in
                PodMember(id: "preview-\(index)", name: "Example Milo \(index + 1)", style: MiloStyle(look))
            }
        }

        var body: some View {
            Form {
                Section {
                    GeometryReader { geometry in
                        PodView(
                            members: members,
                            overflow: closed || visibleCount != seatCount ? 0 : count - seatCount,
                            style: PodStyle.resolve(id: styleID, themeID: theme.id),
                            mood: mood.podMood,
                            isClosed: closed,
                            width: geometry.size.width
                        )
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: Size.miloHero)
                    .id(mood == .calm ? 0 : replay)
                    Picker("Members", selection: $count) {
                        ForEach([1, 2, 3, 5, 8, 48], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Theme", selection: $theme) {
                        ForEach(Theme.builtIn) { Text($0.name).tag($0) }
                    }
                    Picker("Pod color", selection: $styleID) {
                        Text("Follow theme").tag(nil as String?)
                        ForEach(PodStyle.all) { Text($0.name).tag(Optional($0.id)) }
                    }
                } header: {
                    Text("Fictional members")
                } footer: {
                    Text("These Milos exist only in this preview.")
                }
                Section("Pod animation") {
                    Toggle("Pod closed", isOn: $closed.animation(Motion.standard(reduceMotion: reduceMotion)))
                        .disabled(playEntrance)
                    Picker("Celebration", selection: $mood) {
                        ForEach(PreviewMood.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .disabled(playEntrance)
                    Button("Replay celebration") {
                        closed = false
                        if mood == .calm {
                            mood = .collective
                        }
                        replay += 1
                    }
                    .disabled(playEntrance)
                    Button("Replay pod opening and arrivals") {
                        playEntrance = true
                        replay += 1
                    }
                }
            }
            .theme(theme)
            .navigationTitle("Shared Pod Preview")
            .onChange(of: count) { _, _ in
                playEntrance = false
                replay += 1
                visibleCount = seatCount
            }
            .task(id: replay) {
                guard playEntrance else { return }
                mood = .calm
                closed = true
                visibleCount = 0
                if !reduceMotion {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                guard !Task.isCancelled else { return }
                withAnimation(Motion.standard(reduceMotion: reduceMotion)) { closed = false }
                for number in 1 ... seatCount {
                    if !reduceMotion {
                        try? await Task.sleep(for: .milliseconds(170))
                    }
                    guard !Task.isCancelled else { return }
                    withAnimation(Motion.bouncy(reduceMotion: reduceMotion)) { visibleCount = number }
                }
                playEntrance = false
            }
        }
    }

    private enum PreviewMood: String, CaseIterable {
        case calm = "Calm"
        case individual = "Individual"
        case collective = "Collective"

        var podMood: PodMood {
            switch self {
            case .calm: .calm
            case .individual: .cheering(memberID: "preview-0")
            case .collective: .celebrating
            }
        }
    }
#endif
