import XCTest

/// Phase 11 measurements on a simulator (a Mac-hosted simulator, not a device: numbers are for comparing builds on the
/// same machine, never absolute). They record metrics and assert only that the app got where it was going.
final class PerformanceUITests: XCTestCase {
    /// What the app spends while the person reads a still screen (Profile), after Today, Milo and Circles were opened
    /// and kept alive behind it. Hidden tabs should cost nothing.
    @MainActor
    func testIdleCostWithTabsKeptAlive() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        for (title, screen) in [
            ("Milo", "screen.milo"),
            ("Circles", "screen.circles"),
            ("Today", "screen.today"),
            ("Profile", "screen.profile")
        ] {
            UITestSupport.tab(title, in: app).tap()
            XCTAssertTrue(app.descendants(matching: .any)[screen].waitForExistence(timeout: 10), "\(title) appears")
        }
        UITestSupport.dismissAchievementCelebrations(app, timeout: 2)
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTCPUMetric(application: app)], options: options) {
            // Nothing is touched: the app is left to idle on Profile.
            Thread.sleep(forTimeInterval: 8)
        }
    }

    /// Cold start into Today for an account that is already signed in.
    @MainActor
    func testColdStartIntoToday() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["screen.today"].waitForExistence(timeout: 20), "Today appears")
            app.terminate()
        }
    }
}
