import XCTest

/// Exercises the federated sign-in flow end to end with the labelled test double (no network, no
/// real Google account). The native Google sheet itself is covered by manual verification once
/// OAuth client ids are configured.
final class GoogleSignInUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testNewGoogleUserGetsPrefilledOnboardingAndReturningUserGoesStraightToToday() {
        let app = XCUIApplication()
        app.launchArguments += ["--reset-local-store", "--ui-test-local-backend", "--ui-test-google"]
        app.launch()
        UITestSupport.tap("auth.google", in: app)
        let name = app.textFields["onboarding.displayName"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "new Google user lands in onboarding, no password step")
        XCTAssertEqual(name.value as? String, "Jordan Lee", "name prefilled from Google")
        XCTAssertEqual(app.textFields["onboarding.handle"].value as? String, "jordan.lee", "username suggested from the email")
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.signedInAs"].exists)
        UITestSupport.snap("11-google-onboarding-prefilled", in: self)
        UITestSupport.tap("onboarding.continue", in: app)
        UITestSupport.tap("onboarding.interest.music", in: app)
        UITestSupport.tap("onboarding.continue", in: app)
        UITestSupport.tap("onboarding.continue", in: app) // skip first goal
        UITestSupport.tap("onboarding.continue", in: app) // Milo
        UITestSupport.tap("onboarding.participation.independently", in: app)
        UITestSupport.tap("onboarding.continue", in: app)
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))

        // Sign out, then sign in with Google again: same account, straight to Today.
        app.tabBars.buttons["Profile"].tap()
        UITestSupport.tap("profile.signOut", in: app)
        UITestSupport.tap("auth.google", in: app)
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10), "returning Google user skips onboarding")
        XCTAssertFalse(app.textFields["onboarding.displayName"].exists)
    }

    func testCancellingGoogleStaysOnWelcomeWithoutAnError() {
        let app = XCUIApplication()
        app.launchArguments += ["--reset-local-store", "--ui-test-local-backend", "--ui-test-google-cancel"]
        app.launch()
        UITestSupport.tap("auth.google", in: app)
        XCTAssertTrue(app.buttons["auth.email.continue"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["notice.error"].exists, "cancelling is not an error")
    }
}
