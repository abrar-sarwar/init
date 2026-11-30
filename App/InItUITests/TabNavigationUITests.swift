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
        for (index, (title, screen)) in tabs.enumerated() {
            let button = UITestSupport.tab(title, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(title)")
            button.tap()
            XCTAssertTrue(app.descendants(matching: .any)[screen].waitForExistence(timeout: 5), "Screen for \(title) did not appear")
            UITestSupport.snap("6\(index)-tab-\(title.lowercased())", in: self)
        }
    }
}

/// The same five tabs with the device in dark mode, with a screenshot of each for visual review.
final class DarkModeUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.appearance = .light
        super.tearDown()
    }

    func testFiveTabsRenderInDarkMode() {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .dark
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        let tabs = [
            ("Today", "screen.today"),
            ("Explore", "screen.explore"),
            ("Milo", "screen.milo"),
            ("Circles", "screen.circles"),
            ("Profile", "screen.profile")
        ]
        for (index, (title, screen)) in tabs.enumerated() {
            let button = UITestSupport.tab(title, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(title)")
            button.tap()
            XCTAssertTrue(
                app.descendants(matching: .any)[screen].waitForExistence(timeout: 5),
                "Screen for \(title) did not appear in dark mode"
            )
            UITestSupport.snap("7\(index)-dark-\(title.lowercased())", in: self)
        }
    }
}
