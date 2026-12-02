import Foundation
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
            await preview.model.advance() // Friends
            await preview.model.advance() // Habit education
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
            await preview.model.advance() // the name, then the username
            preview.model.handle = "replay.test"
            await preview.model.checkHandle()
            await preview.model.advance()
            preview.model.toggleInterest(.music)
            await preview.model.advance()
            try preview.model.choose(#require(preview.model.suggestions.first { $0.category == .music }))
            await preview.model.advance()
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
            visited.append(later.model.scene)
            await later.model.advance()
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
            #expect(later.model.continueTitle == (later.model.healthCategories.isEmpty ? "Continue" : "Maybe later"))
            await later.model.advance()
            visited.append(later.model.scene)
            #expect(
                visited == [.meetMilo, .name, .username, .interests, .firstGoal, .appleHealth, .circles],
                "replay follows the normal sequence"
            )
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
            for scene in OnboardingScene.flow {
                let preview = OnboardingPreview(scene: scene)
                await preview.start()
                #expect(preview.model.scene == scene)
                // The ending cannot be backed out of: it is a mandatory time-lapse.
                #expect(preview.model.canGoBack == (scene.previous != nil && scene != .ready))
                if scene.index > OnboardingScene.firstGoal.index {
                    #expect(preview.model.goal != nil)
                }
            }
        }

        /// Moments where "an hour ago" or "yesterday" crosses a calendar boundary. Built on the device
        /// calendar, the one the previews and Today count days in.
        nonisolated static let boundaryMoments: [(label: String, parts: DateComponents)] = [
            ("just after midnight", DateComponents(year: 2026, month: 12, day: 1, hour: 0, minute: 0, second: 30)),
            ("half past midnight", DateComponents(year: 2026, month: 12, day: 1, hour: 0, minute: 30)),
            ("end of the day", DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 59, second: 30)),
            ("first minutes of a month", DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 20)),
            ("first minutes of a year", DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 10)),
            ("spring-forward day", DateComponents(year: 2026, month: 3, day: 8, hour: 0, minute: 30)),
            ("fall-back day", DateComponents(year: 2026, month: 11, day: 1, hour: 1, minute: 30)),
        ]

        @Test("Today previews put today's records on today at any time of day", arguments: 0 ..< boundaryMoments.count)
        func previewsAcrossDayBoundaries(index: Int) async throws {
            let calendar = Calendar.autoupdatingCurrent
            let moment = Self.boundaryMoments[index]
            let now = try #require(calendar.date(from: moment.parts), "\(moment.label)")
            let academic = await DashboardPreview.today(.academic, now: now, calendar: calendar, freezesClock: true)
            let study = TodayViewModel(dependencies: academic.dependencies)
            await study.load()
            let focus = study.modules.first { $0.module.kind == .focusTime }
            #expect(focus?.headline == "25m", "\(moment.label): this morning's session is today's")
            #expect(study.modules.first { $0.module.kind == .studySessions }?.headline == "1", "\(moment.label)")

            let many = await DashboardPreview.today(.multipleGoals, now: now, calendar: calendar, freezesClock: true)
            let today = TodayViewModel(dependencies: many.dependencies)
            await today.load()
            #expect(today.items.count == 7, "\(moment.label)")
            #expect(today.summary.done >= 2, "\(moment.label): today's check-ins land on today")
            // Every record the preview made is on or before now, and nothing meant for today slid to yesterday.
            for goal in try await many.dependencies.goals.goals(ownedBy: many.dependencies.currentUserID) {
                let entries = try await many.dependencies.goals.entries(for: goal.id)
                #expect(entries.allSatisfy { $0.recordedAt <= now }, "\(moment.label): \(goal.title) has a future record")
            }
        }

        @Test("Every Today preview is a disposable account that shows what its name says", arguments: TodayPreviewScenario.allCases)
        func todayPreviews(scenario: TodayPreviewScenario) async throws {
            let real = AppDependencies.preview
            let goalsBefore = try await real.goals.goals(ownedBy: real.currentUserID)
            let preview = await DashboardPreview.today(scenario)
            #expect(preview.dependencies.currentUserID != real.currentUserID)
            #expect(preview.dependencies.buildInfo.backendDescription == "Isolated development fixtures")
            let today = TodayViewModel(dependencies: preview.dependencies)
            await today.load()
            let kinds = today.modules.map(\.module.kind)
            let states = Dictionary(today.modules.map { ($0.module.kind, $0) }, uniquingKeysWith: { first, _ in first })
            switch scenario {
            case .empty:
                #expect(today.items.isEmpty)
                #expect(today.modules.isEmpty && today.contributions.isEmpty && today.recentLog.isEmpty)
            case .typical:
                #expect(today.items.count == 3)
                #expect(today.summary.streak == 4)
                #expect(kinds.contains(.reading) && kinds.contains(.customMeasurement))
                #expect(!today.recentLog.isEmpty)
            case .fitness:
                #expect(kinds == [.steps, .workouts, .sleep])
                #expect(states[.steps]?.status == .value)
                let labelled = today.modules.filter { $0.status == .value }.allSatisfy(\.isSample)
                #expect(labelled, "readings in a preview are sample data and say so")
            case .nutrition:
                #expect(kinds == [.caloriesRemaining, .protein, .water, .nutrition])
                #expect(states[.caloriesRemaining]?.headline == "1,040")
                #expect(states[.caloriesRemaining]?.unit == "kcal left")
                #expect(states[.water]?.headline == "750")
            case .academic:
                #expect(kinds == [.focusTime, .studySessions, .reading, .projectMilestones])
                #expect(states[.focusTime]?.headline == "25m")
                #expect(states[.studySessions]?.headline == "1")
            case .multipleGoals:
                #expect(today.items.count == 7)
                #expect(today.summary.done >= 2)
            case .costumeDay29:
                #expect(today.costumeCelebration == nil, "day 29 is not an unlock")
                let reward = await preview.dependencies.rewards.account(for: preview.dependencies.currentUserID)
                #expect(reward.dayCount(for: .musician) == ConsistencyEngine.requiredDays - 1)
                #expect(reward.entitlement(for: .musician) == nil)
                let progress = await RewardCenter(dependencies: preview.dependencies).current().progress(for: .musician)
                #expect(progress?.remaining == 1)
            case .costumeUnlock:
                #expect(today.costumeCelebration?.outfitID == "musician")
                let reward = await preview.dependencies.rewards.account(for: preview.dependencies.currentUserID)
                #expect(reward.dayCount(for: .musician) == ConsistencyEngine.requiredDays)
            case .missingData:
                #expect(states[.steps]?.status == .noData)
                #expect(states[.sleep]?.status == .noData)
                #expect(states[.workouts]?.status == .noData)
                #expect(states[.caloriesRemaining]?.headline == "Nothing logged")
                let values = today.modules.filter { $0.status == .value }
                #expect(values.isEmpty, "a missing reading is never shown as a number")
            }
            #expect(try await real.goals.goals(ownedBy: real.currentUserID) == goalsBefore, "the signed-in account is untouched")
            #expect(await real.dashboards.configuration(for: real.currentUserID) == nil)
        }

        @Test("Every circle preview has the people, garden and week its name says", arguments: CirclePreviewScenario.allCases)
        func circlePreviews(scenario: CirclePreviewScenario) async throws {
            let preview = await DashboardPreview.circle(scenario)
            let circle = try #require(preview.circle)
            #expect(circle.memberCount == scenario.otherMembers + 1)
            let state = try #require(await CollectiveService(dependencies: preview.dependencies).state(for: circle))
            #expect(state.canManage)
            let progress = try #require(state.sharedGoals.first?.progress)
            #expect(progress.participantCount == min(12, scenario.otherMembers + 1))
            switch scenario {
            case .oneMember:
                #expect(progress.participantCount == 1)
                #expect(state.growth.stage == .seed)
            case .fiveMembers:
                #expect(progress.participantCount == 5)
                #expect(progress.completedCount == 2)
            case .large:
                #expect(circle.memberCount == 30)
            case .seed: #expect(state.growth.stage == .seed)
            case .sprout: #expect(state.growth.stage == .sprout)
            case .vine: #expect(state.growth.stage == .vine)
            case .pod: #expect(state.growth.stage == .pod)
            case .garden:
                #expect(state.growth.stage == .garden)
                #expect(state.growth.unlockedDecorationIDs.count == 4)
            case .partial:
                #expect(!progress.everyoneFinished)
                let fraction = try #require(progress.fraction)
                #expect(fraction > 0 && fraction < 1)
            case .completed:
                #expect(progress.everyoneFinished)
                #expect(progress.fraction == 1)
            }
            // The viewer's own Today shows the same circle figure the circle page computes.
            let today = TodayViewModel(dependencies: preview.dependencies)
            await today.load()
            #expect(today.contributions.first?.circleFraction == progress.fraction)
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
