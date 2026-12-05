import XCTest

/// The new-goal sheet: reachable both ways Today offers it, fully on screen, and short.
final class GoalEditorUITests: XCTestCase {
    @MainActor
    func testNewGoalSheetFitsTheScreenAndANameIsEnough() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboard(app, test: self, goalTitle: nil, handle: "noa\(stamp)")
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))

        // From the empty Today, through New goal (the only way in there).
        UITestSupport.tap("today.newGoal", in: app)
        let title = app.textFields["goal.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 6), "the new-goal sheet shows its first field")
        let window = app.windows.firstMatch.frame
        // Nothing runs off either side, and the whole short form is on screen without scrolling.
        for id in [
            "goal.title",
            "goal.category",
            "goal.cadence.daily",
            "goal.cadence.total",
            "goal.metric.completion",
            "goal.metric.quantity",
            "goal.more",
            "goal.save"
        ] {
            let element = app.descendants(matching: .any)[id]
            XCTAssertTrue(element.exists, "missing \(id)")
            XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX, "\(id) is cut off on the left")
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX, "\(id) is cut off on the right")
            XCTAssertLessThanOrEqual(element.frame.maxY, window.maxY, "\(id) is below the bottom of the screen")
            XCTAssertTrue(element.isHittable, "\(id) can't be reached without scrolling")
        }
        UITestSupport.snap("goal-01-new-goal", in: self)
        app.buttons["goal.cancel"].tap()
        XCTAssertFalse(title.waitForExistence(timeout: 2))
        // The sheet is gone and Today answers again straight away.
        let plus = app.buttons["today.newGoal"]
        let reachable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: plus)
        XCTAssertEqual(XCTWaiter().wait(for: [reachable], timeout: 3), .completed, "Today is usable again after closing the sheet")

        // From the + button: a name and nothing else makes a goal.
        plus.tap()
        UITestSupport.type("Walk the dog", into: title)
        XCTAssertTrue(app.buttons["goal.save"].isHittable, "the save button stays above the keyboard")
        // Nothing that puts the keyboard away may sit on top of Create goal: a tap meant for it would save the goal
        // (Phase 5: the system keyboard toolbar's Done was drawn over the button's right end).
        let save = app.buttons["goal.save"].frame
        let hide = app.buttons["keyboard.done"]
        XCTAssertTrue(hide.waitForExistence(timeout: 3), "the save bar carries its own hide-keyboard button")
        XCTAssertFalse(hide.frame.intersects(save), "hide keyboard \(hide.frame) overlaps Create goal \(save)")
        for button in app.toolbars.buttons.allElementsBoundByIndex where button.exists {
            XCTAssertFalse(button.frame.intersects(save), "\(button.label) \(button.frame) overlaps Create goal \(save)")
        }
        UITestSupport.snap("goal-02-typing", in: self)
        app.buttons["goal.save"].tap()
        XCTAssertTrue(app.staticTexts["Walk the dog"].waitForExistence(timeout: 8), "the saved goal is on Today")
        UITestSupport.snap("goal-03-today-with-goal", in: self)

        // A counted goal: the amount fields appear, still without leaving the screen.
        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type("Read", into: title)
        UITestSupport.tap("goal.metric.count", in: app)
        UITestSupport.type("20", into: app.textFields["goal.target"])
        UITestSupport.type("pages", into: app.textFields["goal.unit"])
        UITestSupport.snap("goal-04-counted", in: self)
        UITestSupport.tap("goal.more", in: app)
        XCTAssertTrue(app.switches["goal.tracking.automatic"].waitForExistence(timeout: 4), "the rest is under More options")
        UITestSupport.snap("goal-05-more-options", in: self)
        UITestSupport.tap("goal.options.done", in: app)
        UITestSupport.tap("goal.save", in: app)
        XCTAssertTrue(app.staticTexts["Read"].waitForExistence(timeout: 8))

        // Focused time: the short form says it runs on the focus timer, in one menu row that fits.
        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type("Study 45 minutes", into: title)
        UITestSupport.dismissKeyboard(app)
        let tracking = app.buttons["goal.tracking.menu"]
        XCTAssertTrue(tracking.waitForExistence(timeout: 4), "how it's tracked is on the form")
        XCTAssertTrue(tracking.label.contains("Focus timer"), "focused time starts on the timer: \(tracking.label)")
        XCTAssertTrue(tracking.isHittable, "the tracking row can't be reached without scrolling")
        XCTAssertTrue(app.buttons["goal.save"].isHittable)
        app.buttons["goal.cancel"].tap()
    }
}
