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
        let tabs = [
            ("Today", "screen.today"),
            ("Explore", "screen.explore"),
            ("Milo", "screen.milo"),
            ("Circles", "screen.circles"),
            ("Profile", "screen.profile")
        ]
        for (title, screen) in tabs {
            let button = UITestSupport.tab(title, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(title)")
            button.tap()
            XCTAssertTrue(app.descendants(matching: .any)[screen].waitForExistence(timeout: 5), "Screen for \(title) did not appear")
        }
    }
}
