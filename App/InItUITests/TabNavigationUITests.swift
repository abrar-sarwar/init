import XCTest

/// Verifies the navigation shell: every tab is reachable and shows its screen.
final class TabNavigationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testAllFiveTabsAreReachable() {
        let tabs: [(title: String, screen: String)] = [
            ("Today", "screen.today"),
            ("Explore", "screen.explore"),
            ("Milo", "screen.milo"),
            ("Circles", "screen.circles"),
            ("Profile", "screen.profile"),
        ]
        for tab in tabs {
            let button = app.tabBars.buttons[tab.title]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(tab.title)")
            button.tap()
            XCTAssertTrue(
                app.otherElements[tab.screen].waitForExistence(timeout: 5)
                    || app.scrollViews[tab.screen].waitForExistence(timeout: 1),
                "Screen for \(tab.title) did not appear"
            )
        }
    }

    func testTodayShowsFixtureGoals() {
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["20 minutes of Spanish"].waitForExistence(timeout: 5))
    }
}
