import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

// MARK: - Meet Milo

/// Milo's hello after sign-in, for builds and previews that start onboarding here. The welcome
/// screen does this for everyone else.
struct MeetMiloScene: View {
    let viewModel: OnboardingViewModel

    var body: some View {
        OnboardingPage("Good things grow together.", subtitle: "A few questions, and we'll plant your first goal.") {
            EmptyView()
        }
        .contentShape(Rectangle())
        .onTapGesture { viewModel.advanceDialogue() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.meetMilo")
    }
}

// MARK: - Name

struct NameScene: View {
    @Bindable var viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors
    @FocusState private var focused: Bool

    var body: some View {
        OnboardingPage("What should I call you?", subtitle: "Just your first name is fine. You can change it later.", bottomAligned: true) {
            NameTag(name: viewModel.displayName)
            InItTextField("Your name", text: $viewModel.displayName, systemImage: "person", identifier: "onboarding.displayName")
                .focused($focused)
                .submitLabel(.continue)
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
        .task {
            // The keyboard comes up by itself once the page has arrived, so the question is ready to answer.
            try? await Task.sleep(for: .milliseconds(900))
            if viewModel.displayName.isEmpty {
                focused = true
            }
        }
        .task(id: viewModel.displayName) {
            // React once typing pauses, not on every letter.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            viewModel.nameSettled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.name")
    }
}

/// A "HELLO my name is" sticker that fills in as the name is typed, written in Milo's hand.
struct NameTag: View {
    let name: String
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private var shown: String {
        let first = name.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "…" : first
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Text("HELLO").font(Typography.title3.weight(.black)).tracking(3)
                Text("my name is").font(Typography.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xs)
            .background(Color(red: 0.84, green: 0.33, blue: 0.27))
            Text(shown)
                .font(Typography.scriptDisplay)
                .foregroundStyle(Color(red: 0.16, green: 0.2, blue: 0.15))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, minHeight: 62)
                .contentTransition(.interpolate)
                .background(Color(red: 0.99, green: 0.98, blue: 0.95))
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .frame(maxWidth: 240)
        .rotationEffect(.degrees(-3))
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.7), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Name tag: \(shown == "…" ? "empty" : shown)")
        .accessibilityIdentifier("onboarding.nameTag")
    }
}

/// The username, on its own screen: checked as it is typed, so a taken or invalid one is caught
/// before moving on. Nothing else is asked for here: no photo, no biography.
struct UsernameScene: View {
    @Bindable var viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors

