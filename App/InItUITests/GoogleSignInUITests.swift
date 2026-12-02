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
        UITestSupport.openSignUp(app)
        UITestSupport.tap("auth.google", in: app)
        XCTAssertTrue(
            UITestSupport.scene("name", in: app).waitForExistence(timeout: 8),
            "new Google user lands in onboarding, no password step"
        )
        let name = app.textFields["onboarding.displayName"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.value as? String, "Jordan Lee", "name prefilled from Google")
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.signedInAs"].exists)
        UITestSupport.tap("onboarding.continue", in: app)
        XCTAssertTrue(UITestSupport.scene("username", in: app).waitForExistence(timeout: 6), "the username is its own screen")
        XCTAssertEqual(app.textFields["onboarding.handle"].value as? String, "jordan.lee", "username suggested from the email")
        XCTAssertTrue(
            app.descendants(matching: .any)["onboarding.handle.available"].waitForExistence(timeout: 6),
            "the suggested username is checked before it can be used"
        )
        UITestSupport.snap("11-google-onboarding-prefilled", in: self)
        UITestSupport.tap("onboarding.continue", in: app)
        UITestSupport.tap("onboarding.interest.music", in: app)
        UITestSupport.tap("onboarding.continue", in: app)
        UITestSupport.tap("onboarding.continue", in: app) // skip first goal
        UITestSupport.assertAppleHealthStep(in: app)
        UITestSupport.tap("onboarding.continue", in: app) // Apple Health: maybe later
        XCTAssertTrue(UITestSupport.scene("circles", in: app).waitForExistence(timeout: 6))
        UITestSupport.tap("onboarding.participation.independently", in: app)
        UITestSupport.tap("onboarding.continue", in: app) // shared pod
        XCTAssertTrue(UITestSupport.scene("friends", in: app).waitForExistence(timeout: 6))
        UITestSupport.tap("onboarding.continue", in: app) // friends
        XCTAssertTrue(UITestSupport.scene("habit", in: app).waitForExistence(timeout: 6), "habit education comes before the ending")
        UITestSupport.tap("onboarding.continue", in: app) // habit education
        XCTAssertTrue(UITestSupport.scene("ready", in: app).waitForExistence(timeout: 6))
        UITestSupport.finishEnding(in: app) // ready (after the time-lapse)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))

        // Sign out, then sign in with Google again: same account, straight to Today.
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.signOut", in: app)
        UITestSupport.openSignIn(app)
        UITestSupport.tap("auth.google", in: app)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10), "returning Google user skips onboarding")
        XCTAssertFalse(app.textFields["onboarding.displayName"].exists)
    }

    func testCancellingGoogleStaysOnWelcomeWithoutAnError() {
        let app = XCUIApplication()
        app.launchArguments += ["--reset-local-store", "--ui-test-local-backend", "--ui-test-google-cancel"]
        app.launch()
        UITestSupport.openSignUp(app)
        UITestSupport.tap("auth.google", in: app)
        XCTAssertTrue(app.buttons["auth.email.continue"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["notice.error"].exists, "cancelling is not an error")
    }
}
