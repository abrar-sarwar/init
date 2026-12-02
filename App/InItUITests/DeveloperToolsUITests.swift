import XCTest

final class DeveloperToolsUITests: XCTestCase {
    @MainActor
    func testReplayOpensRealOnboardingAndExitsToTheSameAccount() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.developerTools", in: app)
        UITestSupport.tap("developer.onboarding.replay", in: app)
        XCTAssertTrue(UITestSupport.scene("meetMilo", in: app).waitForExistence(timeout: 5))
        UITestSupport.tap("onboarding.continue", in: app)
        XCTAssertTrue(UITestSupport.scene("name", in: app).waitForExistence(timeout: 5))
        UITestSupport.tap("developer.onboarding.exit", in: app)
        XCTAssertTrue(app.navigationBars["Developer Tools"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 5))
        UITestSupport.tab("Today", in: app).tap()
        XCTAssertTrue(app.staticTexts["Read 20 pages"].waitForExistence(timeout: 5))
    }

    /// Replay is the normal sequence, and its Apple Health step is the labelled stand-in: no system sheet.
    @MainActor
    func testReplayPassesThroughSimulatedAppleHealth() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.developerTools", in: app)
        UITestSupport.tap("developer.onboarding.replay", in: app)
        XCTAssertTrue(UITestSupport.scene("meetMilo", in: app).waitForExistence(timeout: 5))
        UITestSupport.proceed(to: "name", in: app)
        UITestSupport.onboardToAppleHealth(
            app, test: self, goalTitle: "Ship a side project", displayName: "Replay Tester", handle: "replay.tester",
            interests: ["personalProjects"]
        )
        XCTAssertTrue(app.staticTexts["Simulated Apple Health setup (development)"].exists, "replay simulates Apple Health")
        XCTAssertTrue(app.staticTexts["Simulated scenario: Not connected"].exists)
        UITestSupport.snap("replay-01-apple-health", in: self)
        UITestSupport.tap("onboarding.health.connect", in: app)
        XCTAssertTrue(UITestSupport.scene("circles", in: app).waitForExistence(timeout: 6), "Connect moves on without a system prompt")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        UITestSupport.tap("developer.onboarding.exit", in: app)

        // An unsupported device keeps the step on screen and says why.
        XCTAssertTrue(app.navigationBars["Developer Tools"].waitForExistence(timeout: 5))
        UITestSupport.tap("developer.health.state", in: app)
        app.buttons["Unsupported device"].firstMatch.tap()
        UITestSupport.tap("developer.health.preview", in: app)
        UITestSupport.assertAppleHealthStep(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.health.unavailable"].exists, "the unavailable state is explained")
        XCTAssertFalse(app.buttons["onboarding.health.connect"].isEnabled)
        XCTAssertEqual(app.buttons["onboarding.continue"].label, "Continue")
        UITestSupport.snap("replay-02-apple-health-unavailable", in: self)
        UITestSupport.proceed(to: "circles", in: app)
    }
}
