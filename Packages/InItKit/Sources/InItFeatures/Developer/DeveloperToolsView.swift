#if DEBUG
    import InItCore
    import InItDesignSystem
    import InItFixtures
    import SwiftUI

    @MainActor
    struct DeveloperToolsView: View {
        let tracking: TrackingCoordinator
        @Environment(\.dismiss) private var dismiss
        @Environment(\.dynamicTypeSize) private var deviceTextSize
        @State private var launch: PreviewLaunch?
        @State private var dashboard: DashboardLaunch?
        @State private var health: PreviewHealthState = .notConnected
        @State private var appearance: PreviewAppearance = .system
        @State private var textSize: DynamicTypeSize?
        @State private var reduceMotion = false
        @State private var showWelcome = false
        @State private var confirmNativeHealth = false
        @State private var nativeHealthResult: String?
        @State private var requestingNativeHealth = false

        var body: some View {
            NavigationStack {
                Form {
                    Section("Onboarding") {
                        Button("Replay onboarding") { open(.meetMilo) }
                            .accessibilityIdentifier("developer.onboarding.replay")
                        NavigationLink("Jump to onboarding step") { stepList }
                        NavigationLink("Preview onboarding scenes") { scenePreviews }
                            .accessibilityIdentifier("developer.onboarding.scenes")
                        Button("Reset preview onboarding") { open(.meetMilo) }
                        Button("Preview onboarding completion") { open(.ready) }
                            .accessibilityIdentifier("developer.onboarding.completion")
                    }
                    Section {
                        Picker("Simulated state", selection: $health) {
                            ForEach(PreviewHealthState.allCases) { state in
                                Text(state.rawValue).tag(state)
                            }
                        }
                        .accessibilityIdentifier("developer.health.state")
                        Button("Preview Apple Health setup") { open(.appleHealth, health: health) }
                            .accessibilityIdentifier("developer.health.preview")
                        Button("Request real Apple Health access…") { confirmNativeHealth = true }
                            .disabled(requestingNativeHealth || tracking.isHealthAuthorizationFixture)
                        if let nativeHealthResult {
                            Text(nativeHealthResult).font(Typography.footnote)
                        }
                    } header: {
                        Text("Apple Health")
                    } footer: {
                        Text(
                            "Replay and previews always simulate Apple Health. Only real onboarding, or the request above, asks this device."
                        )
                    }
                    Section {
                        ForEach(TodayPreviewScenario.allCases) { scenario in
                            Button(scenario.rawValue) { dashboard = DashboardLaunch(today: scenario) }
                                .accessibilityIdentifier("developer.today.\(scenario)")
                        }
                    } header: {
                        Text("Today dashboard")
                    } footer: {
                        Text("Each preview is a disposable account on in-memory data. Health readings shown are labelled samples.")
                    }
                    Section("Circle overview") {
                        ForEach(CirclePreviewScenario.allCases) { scenario in
                            Button(scenario.rawValue) { dashboard = DashboardLaunch(circle: scenario) }
                                .accessibilityIdentifier("developer.circle.\(scenario)")
                        }
                    }
                    Section("Circle identity") {
                        NavigationLink("Preview circle pictures and editing") { CircleIdentityPreviewLab() }
                            .accessibilityIdentifier("developer.circleIdentity")
                    }
                    Section("Focus and matching") {
                        NavigationLink("Preview Focus 2.0 and goal matching") { FocusMatchingPreviewLab() }
                            .accessibilityIdentifier("developer.focuslab")
                    }
                    Section("Goal periods") {
                        NavigationLink("Preview goal periods and locking") { CommitmentPreviewList() }
                            .accessibilityIdentifier("developer.commitments")
                    }
                    Section("Notifications") {
                        NavigationLink("Preview every notification level") { NotificationDemoLab() }
                    }
                    Section("Milo and pods") {
                        NavigationLink("Preview Milo and animations") { MiloPreviewLab() }
                        NavigationLink("Preview shared Milo pod") { PodPreviewLab() }
                    }
                    Section("Preview appearance") {
                        Picker("Appearance", selection: $appearance) {
                            ForEach(PreviewAppearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .accessibilityIdentifier("developer.appearance")
                        Picker("Text size", selection: $textSize) {
                            Text("Device setting").tag(nil as DynamicTypeSize?)
                            ForEach(DynamicTypeSize.allCases, id: \.self) { size in
                                Text(size.previewName).tag(Optional(size))
                            }
                        }
                        .accessibilityIdentifier("developer.textSize")
                        Toggle("Preview Reduce Motion", isOn: $reduceMotion)
                            .accessibilityIdentifier("developer.reduceMotion")
                        Button("Reset visual options") {
                            appearance = .system
                            textSize = nil
                            reduceMotion = false
                        }
                    }
                }
                .navigationTitle("Developer Tools")
                .toolbar { Button("Done") { dismiss() } }
                .confirmationDialog(
                    "Request real Apple Health access?",
                    isPresented: $confirmNativeHealth,
                    titleVisibility: .visible
                ) {
                    Button("Request Apple Health access") { Task { await requestNativeHealth() } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This uses Apple's permission interface where available. It only requests read access and imports no data.")
                }
            }
            .environment(\.dynamicTypeSize, textSize ?? deviceTextSize)
            .environment(\.previewReduceMotion, reduceMotion)
            .preferredColorScheme(appearance.scheme)
            .sheet(item: $launch) { launch in
                OnboardingPreviewHost(launch: launch)
                    .environment(\.dynamicTypeSize, textSize ?? deviceTextSize)
                    .environment(\.previewReduceMotion, reduceMotion)
                    .preferredColorScheme(appearance.scheme)
            }
            .sheet(isPresented: $showWelcome) {
                WelcomePreviewHost()
                    .environment(\.dynamicTypeSize, textSize ?? deviceTextSize)
                    .environment(\.previewReduceMotion, reduceMotion)
                    .preferredColorScheme(appearance.scheme)
            }
            .sheet(item: $dashboard) { launch in
                DashboardPreviewHost(launch: launch)
                    .environment(\.dynamicTypeSize, textSize ?? deviceTextSize)
                    .environment(\.previewReduceMotion, reduceMotion)
                    .preferredColorScheme(appearance.scheme)
            }
            .accessibilityIdentifier("screen.developerTools")
        }

        private var stepList: some View {
            List {
                ForEach(OnboardingScene.flow) { scene in
                    Button(scene.previewTitle) { open(scene, health: scene == .appleHealth ? health : .notConnected) }
                        .accessibilityIdentifier("developer.onboarding.step.\(scene.rawValue)")
                    if scene == .firstGoal {
                        Button("Interactive commitment") { open(.firstGoal, commitment: true) }
                            .accessibilityIdentifier("developer.onboarding.step.commitment")
                    }
                }
            }
            .navigationTitle("Onboarding Steps")
        }

        private func open(
            _ scene: OnboardingScene,
            commitment: Bool = false,
            health: PreviewHealthState = .notConnected,
            interests: [GoalCategory]? = nil,
            interrupted: Bool = false
        ) {
            launch = PreviewLaunch(scene: scene, commitment: commitment, health: health, interests: interests, interrupted: interrupted)
        }

        /// Every onboarding moment worth checking by itself. Each opens the real onboarding on a
        /// disposable account; nothing here touches the signed-in one.
        private var scenePreviews: some View {
            List {
                Section("Welcome") {
                    Button("Welcome and Milo's entrance") { showWelcome = true }
                        .accessibilityIdentifier("developer.onboarding.preview.welcome")
                }
                Section("What do you want to grow?") {
                    Button("Nothing picked yet") { open(.interests, interests: []) }
                        .accessibilityIdentifier("developer.onboarding.preview.interestsEmpty")
                    Button("One interest") { open(.interests, interests: [.fitness]) }
                        .accessibilityIdentifier("developer.onboarding.preview.interestsOne")
                    Button("Several interests") { open(.interests, interests: [.fitness, .reading, .music, .programming]) }
                        .accessibilityIdentifier("developer.onboarding.preview.interestsSeveral")
                    Button("Removing an interest (tap a picked one)") { open(.interests, interests: [.fitness, .reading, .sleep]) }
                        .accessibilityIdentifier("developer.onboarding.preview.interestsDeselect")
                    Button("Every interest") { open(.interests, interests: GoalCategory.interestOptions) }
                        .accessibilityIdentifier("developer.onboarding.preview.interestsAll")
                }
                Section("The rest of the story") {
                    Button("Goal creation") { open(.firstGoal) }
                    Button("Choosing a rhythm") { open(.firstGoal, commitment: true) }
                    Button("Apple Health") { open(.appleHealth, health: health) }
                    Button("Shared pod") { open(.circles) }
                    Button("Who are you growing with?") { open(.friends) }
                    Button("Final reveal") { open(.ready) }
                        .accessibilityIdentifier("developer.onboarding.preview.ready")
                }
                Section {
                    Button("Whole onboarding with Reduce Motion") {
                        reduceMotion = true
                        open(.meetMilo)
                    }
                    .accessibilityIdentifier("developer.onboarding.preview.reduceMotion")
                    Button("Restore an interrupted onboarding") { open(.firstGoal, interrupted: true) }
                        .accessibilityIdentifier("developer.onboarding.preview.interrupted")
                } footer: {
                    Text(
                        "Reduce Motion stays on for previews until you switch it off in Preview appearance. The interrupted draft stopped at the first goal with no interests saved, so it resumes at interests."
                    )
                }
            }
            .navigationTitle("Onboarding scenes")
        }

        private func requestNativeHealth() async {
            guard !requestingNativeHealth, !tracking.isHealthAuthorizationFixture else { return }
            requestingNativeHealth = true
            defer { requestingNativeHealth = false }
            switch await tracking.connectAppleHealth() {
            case .requested:
                nativeHealthResult = "Access requested. Apple Health manages which readings are available."
            case let .unavailable(reason):
                nativeHealthResult = reason
            default:
                nativeHealthResult = "Apple Health access could not be requested."
            }
        }
    }

    private struct PreviewLaunch: Identifiable {
        let id = UUID()
        let scene: OnboardingScene
        let commitment: Bool
        let health: PreviewHealthState
        var interests: [GoalCategory]?
        var interrupted = false

        @MainActor func makePreview() -> OnboardingPreview {
            OnboardingPreview(scene: scene, opensCommitment: commitment, health: health, interests: interests, interrupted: interrupted)
        }
    }

    /// The real welcome screen on a session that can't sign anyone in: tapping through shows every
    /// state, and no account is made or touched.
    @MainActor
    private struct WelcomePreviewHost: View {
        @State private var session = SessionController(dependencies: {
            var deps = AppDependencies.preview
            deps.auth = OfflineAuthRepository()
            deps.identityProviders = []
            return deps
        }())
        @State private var generation = UUID()
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            AuthFlowView(session: session)
                .id(generation)
                .safeAreaInset(edge: .top) {
                    HStack {
                        Button("Replay") { generation = UUID() }.accessibilityIdentifier("developer.welcome.replay")
                        Spacer()
                        Text("Preview · sign-in disabled").font(Typography.caption)
                        Spacer()
                        Button("Close") { dismiss() }.accessibilityIdentifier("developer.welcome.close")
                    }
                    .padding(.horizontal, Spacing.screenMargin)
                }
        }
    }

    @MainActor
    private struct OnboardingPreviewHost: View {
        let launch: PreviewLaunch
        @State private var preview: OnboardingPreview?
        @State private var generation = UUID()
        @State private var scrubbing = false
        @State private var scrubSeconds: Double = 0
        @Environment(\.reducedMotionEnabled) private var reduceMotion
        @Environment(\.dismiss) private var dismiss
        @Environment(\.colors) private var colors

        /// Named moments of the ending, in seconds, for the Jump menu: each a little past the
        /// moment it names, so the picture has settled. Follows Reduce Motion's shorter timeline.
        private var endingStops: [(String, Double)] {
            let timeline = TimelapseTimeline(reduceMotion: reduceMotion)
            let flourish = OnboardingEndingOverlay.flourishDuration(reduceMotion: reduceMotion)
            var stops: [(String, Double)] = [
                ("Flourish", flourish * 0.7),
                ("Day 1", flourish + timeline.arrival(of: 1) * 0.25),
            ]
            for (index, name) in ["Day 7", "Day 30", "Day 66", "Day 100", "Day 180", "Day 365"].enumerated() {
                stops.append((name, flourish + timeline.arrival(of: index + 1) + 0.25))
            }
            stops.append(("Message 1", flourish + timeline.firstMessageAt + 1.4))
            stops.append(("Final", flourish + timeline.buttonAt + 1.0))
            return stops
        }

        var body: some View {
            Group {
                if let preview {
                    if case .ready = preview.session.phase {
                        EmptyState(
                            systemImage: "checkmark.circle",
                            title: "Preview complete",
                            message: "Your signed-in account is unchanged.",
                            actionTitle: "Return to Developer Tools"
                        ) { dismiss() }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        OnboardingFlowView(preview: preview)
                            .id(generation)
                            .environment(\.dependencies, preview.dependencies)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(colors.background)
            .safeAreaInset(edge: .top) {
                HStack {
                    Text("Onboarding Preview").font(Typography.label)
                    Spacer()
                    Button { generation = UUID() } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(RoundIconButtonStyle(.soft))
                        .accessibilityLabel("Restart this preview")
                    Button("Exit Preview") { dismiss() }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("developer.onboarding.exit")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .background(colors.background)
            }
            .safeAreaInset(edge: .top) {
                // The ending's clock, for frame-by-frame review: hold it at any second of the
                // flourish and time-lapse. Developer Tools only; release builds have no such control.
                if launch.scene == .ready {
                    HStack {
                        Toggle("Scrub", isOn: $scrubbing)
                            .labelsHidden()
                            .accessibilityLabel("Scrub the ending")
                            .accessibilityIdentifier("developer.ending.scrubToggle")
                        Slider(value: $scrubSeconds, in: 0 ... 26)
                            .disabled(!scrubbing)
                            .accessibilityLabel("Ending time")
                            .accessibilityIdentifier("developer.ending.scrub")
                        Text("\(scrubSeconds, specifier: "%.1f")s").font(Typography.numeralSmall)
                            .accessibilityIdentifier("developer.ending.scrubValue")
                        Menu("Jump") {
                            ForEach(endingStops, id: \.0) { stop in
                                Button(stop.0) {
                                    scrubbing = true
                                    scrubSeconds = stop.1
                                    preview?.model.debugEndingOverride = stop.1
                                }
                            }
                        }
                        .accessibilityIdentifier("developer.ending.jump")
                    }
                    .padding(.horizontal, Spacing.screenMargin)
                    .background(colors.background)
                    .onChange(of: scrubbing) { _, on in preview?.model.debugEndingOverride = on ? scrubSeconds : nil }
                    .onChange(of: scrubSeconds) {
                        _, value in if scrubbing {
                            preview?.model.debugEndingOverride = value
                        }
                    }
                }
            }
            .task(id: generation) {
                preview = nil
                let fresh = launch.makePreview()
                await fresh.start()
                if !Task.isCancelled {
                    preview = fresh
                }
            }
        }
    }

    private struct DashboardLaunch: Identifiable {
        let id = UUID()
        var today: TodayPreviewScenario?
        var circle: CirclePreviewScenario?

        var title: String {
            today?.rawValue ?? circle?.rawValue ?? "Preview"
        }

        @MainActor func makePreview() async -> DashboardPreview {
            if let circle {
                return await DashboardPreview.circle(circle)
            }
            return await DashboardPreview.today(today ?? .typical)
        }
    }

    /// Shows the real Today or circle screen over a disposable account.
    @MainActor
    private struct DashboardPreviewHost: View {
        let launch: DashboardLaunch
        @State private var preview: DashboardPreview?
        @Environment(\.dismiss) private var dismiss
        @Environment(\.colors) private var colors

        var body: some View {
            Group {
                if let preview {
                    if let circle = preview.circle {
                        NavigationStack {
                            CircleDetailView(circle: circle, dependencies: preview.dependencies)
                        }
                    } else {
                        TodayView(viewModel: TodayViewModel(dependencies: preview.dependencies), dependencies: preview.dependencies)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .environment(\.dependencies, preview?.dependencies ?? .preview)
            .background(colors.background)
            .safeAreaInset(edge: .top) {
                HStack {
                    Text(launch.title).font(Typography.label)
                    Spacer()
                    Button("Exit Preview") { dismiss() }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("developer.preview.exit")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .background(colors.background)
            }
            .task {
                guard preview == nil else { return }
                preview = await launch.makePreview()
            }
        }
    }

    private enum PreviewAppearance: String, CaseIterable {
        case system = "Device setting"
        case light = "Light"
        case dark = "Dark"

        var scheme: ColorScheme? {
            switch self {
            case .system: nil
            case .light: .light
            case .dark: .dark
            }
        }
    }

    extension OnboardingScene {
        var previewTitle: String {
            switch self {
            case .meetMilo: "Meet Milo"
            case .name: "Your name"
            case .username: "Your username"
            case .interests: "Interests"
            case .firstGoal: "First goal"
            case .appleHealth: "Connect Apple Health"
            case .circles, .participation: "Shared pod and how to grow"
            case .friends: "Who are you growing with?"
            case .habit: "Habit education"
            case .ready: "Final celebration"
            }
        }
    }

    private extension DynamicTypeSize {
        var previewName: String {
            switch self {
            case .xSmall: "Extra small"
            case .small: "Small"
            case .medium: "Medium"
            case .large: "Large"
            case .xLarge: "Extra large"
            case .xxLarge: "XX large"
            case .xxxLarge: "XXX large"
            case .accessibility1: "Accessibility 1"
            case .accessibility2: "Accessibility 2"
            case .accessibility3: "Accessibility 3"
            case .accessibility4: "Accessibility 4"
            case .accessibility5: "Accessibility 5"
            @unknown default: "Other"
            }
        }
    }
#endif
