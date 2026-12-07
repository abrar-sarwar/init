import XCTest

/// Photographs every major screen with the same account, so a design change can be compared before
/// and after. Runs only when INIT_SCREENSHOT_DIR is set; it asserts little on purpose.
final class UIAuditCaptureUITests: XCTestCase {
    @MainActor
    func testCaptureMajorScreens() throws {
        try XCTSkipIf(UITestSupport.screenshotDirectory == nil, "set INIT_SCREENSHOT_DIR to capture")
        continueAfterFailure = true
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-sample-friends"])
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboard(app, test: self, goalTitle: "Read 20 pages", handle: "audit\(stamp)")

        for title in ["Stretch", "Walk 8000 steps"] {
            UITestSupport.tap("today.newGoal", in: app)
            if title == "Stretch" {
                shot("60-new-goal")
            }
            UITestSupport.type(title, into: app.textFields["goal.title"])
            UITestSupport.tap("goal.save", in: app)
            _ = app.staticTexts[title].waitForExistence(timeout: 8)
            UITestSupport.dismissAchievementCelebrations(app)
            closeSheetIfNeeded(app)
        }

        UITestSupport.tab("Circles", in: app).tap()
        shot("30-circles-empty")
        UITestSupport.tap("circles.create", in: app)
        UITestSupport.type("Sunday Long Runs", into: app.textFields["circle.name"])
        UITestSupport.dismissKeyboard(app)
        app.swipeUp()
        UITestSupport.tap("circle.save", in: app)
        _ = app.descendants(matching: .any)["circle.celebration.line"].waitForExistence(timeout: 8)
        UITestSupport.tap("circle.celebration.enter", in: app)
        UITestSupport.dismissAchievementCelebrations(app)
        pages("32-circle-detail", count: 3, in: app)
        back(app)
        pages("31-circles", count: 2, in: app)

        UITestSupport.tab("Today", in: app).tap()
        UITestSupport.dismissAchievementCelebrations(app)
        scrollToTop(app)
        pages("10-today", count: 4, in: app)
        scrollToTop(app)
        // "Stretch" is a yes/no goal: one tap on its row finishes it.
        let stretch = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'today.quick.' AND label == 'Quick check-in'"))
            .firstMatch
        if stretch.waitForExistence(timeout: 5) {
            stretch.tap()
        }
        UITestSupport.dismissAchievementCelebrations(app)
        closeSheetIfNeeded(app)
        scrollToTop(app)
        shot("12-today-after-checkin")
        UITestSupport.openGoal("Read 20 pages", in: app)
        pages("13-goal-detail", count: 2, in: app)
        back(app)

        UITestSupport.tab("Explore", in: app).tap()
        sleep(2)
        shot("20-explore")

        UITestSupport.tab("Milo", in: app).tap()
        sleep(2)
        shot("40-milo")

        UITestSupport.tab("Profile", in: app).tap()
        sleep(1)
        pages("50-profile", count: 3, in: app)
        scrollToTop(app)
        UITestSupport.openSettings(app)
        pages("51-settings", count: 2, in: app)
        back(app)

        UITestSupport.tab("Today", in: app).tap()
        scrollToTop(app)
        UITestSupport.tap("today.lockIn", in: app)
        sleep(3)
        shot("70-focus-home")
        if app.buttons["lockin.start"].waitForExistence(timeout: 5) {
            app.buttons["lockin.start"].tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
            if allow.waitForExistence(timeout: 5) {
                allow.tap()
            }
            sleep(3)
            shot("71-focus-running")
        }
    }

    @MainActor
    private func shot(_ name: String) {
        sleep(1)
        UITestSupport.snap(name, in: self)
    }

    /// A screen and what is under the fold, one picture per screenful.
    @MainActor
    private func pages(_ name: String, count: Int, in app: XCUIApplication) {
        for page in 1 ... count {
            shot("\(name)-p\(page)")
            if page < count {
                app.swipeUp(velocity: .slow)
            }
        }
    }

    @MainActor
    private func scrollToTop(_ app: XCUIApplication) {
        for _ in 0 ..< 4 {
            app.swipeDown(velocity: .fast)
        }
        sleep(1)
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons.element(boundBy: 0)
        if button.exists {
            button.tap()
        }
    }

    /// Goal creation can offer a "friends with a similar goal" sheet; the audit isn't about it.
    @MainActor
    private func closeSheetIfNeeded(_ app: XCUIApplication) {
        let close = app.buttons["match.close"]
        if close.waitForExistence(timeout: 2) {
            close.tap()
        }
    }
}
