import XCTest

/// Setting up a gym goal: Apple Health is named on the goal itself, and the gym can be entered there.
///
/// Health is the labelled stand-in (`--ui-test-apple-health`); the system Health sheet is never
/// driven from a test. That launch has no location monitor, so the goal says visits can't be
/// noticed in this build rather than pretending they can.
final class GymGoalSetupUITests: XCTestCase {
    @MainActor
    func testGymGoalShowsAppleHealthAndTakesTheGym() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-apple-health"])
        let stamp = UITestSupport.createAccount(app, test: self)
        // "Maybe later" in onboarding, so connecting happens from the goal.
        UITestSupport.onboard(app, test: self, goalTitle: nil, handle: "gym\(stamp)", connectHealth: false)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))
        let everything = app.descendants(matching: .any)

        UITestSupport.tap("today.newGoal", in: app)
        let title = app.textFields["goal.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        XCTAssertFalse(everything["goal.trackingSetup"].exists, "an untitled goal isn't about anything yet")
        UITestSupport.type("Go to the gym", into: title)
        UITestSupport.dismissKeyboard(app)

        // Apple Health is named on the form itself, in one row, not behind "More options".
        let row = app.staticTexts["goal.health.headline"]
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the goal says how it is tracked")
        XCTAssertEqual(row.label, "Track with Apple Health")
        XCTAssertTrue(app.buttons["goal.save"].isHittable, "the form still fits without scrolling")
        UITestSupport.snap("01-gym-goal-form", in: self)
        UITestSupport.tap("goal.tracking.row", in: app)
        let headline = app.staticTexts["goal.health.status"]
        XCTAssertTrue(headline.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Simulated Apple Health"].exists, "the stand-in is labelled")
        UITestSupport.snap("02-gym-goal-tracking-page", in: self)
        UITestSupport.tap("goal.health.connect", in: app)
        let tracking = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Tracking with Apple Health"),
            object: headline
        )
        XCTAssertEqual(XCTWaiter().wait(for: [tracking], timeout: 5), .completed, "connecting switches the goal to Apple Health")
        XCTAssertFalse(app.buttons["goal.health.connect"].exists, "the request is made once")
        let toggle = app.switches["goal.health.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? String, "1")

        // The gym: search, pick, and it is saved on the goal.
        let search = app.textFields["goal.gym.search"]
        if !search.exists {
            UITestSupport.nudge(app, towardsEnd: true)
        }
        UITestSupport.type("iron", into: search)
        UITestSupport.tap("goal.gym.searchButton", in: app)
        let result = app.buttons.matching(identifier: "goal.gym.result").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5), "place search answers")
        UITestSupport.snap("03-gym-goal-search-results", in: self)
        result.tap()
        XCTAssertTrue(app.staticTexts["Iron Fitness (sample)"].waitForExistence(timeout: 5), "the gym is saved on the goal")
        XCTAssertTrue(app.switches["goal.gym.counts"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.switches["goal.gym.counts"].value as? String, "1", "visits count for the goal the gym was added on")
        XCTAssertTrue(app.staticTexts["goal.gym.status"].exists, "what can be noticed here is said plainly")
        UITestSupport.snap("04-gym-goal-gym-saved", in: self)

        // Back on the form, the row says both things in a line.
        UITestSupport.tap("goal.tracking.done", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertEqual(row.label, "Tracking with Apple Health")
        XCTAssertEqual(app.staticTexts["goal.health.detail"].label, "Workouts · visits to Iron Fitness (sample) count too")
        UITestSupport.snap("05-gym-goal-form-after", in: self)
        UITestSupport.tap("goal.save", in: app)
        let saved = app.staticTexts["Go to the gym"]
        XCTAssertTrue(saved.waitForExistence(timeout: 8), "the saved goal is on Today")
        UITestSupport.snap("06-gym-goal-on-today", in: self)

        // The goal's own screen says the same thing. (A first-goal celebration may be covering Today.)
        UITestSupport.dismissAchievementCelebrations(app, timeout: 3)
        saved.tap()
        XCTAssertTrue(everything["screen.goalDetail"].waitForExistence(timeout: 6))
        let tracked = app.staticTexts["Automatically tracked"]
        if !tracked.exists {
            UITestSupport.nudge(app, towardsEnd: true)
        }
        XCTAssertTrue(tracked.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["goal.tracking.gym"].exists, "the goal says visits to the gym count too")
        XCTAssertEqual(app.staticTexts["goal.tracking.gym"].label, "Visits to Iron Fitness (sample) count too.")
        UITestSupport.snap("07-gym-goal-detail", in: self)
    }

    /// A workout goal that isn't about the gym keeps the gym to one quiet row.
    @MainActor
    func testOtherWorkoutGoalsAreNotHandedAGymForm() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-apple-health"])
        let stamp = UITestSupport.createAccount(app, test: self)
        // Connected during onboarding this time: the goal starts out tracked and says so.
        UITestSupport.onboard(app, test: self, goalTitle: "Walk 8000 steps a day", handle: "run\(stamp)", connectHealth: true)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))

        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type("Run in the park", into: app.textFields["goal.title"])
        UITestSupport.dismissKeyboard(app)
        let headline = app.staticTexts["goal.health.headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 4))
        XCTAssertEqual(headline.label, "Tracking with Apple Health", "Health was already connected, so the goal uses it and says so")
        XCTAssertFalse(app.buttons["goal.health.connect"].exists, "nothing is asked for twice")
        XCTAssertFalse(app.textFields["goal.gym.search"].exists, "no gym form on the form itself")
        UITestSupport.snap("08-run-goal-form", in: self)

        // Switching it off on the goal is respected.
        UITestSupport.tap("goal.tracking.row", in: app)
        let toggle = app.switches["goal.health.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        toggle.switches.firstMatch.tap()
        UITestSupport.tap("goal.tracking.done", in: app)
        let off = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Track with Apple Health"), object: headline)
        XCTAssertEqual(XCTWaiter().wait(for: [off], timeout: 4), .completed)
        UITestSupport.tap("goal.save", in: app)
        XCTAssertTrue(app.staticTexts["Run in the park"].waitForExistence(timeout: 8))
    }
}
