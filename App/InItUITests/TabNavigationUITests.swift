import XCTest

/// Verifies the navigation shell: every tab is reachable and shows its screen.
final class TabNavigationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
    }

    func testAllFiveTabsAreReachable() {
        for title in ["Today", "Explore", "Milo", "Circles", "Profile"] {
            let button = app.tabBars.buttons[title]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(title)")
            button.tap()
            XCTAssertTrue(
                app.navigationBars[title].waitForExistence(timeout: 5) || app.staticTexts[title].waitForExistence(timeout: 2),
                "Screen for \(title) did not appear"
            )
        }
    }
}
