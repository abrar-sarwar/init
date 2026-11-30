import InItCore
import InItDesignSystem
import SwiftUI

/// Profile → interests → first goal → meet Milo → how you want to start.
@MainActor
public struct OnboardingFlowView: View {
    enum Step: Int, CaseIterable { case profile, interests, firstGoal, milo, participation }

    @Bindable private var session: SessionController
    private let dependencies: AppDependencies
    @State private var step: Step = .profile
    @State private var handle = ""
    @State private var displayName = ""
    @State private var handleStatus: HandleStatus = .idle
    @State private var interests: Set<GoalCategory> = []
    @State private var createdGoal: Goal?
    @State private var participation: ParticipationPreference?
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var useProviderPhoto = true
    @State private var prefilled = false
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum HandleStatus: Equatable { case idle, checking, available, taken, invalid }

    public init(session: SessionController, dependencies: AppDependencies) {
        _session = Bindable(session)
        self.dependencies = dependencies
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    switch step {
                    case .profile: profileStep
                    case .interests: interestsStep
                    case .firstGoal: goalStep
                    case .milo: miloStep
                    case .participation: participationStep
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(step)
                .transition(.opacity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(colors.background.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.onboarding")
        .task(id: handle) { await checkHandle() }
        .onAppear {
            // Offer what the identity provider already knows; everything stays editable.
            guard !prefilled, let hint = session.identityHint else { return }
            prefilled = true
            if displayName.isEmpty {
                displayName = hint.displayName ?? ""
            }
            if handle.isEmpty {
                handle = hint.suggestedHandle ?? ""
            }
        }
    }

    // MARK: Steps

    private var header: some View {
        HStack {
            if step != .profile {
                Button { go(back: true) } label: { Image(systemName: "chevron.left").font(.body.weight(.semibold)) }
                    .buttonStyle(.plain).foregroundStyle(colors.textSecondary)
                    .accessibilityLabel("Back")
            }
            Spacer()
            StepDots(count: Step.allCases.count, current: step.rawValue)
            Spacer()
            if step != .profile {
                Color.clear.frame(width: 20, height: 1)
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.md)
    }

    private var profileStep: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            title("Let's set you up", subtitle: "How should people know you?")
            HStack(spacing: Spacing.lg) {
                Avatar(initials: initials, url: useProviderPhoto ? session.identityHint?.avatarURL : nil, size: 72)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(displayName.isEmpty ? "Your name" : displayName).font(Typography.headline)
                    Text(handle.isEmpty ? "@username" : "@\(handle)").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                }
            }
            InItTextField("Display name", text: $displayName, systemImage: "person", identifier: "onboarding.displayName")
            VStack(alignment: .leading, spacing: Spacing.xs) {
                InItTextField("Username", text: $handle, systemImage: "at", identifier: "onboarding.handle").plainTextField()
                    .onChange(of: handle) { _, new in
                        handle = new.lowercased().filter { "abcdefghijklmnopqrstuvwxyz0123456789_.".contains($0) }
                    }
                handleHint
            }
            if let hint = session.identityHint {
                if hint.avatarURL != nil {
                    Toggle("Use my \(hint.provider.displayName) photo", isOn: $useProviderPhoto).font(Typography.body)
                        .tint(colors.accentStrong)
                        .accessibilityIdentifier("onboarding.useProviderPhoto")
                }
                if let email = hint.email {
                    Label("Signed in as \(email)", systemImage: "checkmark.seal").font(Typography.caption)
                        .foregroundStyle(colors.textTertiary)
                        .accessibilityIdentifier("onboarding.signedInAs")
                }
            }
        }
    }

    @ViewBuilder private var handleHint: some View {
        switch handleStatus {
        case .idle: Text("3–20 characters: letters, numbers, _ or .").font(Typography.caption).foregroundStyle(colors.textTertiary)
        case .checking: Text("Checking…").font(Typography.caption).foregroundStyle(colors.textTertiary)
        case .available: Label("Available", systemImage: "checkmark.circle.fill").font(Typography.caption).foregroundStyle(colors.success)
        case .taken: Label("Already taken", systemImage: "xmark.circle.fill").font(Typography.caption).foregroundStyle(colors.danger)
        case .invalid: Label("Use 3–20 letters, numbers, _ or .", systemImage: "exclamationmark.circle").font(Typography.caption)
            .foregroundStyle(colors.warning)
        }
    }

    private var interestsStep: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            title("What are you into?", subtitle: "Pick a few. This shapes Explore and Milo's suggestions.")
            FlowLayout(spacing: Spacing.sm) {
                ForEach(GoalCategory.interestOptions) { category in
                    SelectableChip(category.displayName, systemImage: category.symbolName, isSelected: interests.contains(category)) {
                        if interests.contains(category) {
                            interests.remove(category)
                        } else {
                            interests.insert(category)
                        }
                    }
                    .accessibilityIdentifier("onboarding.interest.\(category.rawValue)")
                }
            }
            .hapticOnChange(interests.count)
        }
    }

    private var goalStep: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            title(
                "Your first goal",
                subtitle: createdGoal == nil ? "Small, specific and yours. You can add more later." : "Nice. You can edit this any time."
            )
            if let goal = createdGoal {
                Card(tinted: true) {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: goal.category.symbolName).font(.title2).foregroundStyle(colors.accentStrong)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(goal.title).font(Typography.headline)
                            Text(ProgressFormatter.target(goal)).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.success)
                    }
                }
                Button("Change it") { createdGoal = nil }.buttonStyle(.inItTertiary)
            } else {
                GoalEditorView(
                    viewModel: GoalEditorViewModel(dependencies: dependencies, category: interests.first),
                    embedded: true
                ) { goal in
                    createdGoal = goal
                }
                .padding(.horizontal, -Spacing.screenMargin)
            }
        }
    }

    private var miloStep: some View {
        VStack(spacing: Spacing.lg) {
            MiloAvatarView(expression: .happy, size: 140).padding(.top, Spacing.lg)
            title("Meet Milo", subtitle: nil, centered: true)
            Text(
                "Milo notices your patterns, cheers you on, and helps you plan. Milo suggests; you decide. Nothing changes without your okay."
            )
            .font(Typography.body).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
            HStack(spacing: Spacing.sm) {
                Chip("Encouraging", systemImage: "hand.thumbsup")
                Chip("Honest", systemImage: "checkmark.seal")
                Chip("Never judgy", systemImage: "heart")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var participationStep: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            title("How do you want to start?", subtitle: "You can change this any time.")
            ForEach(ParticipationPreference.allCases, id: \.self) { option in
                Button { participation = option } label: {
                    Card(tinted: participation == option) {
                        HStack(spacing: Spacing.md) {
                            Image(systemName: symbol(for: option)).font(.title2).foregroundStyle(colors.accentStrong).frame(width: 32)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(option.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                                Text(option.detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            }
                            Spacer()
                            Image(systemName: participation == option ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(colors.accentStrong)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.participation.\(option.rawValue)")
            }
            if let errorMessage {
                NoticeBanner(errorMessage, kind: .error)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            Button {
                Task { await next() }
            } label: {
                HStack {
                    if isSaving {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text(step == .participation ? "Let's go" : step == .firstGoal && createdGoal == nil ? "Skip for now" : "Continue")
                }
            }
            .buttonStyle(.inIt(step == .firstGoal && createdGoal == nil ? .tertiary : .primary, fullWidth: true))
            .disabled(!canContinue || isSaving)
            .accessibilityIdentifier("onboarding.continue")
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.md)
        .background(colors.background)
    }

    // MARK: Logic

    private var initials: String {
        let parts = displayName.split(separator: " ").prefix(2).compactMap(\.first)
        return parts.isEmpty ? "?" : parts.map { String($0).uppercased() }.joined()
    }

    private var canContinue: Bool {
        switch step {
        case .profile: !displayName.trimmingCharacters(in: .whitespaces).isEmpty && handleStatus == .available
        case .interests: !interests.isEmpty
        case .firstGoal, .milo: true
        case .participation: participation != nil
        }
    }

    private func symbol(for option: ParticipationPreference) -> String {
        switch option {
        case .independently: "figure.walk"
        case .withFriends: "person.2"
        case .findCommunity: "person.3"
        }
    }

    private func title(_ text: String, subtitle: String?, centered: Bool = false) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: Spacing.xs) {
            Text(text).font(Typography.display).foregroundStyle(colors.textPrimary)
            if let subtitle {
                Text(subtitle).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    private func checkHandle() async {
        guard !handle.isEmpty else { handleStatus = .idle
            return
        }
        guard UserProfile.isValidHandle(handle) else { handleStatus = .invalid
            return
        }
        handleStatus = .checking
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let available = await (try? dependencies.profiles.isHandleAvailable(handle, excluding: dependencies.currentUserID)) ?? false
        handleStatus = available ? .available : .taken
    }

    private func go(back: Bool) {
        guard let next = Step(rawValue: step.rawValue + (back ? -1 : 1)) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { step = next }
    }

    private func next() async {
        if step == .participation {
            await finish()
        } else {
            go(back: false)
        }
    }

    private func finish() async {
        isSaving = true
        defer { isSaving = false }
        let profile = UserProfile(
            id: dependencies.currentUserID,
            handle: handle,
            displayName: displayName.trimmingCharacters(in: .whitespaces),
            avatarURL: useProviderPhoto ? session.identityHint?.avatarURL : nil,
            interests: Array(interests),
            participation: participation,
            onboardingCompletedAt: Date()
        )
        do {
            try await session.updateProfile(profile)
            await session.completeOnboarding(with: profile)
        } catch {
            errorMessage = "Couldn't save your profile. Please try again."
        }
    }
}

/// Wrapping layout for chips. Reports the size it actually uses: answering an unbounded width
/// proposal with an infinite width corrupts the layout of everything around it.
public struct FlowLayout: Layout {
    private let spacing: CGFloat
    public init(spacing: CGFloat = 8) {
        self.spacing = spacing
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widest, height: y + rowHeight), origins)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let limit = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? .greatestFiniteMagnitude
        return arrange(maxWidth: limit, subviews: subviews).size
    }

    public func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let origins = arrange(maxWidth: bounds.width, subviews: subviews).origins
        for (view, origin) in zip(subviews, origins) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }
}

#if os(iOS)
    #Preview("Onboarding") {
        OnboardingFlowView(session: SessionController(dependencies: .preview), dependencies: .preview).theme(.matcha)
    }
#endif
