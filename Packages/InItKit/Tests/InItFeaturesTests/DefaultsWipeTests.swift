import Foundation
import InItCore
import Testing
@testable import InItFeatures

@Suite("UserDefaults data goes with the account")
struct DefaultsWipeTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "init-defaults-wipe-\(UUID().uuidString)")!
    }

    @Test("Tutorial progress is removed for the deleted account and kept for another")
    func tutorial() async {
        let defaults = defaults()
        let store = TutorialProgressStore(defaults: defaults)
        let alice = UserID(), bao = UserID()
        store.save(TutorialProgress(status: .completed), for: alice)
        store.save(TutorialProgress(status: .pending), for: bao)
        await store.wipeLocalData(for: alice)
        #expect(store.load(for: alice) == nil)
        #expect(store.load(for: bao)?.status == .pending)
    }

    @Test("Focus timers of the account's goals are removed, other goals' timers stay")
    func timers() {
        let defaults = defaults()
        let store = UserDefaultsFocusTimerStore(defaults: defaults)
        let mine = GoalID(), other = GoalID()
        store.save(FocusTimerState(goalID: mine, runningSince: nil, banked: 60), goalID: mine)
        store.save(FocusTimerState(goalID: other, runningSince: nil, banked: 60), goalID: other)
        store.removeTimers(for: [mine])
        #expect(store.load(goalID: mine) == nil)
        #expect(store.load(goalID: other) != nil)
    }
}
