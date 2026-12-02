import XCTest

/// The Apple Health step of onboarding, in the running app: where it sits, what it shows, and both
/// ways out of it. The system Health sheet is never driven from here; `--ui-test-apple-health`
/// swaps in a labelled stand-in for the request itself.
final class AppleHealthOnboardingUITests: XCTestCase {
    @MainActor
    func testUnifiedAppleHealthStepWithDevelopmentFixture() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-apple-health"])
        UITestSupport.createAccountAndOnboard(app, test: self, goalTitle: "Run most mornings", screenshots: true)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).exists)
    }

    /// The device's own Health availability, a goal that has nothing to do with fitness, and "Maybe later".
    @MainActor
    func testMaybeLaterContinuesWithBackAndResume() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboardToAppleHealth(
            app, test: self, goalTitle: "Run most mornings", handle: "kai\(stamp)", interests: ["fitness"]
        )
        UITestSupport.snap("health-01-device-state", in: self)

        // Back returns to the commitment that was just saved; forward comes back here.
        UITestSupport.tap("onboarding.back", in: app)
        XCTAssertTrue(UITestSupport.scene("firstGoal", in: app).waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.goal.saved"].waitForExistence(timeout: 4), "the goal is kept")
        UITestSupport.proceed(to: "appleHealth", in: app)
        UITestSupport.assertAppleHealthStep(in: app)

        // Closing the app on the step and opening it again resumes on the step.
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        UITestSupport.assertAppleHealthStep(in: app)
        UITestSupport.snap("health-02-resumed", in: self)

        // "Maybe later" continues to the shared pod. Going back shows the step again.
        UITestSupport.proceed(to: "circles", in: app)
        UITestSupport.tap("onboarding.back", in: app)
        UITestSupport.assertAppleHealthStep(in: app)

        UITestSupport.finishOnboarding(app, test: self)
        XCTAssertTrue(app.staticTexts["Run most mornings"].waitForExistence(timeout: 6), "the goal stays, on manual check-ins")
    }
}
