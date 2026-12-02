#if DEBUG
    import InItCore
    import InItDesignSystem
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
                        Button("Reset preview onboarding") { open(.meetMilo) }
                        Button("Preview onboarding completion") { open(.ready) }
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
                    Section("Goal periods") {
                        NavigationLink("Preview goal periods and locking") { CommitmentPreviewList() }
                            .accessibilityIdentifier("developer.commitments")
                    }
                    Section("Milo and pods") {
                        NavigationLink("Preview Milo and animations") { MiloPreviewLab() }
                        NavigationLink("Preview shared Milo pod") { PodPreviewLab() }
                    }
                    Section("Preview appearance") {
                        Picker("Appearance", selection: $appearance) {
                            ForEach(PreviewAppearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Picker("Text size", selection: $textSize) {
                            Text("Device setting").tag(nil as DynamicTypeSize?)
                            ForEach(DynamicTypeSize.allCases, id: \.self) { size in
                                Text(size.previewName).tag(Optional(size))
                            }
                        }
                        Toggle("Preview Reduce Motion", isOn: $reduceMotion)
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
                ForEach(OnboardingScene.allCases) { scene in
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

        private func open(_ scene: OnboardingScene, commitment: Bool = false, health: PreviewHealthState = .notConnected) {
            launch = PreviewLaunch(scene: scene, commitment: commitment, health: health)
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

        @MainActor func makePreview() -> OnboardingPreview {
            OnboardingPreview(scene: scene, opensCommitment: commitment, health: health)
        }
    }

    @MainActor
    private struct OnboardingPreviewHost: View {
        let launch: PreviewLaunch
        @State private var preview: OnboardingPreview?
        @State private var generation = UUID()
        @Environment(\.dismiss) private var dismiss
        @Environment(\.colors) private var colors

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
            case .name: "Personal introduction"
            case .interests: "Interests"
            case .firstGoal: "First goal"
            case .appleHealth: "Connect Apple Health"
            case .circles: "Shared pod introduction"
            case .participation: "Participation preference"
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