    var body: some View {
        OnboardingPage("Pick a username", subtitle: "It's how friends find you. You can change it later.", bottomAligned: true) {
            // How friends will see you: updates as the username changes.
            HStack(spacing: Spacing.md) {
                Avatar(initials: viewModel.initials, url: viewModel.avatarURL, size: 56)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(viewModel.displayName).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text(viewModel.handle.isEmpty ? "@username" : "@\(viewModel.handle)")
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                        .contentTransition(.interpolate)
                }
                Spacer(minLength: 0)
                Image(systemName: "person.2.fill").foregroundStyle(colors.textTertiary).accessibilityHidden(true)
            }
            .padding(Spacing.md)
            .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
            .animation(.snappy, value: viewModel.handle)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                "Your profile preview: \(viewModel.displayName), \(viewModel.handle.isEmpty ? "no username yet" : "username " + viewModel.handle)"
            )
            VStack(alignment: .leading, spacing: Spacing.xs) {
                InItTextField("Username", text: $viewModel.handle, systemImage: "at", identifier: "onboarding.handle").plainTextField()
                handleHint
            }
        }
        .task(id: viewModel.handle) { await viewModel.checkHandle() }
        .onChange(of: viewModel.handle) { _, _ in viewModel.sanitizeHandle() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.username")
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

/// "What do you want to grow?": an illustrated collection, nine to start and the rest a tap away.
///
/// Each pick grows a leaf on the plant above (the garden is computed from the selection, so a
/// removed pick takes exactly its own leaf away), the illustration plays its own short reaction,
/// and Milo answers with a gesture. Picking quickly is never held up by an animation.
struct InterestsScene: View {
    let viewModel: OnboardingViewModel
    @State private var showsMore = false
    @Environment(\.colors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 2 : 3
        return Array(repeating: GridItem(.flexible(), spacing: Spacing.xs, alignment: .top), count: count)
    }

    private var shown: [GoalCategory] {
        // Anything already picked from the longer list stays visible.
        let extra = showsMore ? OnboardingArt.more : OnboardingArt.more.filter(viewModel.interests.contains)
        return OnboardingArt.featured + extra
    }

    var body: some View {
        OnboardingPage("What do you want to grow?", subtitle: "Pick the things you want to work on. Milo will grow alongside you.") {
            // The count and the rest of the collection sit above the tiles, so neither is ever
            // below the fold.
            HStack(alignment: .center) {
                Text(countLine).font(Typography.label).tracking(Typography.eyebrowTracking)
                    .foregroundStyle(viewModel.interests.isEmpty ? colors.textTertiary : colors.accentStrong)
                    .accessibilityIdentifier("onboarding.interest.count")
                Spacer(minLength: 0)
                if !showsMore, !OnboardingArt.more.allSatisfy(viewModel.interests.contains) {
                    Button {
                        withAnimation(.snappy) { showsMore = true }
                    } label: {
                        Label("\(OnboardingArt.more.count) more", systemImage: "plus")
                            .font(Typography.footnote.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(colors.accentStrong)
                    .frame(minHeight: Size.minimumTouchTarget)
                    .accessibilityLabel("More to grow")
                    .accessibilityIdentifier("onboarding.interest.more")
                }
            }
            LazyVGrid(columns: columns, spacing: Spacing.sm) {
                ForEach(Array(shown.enumerated()), id: \.element) { index, category in
                    InterestTile(
                        category: category,
                        isSelected: viewModel.interests.contains(category),
                        lean: index.isMultiple(of: 2) ? -1 : 1
                    ) {
                        viewModel.toggleInterest(category)
                    }
                    .accessibilityIdentifier("onboarding.interest.\(category.rawValue)")
                }
            }
            Text("You can change these any time from your profile.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.interests")
    }

    private var countLine: String {
        switch viewModel.interests.count {
        case 0: "NONE PICKED YET"
        case 1: "1 PICKED"
        default: "\(viewModel.interests.count) PICKED"
        }
    }
}

/// One interest: its illustration on a small mound of paper, and its name.
///
/// Not a card. The selected state is shown three ways at once (the paper fills with the
/// interest's colour, a small leaf tag appears, the label turns bold), so it never relies on colour.
private struct InterestTile: View {
    let category: GoalCategory
    let isSelected: Bool
    /// Neighbouring tiles tilt their paper opposite ways, so the collection reads hand-placed.
    let lean: Double
    let action: () -> Void
    @State private var reactions = 0
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private var accent: Color {
        OnboardingArt.accent(for: category).color.color
    }

    var body: some View {
        Button {
            if !isSelected {
                reactions += 1
            }
            action()
        } label: {
            VStack(spacing: Spacing.xxs) {
                ZStack(alignment: .topTrailing) {
                    // A torn-paper blob behind the drawing, filled in when picked.
                    PaperBlob(seed: GoalCategory.allCases.firstIndex(of: category) ?? 0)
                        .fill(isSelected ? accent.opacity(0.28) : colors.backgroundSoft)
                        .overlay(PaperBlob(seed: GoalCategory.allCases.firstIndex(of: category) ?? 0)
                            .stroke(isSelected ? accent : Color.clear, lineWidth: 2))
                        .rotationEffect(.degrees(lean * 3))
                        .frame(width: 86, height: 74)
                    reactingArt
                        .frame(width: 86, height: 74)
                    if isSelected {
                        LeafTag(color: accent)
                            .offset(x: 2, y: -2)
                            .transition(.scale(scale: 0.3, anchor: .bottomLeading).combined(with: .opacity))
                    }
                }
                Text(OnboardingArt.label(category))
                    .font(isSelected ? Typography.subheadline.weight(.bold) : Typography.subheadline)
                    .foregroundStyle(isSelected ? colors.textPrimary : colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.22), value: isSelected)
        .accessibilityLabel(OnboardingArt.label(category))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityHint(isSelected ? "Picked. Double-tap to remove." : "")
    }

    /// The illustration plays its reaction once per pick. A quick second tap starts it again from
    /// the beginning instead of waiting.
    @ViewBuilder private var reactingArt: some View {
        if reduceMotion {
            InterestArt(category.rawValue, phase: 0, size: 58)
        } else {
            InterestArt(category.rawValue, phase: 0, size: 58)
                .keyframeAnimator(initialValue: 0.0, trigger: reactions) { _, phase in
                    InterestArt(category.rawValue, phase: phase, size: 58)
                } keyframes: { _ in
                    LinearKeyframe(0.0, duration: 0.01)
                    SpringKeyframe(1.0, duration: 0.55, spring: .snappy)
                }
                .scaleEffect(isSelected ? 1.04 : 1)
        }
    }
}

/// A soft, slightly uneven paper shape. Different for each interest so no two tiles match.
private struct PaperBlob: Shape {
    let seed: Int

    func path(in rect: CGRect) -> Path {
        let wobble: [CGFloat] = (0 ..< 8).map { index in
            let value = sin(Double(seed * 7 + index * 13)) * 0.06
            return 1 + CGFloat(value)
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var points: [CGPoint] = []
        for index in 0 ..< 8 {
            let angle = Double(index) / 8 * 2 * .pi
            points.append(CGPoint(
                x: center.x + cos(angle) * rect.width / 2 * wobble[index] * 0.94,
                y: center.y + sin(angle) * rect.height / 2 * wobble[index] * 0.94
            ))
        }
        var path = Path()
        for index in 0 ..< 8 {
            let current = points[index]
            let next = points[(index + 1) % 8]
            let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
            if index == 0 {
                path.move(to: CGPoint(x: (points[7].x + current.x) / 2, y: (points[7].y + current.y) / 2))
            }
            path.addQuadCurve(to: mid, control: current)
        }
        path.closeSubpath()
        return path
    }
}

/// The small leaf that marks a picked interest: the same leaf it grows on the plant.
private struct LeafTag: View {
    let color: Color

    var body: some View {
        ZStack {
            LeafShape().fill(GardenPalette.leaves[0].color).overlay(LeafShape().stroke(GardenPalette.stem.color, lineWidth: 1.2))
                .frame(width: 22, height: 12)
                .rotationEffect(.degrees(-30))
            Image(systemName: "checkmark").font(.system(size: 8, weight: .black)).foregroundStyle(GardenPalette.ink.color)
                .offset(x: 1, y: 1)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - First goal

/// Choosing a first goal feels like making a commitment: pick (or say) one thing, set how much and
/// on which days, and watch it planted. Milo waters the plant and a bud appears when it's saved.
struct FirstGoalScene: View {
    @Bindable var viewModel: OnboardingViewModel
    let openEditor: () -> Void
    @State private var showsAll = false
    @Environment(\.colors) private var colors

    var body: some View {
        Group {
            if let suggestion = viewModel.suggestion {
                commitment(suggestion)
            } else {
                picker
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.firstGoal")
    }

    // MARK: Picking

    /// A handful to start with, so typing your own is never a scroll away.
    private var shownSuggestions: [GoalSuggestion] {
        showsAll ? viewModel.unaddedSuggestions : Array(viewModel.unaddedSuggestions.prefix(4))
    }

    private var picker: some View {
        OnboardingPage("Choose what to plant", subtitle: "Pick as many as you like. Each one grows a pea.") {
            if !viewModel.goals.isEmpty {
                added
            }
            VStack(spacing: 0) {
                ForEach(shownSuggestions) { suggestion in
                    Button { viewModel.choose(suggestion) } label: {
                        HStack(spacing: Spacing.md) {
                            InterestArt(suggestion.category.rawValue, size: 40)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(suggestion.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                                    .multilineTextAlignment(.leading)
                                Text(Self.listNote(suggestion))
                                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right").font(.footnote.weight(.bold)).foregroundStyle(colors.accentStrong)
                        }
                        .padding(.vertical, Spacing.sm)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("onboarding.goal.suggestion.\(suggestion.id)")
                    Rectangle().fill(colors.border).frame(height: Size.hairline).accessibilityHidden(true)
                }
            }
            if !showsAll, viewModel.unaddedSuggestions.count > shownSuggestions.count {
                Button("More ideas") { showsAll = true }
                    .buttonStyle(.plain)
                    .font(Typography.footnote.weight(.semibold))
                    .foregroundStyle(colors.accentStrong)
                    .frame(minHeight: Size.minimumTouchTarget)
                    .accessibilityIdentifier("onboarding.goal.more.ideas")
            }
            HStack(spacing: Spacing.sm) {
                InItTextField(
                    "Or in your own words…",
                    text: $viewModel.customGoalTitle,
                    systemImage: "pencil",
                    identifier: "onboarding.goal.custom"
                )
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

    // MARK: Committing

    private func commitment(_ suggestion: GoalSuggestion) -> some View {
        OnboardingPage(suggestion.title, subtitle: subtitle(for: suggestion)) {
            switch suggestion.style {
            case let .streak(intro):
                streakExplainer(intro)
            case let .limit(question, _, _):
                Text(question).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    .accessibilityIdentifier("onboarding.goal.limitQuestion")
                amountStepper(suggestion)
                Text("Each day you check in if you stayed under it. Change it whenever you like.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            case .standard:
                amountStepper(suggestion)
                if viewModel.asksForRhythm {
                    RhythmPicker(viewModel: viewModel)
                } else {
                    Text("Counted over the whole week, on whichever days suit you.")
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
            }
            Text("Private to you until you choose to share it. Dates, reminders and tracking can be changed any time.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
            Button("Pick something else") { viewModel.clearSuggestion() }
                .buttonStyle(.inItTertiary)
                .accessibilityIdentifier("onboarding.goal.back")
        }
    }

    /// The line under a suggestion in the list.
    static func listNote(_ suggestion: GoalSuggestion) -> String {
        switch suggestion.style {
        case .streak: "A daily streak"
        case .limit: "Pick a daily limit"
        case .standard: "Start with \(suggestion.summary(for: suggestion.suggested))"
        }
    }

    private func subtitle(for suggestion: GoalSuggestion) -> String? {
        switch suggestion.style {
        case .streak: "A streak you keep every day."
        case .limit: nil
        case .standard: MiloScript.rhythmPrompt
        }
    }

    /// What a streak is, briefly and kindly. No amount and no days to choose.
    private func streakExplainer(_ intro: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(intro).font(Typography.headline).foregroundStyle(colors.textPrimary)
            Label("Check in each day you keep it going, and your streak grows.", systemImage: "flame.fill")
            Label("If a day isn't logged, the streak starts over. You can begin again right away.", systemImage: "arrow.counterclockwise")
            Label("Milo and your people will cheer every day you keep it going.", systemImage: "hands.clap.fill")
        }
        .font(Typography.subheadline)
        .foregroundStyle(colors.textSecondary)
        .padding(Spacing.md)
        .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.goal.streak")
    }

    private func amountStepper(_ suggestion: GoalSuggestion) -> some View {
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
        .padding(.vertical, Spacing.xs)
    }

    // MARK: Added

    /// What has been added so far: each a real goal and a pea in the garden. Tap one to change it,
    /// or take it back. Nothing here is a mock-up.
    private var added: some View {
        VStack(spacing: Spacing.xs) {
            ForEach(Array(viewModel.goals.enumerated()), id: \.element.id) { index, goal in
                HStack(spacing: Spacing.md) {
                    InterestArt(goal.category.rawValue, size: 40)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                        Text(viewModel.commitmentNotes[goal.id] ?? [ProgressFormatter.target(goal), OnboardingArt.rhythmNote(goal)]
                            .compactMap(\.self).joined(separator: " · "))
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Button { viewModel.editCommitment(goal.id) } label: { Image(systemName: "slider.horizontal.3") }
                        .buttonStyle(RoundIconButtonStyle(.soft))
                        .accessibilityLabel("Change \(goal.title)")
                        .accessibilityIdentifier("onboarding.goal.edit.\(index)")
                    Button { Task { await viewModel.removeCommitment(goal.id) } } label: { Image(systemName: "xmark") }
                        .buttonStyle(RoundIconButtonStyle(.soft))
                        .disabled(viewModel.isWorking)
                        .accessibilityLabel("Remove \(goal.title)")
                        .accessibilityIdentifier("onboarding.goal.remove.\(index)")
                }
                .padding(.vertical, Spacing.xs)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("onboarding.goal.row.\(index)")
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            if let track = viewModel.costumeTrack {
                CostumePreview(track: track)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: viewModel.goals.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.goal.saved")
    }
}

/// Which days a daily commitment is on. Not pushed toward every day: weekdays and a few days a
/// week are just as good a start.
private struct RhythmPicker: View {
    @Bindable var viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors

    private var weekdays: [(number: Int, letter: String, name: String)] {
        let calendar = Calendar.autoupdatingCurrent
        return (0 ..< 7).map { offset in
            let number = (calendar.firstWeekday - 1 + offset) % 7 + 1
            return (number, calendar.veryShortWeekdaySymbols[number - 1], calendar.weekdaySymbols[number - 1])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            FlowLayout(spacing: Spacing.xs) {
                ForEach(OnboardingViewModel.Rhythm.allCases) { rhythm in
                    SelectableChip(rhythm.title, isSelected: viewModel.rhythm == rhythm) { viewModel.rhythm = rhythm }
                        .accessibilityIdentifier("onboarding.rhythm.\(rhythm.rawValue)")
                }
            }
            switch viewModel.rhythm {
            case .everyDay:
                EmptyView()
            case .weekdays, .chosenDays:
                HStack(spacing: Spacing.xs) {
                    ForEach(weekdays, id: \.number) { day in
                        let isOn = viewModel.rhythmDays.contains(day.number)
                        Button { viewModel.toggleRhythmDay(day.number) } label: {
                            Text(day.letter)
                                .font(Typography.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget)
                                .foregroundStyle(isOn ? colors.textOnSelected : colors.textTertiary)
                                .background(isOn ? colors.selected : Color.clear, in: PeaBodyShape())
                                .overlay(PeaBodyShape().stroke(isOn ? Color.clear : colors.border, lineWidth: Size.hairline))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.name)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("onboarding.rhythm.day.\(day.number)")
                    }
                }
                Text("The other days are rest days. Nothing is expected on them.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
            case .everyFewDays:
                Stepper(value: $viewModel.rhythmInterval, in: 2 ... 7) {
                    Text("Every \(viewModel.rhythmInterval) days").font(Typography.body)
                }
                .accessibilityIdentifier("onboarding.rhythm.interval")
            }
        }
    }
}

/// The outfit a goal could earn one day, shown as something to look forward to. It is not given:
/// it takes 30 days of consistency, and says so.
private struct CostumePreview: View {
    let track: CostumeTrack
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.md) {
            MiloAvatarView(state: .proud, size: 46, style: MiloStyle(outfitID: track.outfitID), animated: false)
                .saturation(0.4)
                .opacity(0.8)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "lock.fill").font(.caption2.weight(.bold)).foregroundStyle(colors.textSecondary)
                        .padding(3).background(colors.background, in: Circle())
                }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Something to grow into").font(Typography.label).tracking(Typography.eyebrowTracking)
                    .foregroundStyle(colors.textTertiary)
                Text("\(track.name), after \(ConsistencyEngine.requiredDays) days of showing up.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.goal.costume")
    }
}

// MARK: - Ready

/// The end of the story: the whole garden in view, the pod on the vine, and the goal that's
/// actually saved. Nothing is awarded here; the costume and everything else is earned later.
struct ReadyScene: View {
    let viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    var body: some View {
        OnboardingPage("Look what we've grown.", subtitle: "Every big change starts with something small. Let's keep growing together.") {
            if !viewModel.goals.isEmpty {
                // The peas in the pod, named: every commitment, not only the first.
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(viewModel.goals.count == 1 ? "Your commitment" : "Your commitments")
                        .font(Typography.label).tracking(Typography.eyebrowTracking)
                        .foregroundStyle(colors.textTertiary)
                    ForEach(viewModel.goals) { goal in
                        HStack(spacing: Spacing.md) {
                            InterestArt(goal.category.rawValue, size: 36)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                                Text([ProgressFormatter.target(goal), OnboardingArt.rhythmNote(goal)].compactMap(\.self)
                                    .joined(separator: " · "))
                                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("onboarding.ready.goal")
            } else {
                Text("No goal yet, and that's fine. Add one from Today whenever something comes to mind.")
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
            if !viewModel.interests.isEmpty {
                // The leaves on the plant, named: what the person said they want to grow.
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Growing").font(Typography.label).tracking(Typography.eyebrowTracking)
                        .foregroundStyle(colors.textTertiary)
                    FlowLayout(spacing: Spacing.sm) {
                        ForEach(viewModel.interests, id: \.self) { interest in
                            HStack(spacing: Spacing.xxs) {
                                InterestArt(interest.rawValue, size: 30)
                                Text(OnboardingArt.label(interest)).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(.top, Spacing.xs)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("onboarding.ready.growing")
            }
        }
        .task {
            // Milo looks at what's grown, then turns to you.
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 1.6))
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
