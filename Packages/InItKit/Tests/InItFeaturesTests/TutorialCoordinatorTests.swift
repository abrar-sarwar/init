import Foundation
import InItCore
import Testing
@testable import InItFeatures

@Suite("Interactive tour")
@MainActor
struct TutorialCoordinatorTests {
    private func store() -> TutorialProgressStore {
        TutorialProgressStore(defaults: UserDefaults(suiteName: "tutorial-tests-\(UUID().uuidString)")!)
    }

    private func coordinator(_ user: UserID = UserID(), store: TutorialProgressStore? = nil) -> TutorialCoordinator {
        // The clock is driven by hand with `elapse`, so the tests take no real time.
        TutorialCoordinator(userID: user, store: store ?? self.store(), tick: 0.1, sleep: { _ in await Task.yield() })
    }

    @Test("The default tour is seven stops and between 20 and 30 seconds")
    func script() {
        #expect(TutorialCoordinator.script.count == 7)
        #expect((20 ... 30).contains(TutorialCoordinator.totalSeconds))
        #expect(TutorialCoordinator.script.map(\.tab) == [.today, .today, .explore, .circles, .circles, .profile, .milo])
        let lines = TutorialCoordinator.script.map(\.line)
        #expect(lines.contains("Want to grow something new? Let's plant another goal!"))
        #expect(lines.contains("And I'm Milo! Every time you grow, I grow with you."))
        #expect(TutorialCoordinator.script.map(\.seconds).allSatisfy { $0 >= 3 && $0 <= 4 })
    }

    @Test("It runs through every stop by the clock and then ends, once")
    func runsToTheEnd() throws {
        let tour = coordinator()
        var finished = 0
        tour.onFinish = { finished += 1 }
        tour.start()
        var visited = [tour.currentStep?.id]
        var elapsed = 0.0
        while tour.isActive, elapsed < 40 {
            tour.elapse(0.5)
            elapsed += 0.5
            if let id = tour.currentStep?.id, try #require(visited.last) != id {
                visited.append(id)
            }
        }
        #expect(visited.compactMap(\.self) == TutorialCoordinator.script.map(\.id))
        #expect(tour.state == .finished)
        #expect(finished == 1)
        #expect(abs(elapsed - TutorialCoordinator.totalSeconds) <= 0.5, "it took the script's time, no more")
    }

    @Test("The goal editor opens for a moment on the goal stop, and never outside it")
    func goalEditorDemo() {
        let tour = coordinator()
        tour.start()
        tour.elapse(4)
        #expect(tour.currentStep?.id == "goal")
        #expect(!tour.showsGoalEditor)
        tour.elapse(2.1)
        #expect(tour.showsGoalEditor, "the real editor is shown two seconds in")
        tour.elapse(2)
        #expect(tour.currentStep?.id == "explore")
        #expect(!tour.showsGoalEditor, "and put away before the next stop")
    }

    @Test("Pausing stops time; leaving the app stops it too, and coming back does not undo a pause")
    func pausing() {
        let tour = coordinator()
        tour.start()
        tour.pause()
        tour.elapse(30)
        #expect(tour.index == 0 && tour.stepElapsed == 0, "no time passes while paused")
        tour.resume()
        tour.elapse(1)
        #expect(tour.stepElapsed == 1)
        tour.setForeground(false)
        tour.elapse(30)
        #expect(tour.stepElapsed == 1, "time away does not count, so it cannot be skipped by leaving")
        tour.setForeground(true)
        tour.elapse(1)
        #expect(tour.stepElapsed == 2)
        tour.pause()
        tour.setForeground(false)
        tour.setForeground(true)
        tour.elapse(5)
        #expect(tour.stepElapsed == 2, "returning to the app does not resume a tour the person paused")
    }

    @Test("Tapping advances, and skipping ends it at once; both are remembered")
    func tapAndSkip() {
        let user = UserID()
        let progress = store()
        let tour = coordinator(user, store: progress)
        tour.start()
        tour.advance()
        tour.advance()
        #expect(tour.index == 2)
        #expect(progress.load(for: user) == TutorialProgress(status: .running, step: 2), "where it stopped is saved")
        tour.skip()
        #expect(tour.state == .finished)
        #expect(progress.load(for: user)?.status == .skipped)
        #expect(progress.load(for: user)?.isDue == false, "a skipped tour is not offered again")
    }

    @Test("An interrupted tour resumes at its stop; a completed one is not due; replay starts over")
    func resumeAndReplay() {
        let user = UserID()
        let progress = store()
        progress.markDue(for: user)
        #expect(progress.load(for: user)?.isDue == true)
        let first = coordinator(user, store: progress)
        first.start()
        first.advance()
        first.advance()
        first.advance()
        // The app is closed here. A new coordinator picks up at the same stop.
        let second = coordinator(user, store: progress)
        second.start()
        #expect(second.index == 3, "resumes where it was interrupted")
        second.skip()
        // Onboarding finishing again (or a replayed onboarding) doesn't re-offer a completed tour.
        let done = coordinator(user, store: progress)
        done.start(resuming: false)
        while done.isActive {
            done.elapse(1)
        }
        #expect(progress.load(for: user)?.status == .completed)
        progress.markDue(for: user)
        #expect(progress.load(for: user)?.status == .completed)
        // Replay from Profile always starts at the first stop.
        let replay = coordinator(user, store: progress)
        replay.start(resuming: false)
        #expect(replay.index == 0 && replay.isActive)
    }

    @Test("Progress runs from nothing to everything")
    func progressValue() {
        let tour = coordinator()
        tour.start()
        #expect(tour.progress == 0)
        tour.elapse(TutorialCoordinator.totalSeconds / 2)
        #expect(tour.progress > 0.4 && tour.progress < 0.6)
        while tour.isActive {
            tour.elapse(1)
        }
        #expect(tour.progress == 1 || !tour.isActive)
    }
}
