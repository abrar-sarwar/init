import XCTest

final class TrackingUITests: XCTestCase {
    private func flip(_ id: String, in app: XCUIApplication) {
        let toggle = app.switches[id]
        var swipes = 0
        // Existing is not enough: off-screen controls exist but can't be tapped.
        while !(toggle.waitForExistence(timeout: 2) && toggle.isHittable), swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(toggle.exists && toggle.isHittable, "missing switch \(id)")
        // Tap the control itself; the centre of the row is its label.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    private func createGoal(_ app: XCUIApplication, title: String, configure: () -> Void) {
        UITestSupport.tab("Today", in: app).tap()
        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type(title, into: app.textFields["goal.title"])
        UITestSupport.dismissKeyboard(app)
        configure()
        UITestSupport.tap("goal.save", in: app)
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 8), "goal appears on Today")
    }

    /// A steps goal picks the Health source, shows an honest status, and fills from labelled sample data.
    func testAutomaticTrackingWithSampleData() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        createGoal(app, title: "Walk 8000 steps") {
            UITestSupport.tap("goal.metric.count", in: app)
            // The name already filled in 8,000 steps (TypedGoalShape), and choosing "Times" keeps them.
            let target = app.textFields["goal.target"]
            let unit = app.textFields["goal.unit"]
            XCTAssertTrue(target.waitForExistence(timeout: 4) && unit.exists)
            XCTAssertEqual((target.value as? String)?.replacingOccurrences(of: ",", with: ""), "8000", "the name set the amount")
            XCTAssertEqual(unit.value as? String, "steps", "the name set the unit")
            UITestSupport.dismissKeyboard(app)
            UITestSupport.tap("goal.cadence.daily", in: app)
            // Tracking lives one tap away, so the first screen stays short.
            UITestSupport.tap("goal.more", in: app)
            flip("goal.tracking.automatic", in: app)
            XCTAssertTrue(app.buttons["goal.tracking.source.healthkit.steps"].waitForExistence(timeout: 4), "steps source is offered")
            XCTAssertTrue(app.buttons["goal.workoutPlace.preferNotToSay"].waitForExistence(timeout: 4))
            UITestSupport.snap("60-goal-editor-tracking", in: self)
            UITestSupport.tap("goal.options.done", in: app)
        }
        UITestSupport.openGoal("Walk 8000 steps", in: app)
        XCTAssertTrue(app.buttons["goal.checkIn"].waitForExistence(timeout: 8), "goal detail opens")
        UITestSupport.snap("61a-goal-detail", in: self)
        XCTAssertTrue(app.buttons["goal.tracking.settings"].waitForExistence(timeout: 8), "goal shows its tracking source")
        UITestSupport.snap("61-goal-tracking-card", in: self)
        app.buttons["goal.tracking.settings"].tap()
        XCTAssertTrue(app.buttons["tracking.sync"].waitForExistence(timeout: 8) || app.switches["tracking.sampleData"]
            .waitForExistence(timeout: 2))
        UITestSupport.snap("62-tracking-settings", in: self)
        flip("tracking.sampleData", in: app)
        let recorded = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Recorded'")).firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 10), "sample readings are recorded as progress")
        UITestSupport.snap("63-tracking-sample-synced", in: self)
        // A second sync finds nothing new: imports are idempotent.
        UITestSupport.tap("tracking.sync", in: app)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'No new progress'")).firstMatch
            .waitForExistence(timeout: 10))
        UITestSupport.tap("tracking.done", in: app)
        XCTAssertTrue(
            app.staticTexts["Sample data (development)"].firstMatch.waitForExistence(timeout: 8),
            "entries are labelled as sample data"
        )
        UITestSupport.snap("64-goal-with-sample-progress", in: self)
    }

    /// A running timer keeps counting while the app is closed, then logs a real progress entry.
    func testFocusTimerSurvivesRelaunchAndLogsProgress() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        createGoal(app, title: "Practice guitar") {
            // The area is one row with a menu behind it, not a strip to scroll through.
            UITestSupport.tap("goal.category", in: app)
            app.buttons["Music"].firstMatch.tap()
            UITestSupport.tap("goal.metric.duration", in: app)
            UITestSupport.type("20", into: app.textFields["goal.target"])
            UITestSupport.dismissKeyboard(app)
        }
        UITestSupport.openGoal("Practice guitar", in: app)
        UITestSupport.tap("goal.timer", in: app)
        // Countdown mode can be picked, started and cancelled without logging anything.
        UITestSupport.tap("timer.mode.countdown.15", in: app)
        UITestSupport.tap("timer.toggle", in: app)
        XCTAssertTrue(app.staticTexts["left of 15 min"].waitForExistence(timeout: 4))
        UITestSupport.snap("65-timer-countdown", in: self)
        UITestSupport.tap("timer.cancel", in: app)
        // Stopwatch: start, kill the app, wait past the one-minute minimum, come back.
        UITestSupport.tap("timer.mode.stopwatch", in: app)
        UITestSupport.tap("timer.toggle", in: app)
        app.terminate()
        Thread.sleep(forTimeInterval: 63)
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        XCTAssertTrue(app.staticTexts["Practice guitar"].waitForExistence(timeout: 15))
        UITestSupport.openGoal("Practice guitar", in: app)
        UITestSupport.tap("goal.timer", in: app)
        XCTAssertTrue(app.buttons["timer.finish"].waitForExistence(timeout: 8), "the session is still there after relaunch")
        let clock = app.staticTexts["timer.clock"].label
        XCTAssertTrue(clock.hasPrefix("01:") || clock.hasPrefix("02:"), "elapsed time comes from timestamps, got \(clock)")
        UITestSupport.snap("66-timer-after-relaunch", in: self)
        UITestSupport.tap("timer.finish", in: app)
        XCTAssertTrue(app.staticTexts["Focus session"].waitForExistence(timeout: 8), "the session became a progress entry")
        UITestSupport.snap("67-goal-with-focus-session", in: self)
    }
}
