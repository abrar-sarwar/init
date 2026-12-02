import XCTest

/// The ending can't be skipped by leaving the app: its clock only counts foreground time.
final class OnboardingInterruptionUITests: XCTestCase {
    /// Goes to the real ending (through Developer Tools) and returns the app, with the ending running live.
    @MainActor
    private func startEnding() -> XCUIApplication {
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.developerTools", in: app)
        UITestSupport.tap("developer.onboarding.completion", in: app)
        XCTAssertTrue(UITestSupport.scene("ready", in: app).waitForExistence(timeout: 8))
        return app
    }

    @MainActor
    func testBackgroundingDuringFlourishAndTimelapseDoesNotSkipTheEnding() {
        continueAfterFailure = false
        let app = startEnding()
        XCTAssertFalse(app.buttons["onboarding.continue"].exists, "no button during the flourish")

        // Leave during the flourish (3.4 s) for longer than the whole ending would take.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 30)
        app.activate()
        XCTAssertTrue(UITestSupport.scene("ready", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists, "30 s in the background did not play the ending")
        XCTAssertFalse(
            app.descendants(matching: .any)["onboarding.ending.day"].exists && app.staticTexts["Day 1,000,000,000"].exists,
            "and it did not jump to the end"
        )

        // Let the time-lapse start, then leave again.
        Thread.sleep(forTimeInterval: 6)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 30)
        app.activate()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.buttons["onboarding.continue"].exists, "30 s away mid-time-lapse did not finish it")
        UITestSupport.snap("interruption-after-return", in: self)

        // Tapping anywhere doesn't advance it either. Taps against an animating app are slow, so hold the
        // clock at Day 30 (Developer Tools' scrubber) and tap everywhere: nothing may change.
        app.switches["developer.ending.scrubToggle"].tap()
        app.buttons["developer.ending.jump"].tap()
        app.buttons["Day 30"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(app.buttons["onboarding.continue"].exists, "no button at Day 30")
        for fraction in [0.25, 0.5, 0.75] {
            for row in [0.3, 0.45, 0.6, 0.75, 0.9] {
                app.coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: row)).tap()
            }
        }
        XCTAssertFalse(app.buttons["onboarding.continue"].exists, "15 taps across the screen did not skip it")
        XCTAssertTrue(UITestSupport.scene("ready", in: app).exists, "and it is still the ending")
        // Release the scrubber: the real clock takes over again.
        app.switches["developer.ending.scrubToggle"].tap()

        // It does finish, on its own clock.
        XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 30), "and the button arrives once it has played")
        UITestSupport.snap("interruption-finished", in: self)
    }
}
