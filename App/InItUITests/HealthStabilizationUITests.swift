import XCTest

/// Phase 2 of the stabilization pass on a simulator, with the DEBUG-only scripted device Health
/// (`UITestDeviceHealthProvider`): 6,200 steps already walked today and Health already connected.
/// It proves the screens and the production path after the HealthKit read, never HealthKit itself.
final class HealthStabilizationUITests: XCTestCase {
    private func everything(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any)
    }

    /// Scrolls until `element` is on screen, so the screenshot shows what the test checked.
    private func show(_ element: XCUIElement, in app: XCUIApplication) {
        // Clear of the floating tab bar at the bottom, not merely "hittable" somewhere in the scroll view.
        let visible = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 140)
        var tries = 0
        while !visible.contains(element.frame), tries < 8 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
    }

    @MainActor
    func testStepsWithoutAGoalThenAStepGoalThatTracksItself() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-device-health"], environment: [
            "INIT_UITEST_HEALTH_DAYS": #"{"steps":{"0":6200},"authorization":"requested"}"#,
        ])
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboard(app, test: self, goalTitle: nil, handle: "steps\(stamp)")
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))

        // Health is connected, so today's steps are on Today without any goal behind them.
        let steps = everything(app)["today.module.steps"]
        XCTAssertTrue(steps.waitForExistence(timeout: 10), "the steps tile is shown once Health is connected")
        XCTAssertTrue(steps.label.contains("6,200") || steps.label.contains("6200"), "steps tile says \(steps.label)")
        show(steps, in: app)
        UITestSupport.snap("health-01-steps-without-a-goal", in: self)

        // The name says what the goal is: the editor fills in 10,000 steps a day, tracked by Apple Health.
        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type("Walk 10,000 steps every day", into: app.textFields["goal.title"])
        UITestSupport.dismissKeyboard(app)
        XCTAssertTrue(everything(app)["goal.health.kind"].waitForExistence(timeout: 5), "the Health and fitness row is on the form")
        UITestSupport.snap("health-02-new-goal-from-words", in: self)
        app.buttons["goal.save"].tap()
        XCTAssertTrue(app.staticTexts["Walk 10,000 steps every day"].waitForExistence(timeout: 8))
        UITestSupport.dismissAchievementCelebrations(app)

        // The 6,200 steps already walked count, and nothing is left to do by hand.
        XCTAssertTrue(everything(app)["today.caughtUp"].waitForExistence(timeout: 8), "the caught-up card is shown")
        XCTAssertTrue(everything(app)["You're all caught up!"].exists || app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "all caught up")
        ).firstMatch.exists)
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'today.quick.'")).count, 0,
            "no Check in for a goal Health fills in"
        )
        show(everything(app)["today.caughtUp"], in: app)
        UITestSupport.snap("health-03-caught-up", in: self)

        // The goal page says who fills it in instead of offering a check-in.
        UITestSupport.openGoal("Walk 10,000 steps every day", in: app)
        let checkIn = app.buttons["goal.checkIn"]
        XCTAssertTrue(checkIn.waitForExistence(timeout: 8))
        XCTAssertFalse(checkIn.isEnabled, "a measured goal has no manual check-in")
        XCTAssertTrue(checkIn.label.contains("Apple Health"), "the goal page says \(checkIn.label)")
        // The 6,200 steps walked before the goal existed count today (ADR 0032, existing activity).
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "6,200")).firstMatch.waitForExistence(timeout: 8),
            "today's steps so far count toward the new goal"
        )
        UITestSupport.snap("health-04-goal-page-tracked", in: self)
    }
}
