import Foundation
import Testing
@testable import InItFeatures

#if DEBUG
    @Suite("Onboarding ending clock")
    @MainActor
    struct OnboardingEndingClockTests {
        private func endingModel() async -> OnboardingViewModel {
            let preview = OnboardingPreview(scene: .ready)
            await preview.start()
            return preview.model
        }

        @Test("Only time in the foreground counts toward the ending")
        func backgroundTimeDoesNotCount() async {
            let model = await endingModel()
            #expect(model.endingHasBegun)
            let t0 = Date(timeIntervalSinceReferenceDate: 1000)
            // Put the clock in a known state: inactive, then active at t0.
            model.endingSceneActivity(isActive: false, now: t0)
            model.endingSceneActivity(isActive: true, now: t0)
            #expect(abs(model.endingElapsed(now: t0.addingTimeInterval(2)) - 2) < 0.001)

            model.endingSceneActivity(isActive: false, now: t0.addingTimeInterval(2))
            // Ten minutes in the background: the sequence has not moved.
            #expect(abs(model.endingElapsed(now: t0.addingTimeInterval(602)) - 2) < 0.001)

            model.endingSceneActivity(isActive: true, now: t0.addingTimeInterval(602))
            #expect(abs(model.endingElapsed(now: t0.addingTimeInterval(603)) - 3) < 0.001, "it resumes from the same place")
        }

        @Test("Repeated activity changes never double count")
        func idempotent() async {
            let model = await endingModel()
            let t0 = Date(timeIntervalSinceReferenceDate: 5000)
            model.endingSceneActivity(isActive: false, now: t0)
            model.endingSceneActivity(isActive: true, now: t0)
            model.endingSceneActivity(isActive: true, now: t0.addingTimeInterval(1))
            model.endingSceneActivity(isActive: false, now: t0.addingTimeInterval(2))
            model.endingSceneActivity(isActive: false, now: t0.addingTimeInterval(3))
            #expect(abs(model.endingElapsed(now: t0.addingTimeInterval(50)) - 2) < 0.001)
        }

        @Test("A relaunch resumes at the ending's start; it can't skip ahead")
        func relaunchRestartsEnding() async {
            let first = await endingModel()
            let second = await endingModel()
            let now = Date()
            #expect(first.endingElapsed(now: now) < 1)
            #expect(second.endingElapsed(now: now) < 1)
        }
    }
#endif
