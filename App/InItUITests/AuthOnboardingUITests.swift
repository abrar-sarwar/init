import XCTest

final class AuthOnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCreateAccountOnboardAndLandOnTodayWithGoal() {
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self, goalTitle: "Read 20 pages", screenshots: true)
        XCTAssertTrue(app.staticTexts["Read 20 pages"].waitForExistence(timeout: 5), "the first goal shows on Today")
        UITestSupport.snap("08-today-after-onboarding", in: self)
    }

    func testSessionPersistsAcrossRelaunchAndSignOutReturnsToWelcome() {
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        // Relaunch without reset: still signed in, straight to Today.
        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launchArguments += ["--ui-test-local-backend"]
        relaunched.launch()
        XCTAssertTrue(UITestSupport.tab("Today", in: relaunched).waitForExistence(timeout: 10), "session persisted")
        UITestSupport.tab("Profile", in: relaunched).tap()
        XCTAssertTrue(relaunched.navigationBars["Profile"].waitForExistence(timeout: 5))
        UITestSupport.snap("09a-profile", in: self)
        UITestSupport.openSettings(relaunched)
        UITestSupport.tap("profile.signOut", in: relaunched)
        XCTAssertTrue(relaunched.buttons["auth.start"].waitForExistence(timeout: 5), "back at welcome after sign out")
        UITestSupport.snap("09-signed-out-welcome", in: self)
    }

    func testSignInRejectsWrongPassword() {
        let app = UITestSupport.launchFresh()
        UITestSupport.openSignIn(app)
        UITestSupport.tap("auth.email.continue", in: app)
        XCTAssertTrue(app.buttons["auth.mode.signIn"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["auth.mode.signIn"].isSelected, "I already have an account opens the form ready to sign in")
        UITestSupport.type("nobody@example.com", into: app.textFields["auth.email"])
        UITestSupport.typePassword("password123", id: "auth.password", in: app)
        UITestSupport.tap("auth.submit", in: app)
        let notice = app.descendants(matching: .any)["notice.error"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertEqual(notice.label, "Email or password didn't match.")
        UITestSupport.snap("10-sign-in-error", in: self)
    }
}
