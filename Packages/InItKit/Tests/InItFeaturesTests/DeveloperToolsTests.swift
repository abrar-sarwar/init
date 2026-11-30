import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@Suite("Developer Tools")
@MainActor
struct DeveloperToolsTests {
    @Test("Production configurations never expose Developer Tools")
    func buildEligibility() {
        let release = BuildInfo(environmentName: "production", isDevelopment: false, version: "1", build: "1", backendDescription: "")
        #expect(!release.showsDeveloperTools)
        #if DEBUG
            #expect(AppDependencies.preview.buildInfo.showsDeveloperTools)
        #else
            #expect(!AppDependencies.preview.buildInfo.showsDeveloperTools)
        #endif
    }

    #if DEBUG
        @Test("Preview replay, saving, and completion stay inside a disposable account")
        func isolatedCompletion() async throws {
            var real = AppDependencies.preview
            let owner = real.currentUserID
            real.auth = FixedSessionAuthRepository(session: AuthSession(userID: owner, email: "signed-in@example.com", expiresAt: nil))
            let signedIn = SessionController(dependencies: real)
            await signedIn.refresh()
            let phase = signedIn.phase
            let profile = try await real.profiles.profile(for: owner)
            let goals = try await real.goals.goals(ownedBy: owner)
            let memberships = try await real.circles.circles(containing: owner)

            let preview = OnboardingPreview(scene: .firstGoal, opensCommitment: true)
            await preview.start()
            preview.model.animator.reduceMotion = true
            #expect(preview.dependencies.currentUserID != owner)
            #expect(preview.model.isChoosingCommitment)
            await preview.model.confirmGoal()
            let first = try #require(preview.model.goal)
            preview.model.changeGoal()
            try preview.model.choose(#require(preview.model.suggestions.first))
            await preview.model.confirmGoal()
            let previewID = preview.dependencies.currentUserID
            #expect(try await preview.dependencies.goals.goals(ownedBy: previewID).map(\.id) == [first.id])
            await preview.model.advance() // Apple Health
            #expect(preview.model.scene == .appleHealth)
            await preview.model.refreshHealthStatus()
            await preview.model.connectAppleHealth()
            #expect(preview.model.scene == .circles)
            await preview.model.advance() // Participation
            preview.model.choose(.findCommunity)
            await preview.model.advance() // Ready
            await preview.model.advance() // Completion
            #expect(preview.session.profile?.hasCompletedOnboarding == true)

            let fresh = OnboardingPreview()
            await fresh.start()
            #expect(fresh.model.scene == .meetMilo)
            #expect(fresh.model.goal == nil)
            #expect(try await fresh.dependencies.goals.goals(ownedBy: fresh.dependencies.currentUserID).isEmpty)
            #expect(signedIn.phase == phase)
            #expect(try await real.profiles.profile(for: owner) == profile)
            #expect(try await real.goals.goals(ownedBy: owner) == goals)
            #expect(try await real.circles.circles(containing: owner) == memberships)
            #expect(await real.onboardingDrafts.draft(for: owner) == nil)
        }

        @Test("A fresh Developer Tools replay passes through Apple Health with the simulated provider")
        func replayShowsHealth() async throws {
            let preview = OnboardingPreview()
            await preview.start()
            await preview.model.advance()
            preview.model.displayName = "Replay Test"
            preview.model.handle = "replay.test"
            await preview.model.checkHandle()
            await preview.model.advance()
            preview.model.toggleInterest(.programming)
            await preview.model.advance()
            try preview.model.choose(#require(preview.model.suggestions.first { $0.category == .programming }))
            await preview.model.advance()
            #expect(preview.model.scene == .appleHealth)
            #expect(preview.model.isHealthAuthorizationFixture)
            await preview.model.refreshHealthStatus()
            #expect(preview.model.canConnectAppleHealth)
            await preview.model.connectAppleHealth()
            #expect(preview.model.scene == .circles)

            // "Maybe later" in a second replay: same sequence, nothing requested.
            let later = OnboardingPreview()
            await later.start()
            var visited = [later.model.scene]
            await later.model.advance()
            later.model.displayName = "Replay Later"
            later.model.handle = "replay.later"
            await later.model.checkHandle()
            visited.append(later.model.scene)
            await later.model.advance()
            later.model.toggleInterest(.music)
            visited.append(later.model.scene)
            await later.model.advance()
            visited.append(later.model.scene)
            await later.model.advance() // skip the first goal
            visited.append(later.model.scene)
            #expect(later.model.continueTitle == "Maybe later")
            await later.model.advance()
            visited.append(later.model.scene)
            #expect(visited == [.meetMilo, .name, .interests, .firstGoal, .appleHealth, .circles], "replay follows the normal sequence")
        }

        @Test("Replay never reaches the real Health store: its provider is the labelled stand-in in every simulated state")
        func replayIsSimulated() async {
            for state in PreviewHealthState.allCases {
                let preview = OnboardingPreview(scene: .appleHealth, health: state)
                await preview.start()
                #expect(preview.model.scene == .appleHealth)
                #expect(preview.model.isHealthAuthorizationFixture)
                let providers = preview.dependencies.tracking.providers
                #expect(providers.count == 1)
                let allFixtures = providers.allSatisfy { $0.isFixture }
                #expect(allFixtures)
                await preview.model.refreshHealthStatus()
                #expect(preview.model.isAppleHealthUnavailable == (state == .unsupported))
                await preview.model.advance()
                #expect(preview.model.scene == .circles, "\(state.rawValue): moving on is always possible")
            }
        }

        @Test("Every jump opens the real scene with valid temporary prerequisites")
        func jumpToSteps() async {
            for scene in OnboardingScene.allCases {
                let preview = OnboardingPreview(scene: scene)
                await preview.start()
                #expect(preview.model.scene == scene)
                #expect(preview.model.canGoBack == (scene.previous != nil))
                if scene.index > OnboardingScene.firstGoal.index {
                    #expect(preview.model.goal != nil)
                }
            }
        }

        @Test("Simulated Health states have independent data and authorization outcomes")
        func simulatedHealth() async throws {
            for state in PreviewHealthState.allCases {
                let provider = state.provider()
                let first = await provider.healthAuthorizationStatus()
                let batch = try await provider.events(for: .healthSteps, since: nil, now: .now)
                #expect(!batch.events.isEmpty == (state == .dataAvailable))
                let labeled = batch.events.allSatisfy { $0.isSample }
                #expect(labeled)
                if state == .error {
                    #expect(first == .notDetermined)
                    #expect(await provider.requestHealthAuthorization() == .unavailable(reason: "Couldn't request Apple Health access."))
                }
            }
        }
    #endif
}
