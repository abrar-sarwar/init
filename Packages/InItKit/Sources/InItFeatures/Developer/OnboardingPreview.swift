#if DEBUG
    import Foundation
    import InItCore
    import InItFixtures

    enum PreviewHealthState: String, CaseIterable, Identifiable {
        case notConnected = "Not connected"
        case requested = "Access requested"
        case dataAvailable = "Data available"
        case noData = "No data available"
        case unsupported = "Unsupported device"
        case error = "Authorization error"

        var id: Self {
            self
        }

        func provider() -> ScriptedAppleHealthProvider {
            switch self {
            case .notConnected:
                ScriptedAppleHealthProvider()
            case .requested, .noData:
                ScriptedAppleHealthProvider(status: .requested)
            case .dataAvailable:
                ScriptedAppleHealthProvider(status: .requested, includeSampleData: true)
            case .unsupported:
                ScriptedAppleHealthProvider(status: .unavailable(reason: "Apple Health isn't available on this device."))
            case .error:
                ScriptedAppleHealthProvider(result: .unavailable(reason: "Couldn't request Apple Health access."))
            }
        }
    }

    /// One disposable session. The factory has no access to the signed-in account or its dependencies.
    @MainActor
    struct OnboardingPreview {
        let dependencies: AppDependencies
        let session: SessionController
        let model: OnboardingViewModel
        let health: PreviewHealthState
        private let opensCommitment: Bool

        /// - Parameters:
        ///   - interests: what is already picked. `nil` uses three sample interests.
        ///   - interrupted: the draft says it stopped further along than its answers allow, as an
        ///     onboarding closed halfway would; resuming has to bring it back to the right scene.
        init(
            scene: OnboardingScene = .meetMilo,
            opensCommitment: Bool = false,
            health: PreviewHealthState = .notConnected,
            interests: [GoalCategory]? = nil,
            interrupted: Bool = false
        ) {
            let userID = UserID()
            let goal = Goal(
                ownerID: userID,
                title: "Walk 4,000 steps",
                category: .fitness,
                target: GoalTarget(metric: .count(unitLabel: "steps"), value: 4000, cadence: .daily)
            )
            let seedGoal = scene.index > OnboardingScene.firstGoal.index
            let draft = OnboardingDraft(
                scene: scene,
                displayName: "Alex Green",
                handle: "alex.preview",
                interests: interrupted ? [] : (interests ?? [.fitness, .reading, .sleep]),
                goalID: seedGoal ? goal.id : nil,
                // A jump past Apple Health stands in for someone who already answered it.
                answeredAppleHealth: scene.index > OnboardingScene.appleHealth.index,
                participation: scene == .ready ? .withFriends : nil
            )
            var isolated = AppDependencies(
                currentUserID: userID,
                goals: InMemoryGoalRepository(goals: seedGoal ? [goal] : []),
                circles: InMemoryCircleRepository(),
                profiles: InMemoryProfileRepository(),
                auth: FixedSessionAuthRepository(session: AuthSession(userID: userID, email: nil, expiresAt: nil)),
                milo: FixtureMiloGuidance(),
                buildInfo: BuildInfo(
                    environmentName: "onboarding preview",
                    isDevelopment: true,
                    version: "preview",
                    build: "preview",
                    backendDescription: "Isolated development fixtures"
                ),
                media: PreviewPhotoRepository()
            )
            if scene != .meetMilo {
                isolated.onboardingDrafts = InMemoryOnboardingDraftStore(drafts: [userID: draft])
            }
            isolated.tracking = TrackingServices(providers: [health.provider()])
            dependencies = isolated
            session = SessionController(dependencies: isolated)
            model = OnboardingViewModel(dependencies: isolated, session: session)
            self.health = health
            self.opensCommitment = opensCommitment
        }

        func start() async {
            guard !model.isLoaded else { return }
            await session.refresh()
            await model.start()
            if opensCommitment, let suggestion = model.suggestions.first(where: { $0.id == "gym" }) {
                model.choose(suggestion)
            }
        }
    }

    /// Photo selection uses the real onboarding picker. Its files live only as long as this preview.
    private actor PreviewPhotoRepository: MediaRepository {
        private let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("init-onboarding-\(UUID().uuidString)", isDirectory: true)

        deinit { try? FileManager.default.removeItem(at: directory) }

        func store(_ data: Data, kind: MediaKind, fileExtension: String, ownerID: UserID) async throws -> URL {
            guard data.count <= kind.maxBytes else { throw MediaError.tooLarge(limitBytes: kind.maxBytes) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(fileExtension)
            try data.write(to: url, options: .atomic)
            return url
        }

        func delete(_ url: URL) async {
            guard url.deletingLastPathComponent() == directory else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }
#endif
