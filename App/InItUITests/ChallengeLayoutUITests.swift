import XCTest

/// Requirement 17: the challenge screen fits the phone it is on. The package tests check the challenge
/// parts on their own (kind chips, the cover photo); this walks the whole screen on whatever simulator
/// runs it, the iPhone SE included, before and after joining, and checks that nothing on it is drawn
/// past either edge.
final class ChallengeLayoutUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testChallengeScreenStaysInsideTheScreen() {
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.section.discover", in: app)
        let card = app.staticTexts["30-Day Reading Sprint"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        // The whole window is checked: the screen's own identifier isn't exposed through its scroll view.
        XCTAssertTrue(app.buttons["challenge.join"].waitForExistence(timeout: 6), "the challenge screen opens")
        let screen: XCUIElement = app

        assertWholeScreenInside(app, screen: screen, state: "before joining")
        // Back to the top, join, and check the joined state the same way.
        for _ in 0 ..< 6 {
            app.swipeDown()
        }
        UITestSupport.tap("challenge.join", in: app)
        XCTAssertTrue(app.buttons["challenge.redeem"].waitForExistence(timeout: 6))
        for _ in 0 ..< 6 {
            app.swipeDown()
        }
        assertWholeScreenInside(app, screen: screen, state: "joined")
    }

    /// Scrolls from top to bottom, checking at each stop that every text, button and image on screen lies
    /// between the window's left and right edges.
    @MainActor
    private func assertWholeScreenInside(_ app: XCUIApplication, screen: XCUIElement, state: String) {
        let window = app.windows.firstMatch.frame
        var checked = 0
        var previous = ""
        for _ in 0 ..< 12 {
            let elements = screen.descendants(matching: .staticText).allElementsBoundByIndex
                + screen.descendants(matching: .button).allElementsBoundByIndex
                + screen.descendants(matching: .image).allElementsBoundByIndex
            for element in elements {
                let frame = element.frame
                // Only what is on screen now: rows above or below the window are checked at another stop.
                guard !frame.isEmpty, frame.maxY > window.minY, frame.minY < window.maxY else { continue }
                checked += 1
                XCTAssertGreaterThanOrEqual(
                    frame.minX, window.minX - 0.5,
                    "\(state): '\(element.label)' starts left of the screen: \(frame)"
                )
                XCTAssertLessThanOrEqual(
                    frame.maxX, window.maxX + 0.5,
                    "\(state): '\(element.label)' runs past the right edge (\(window.width) pt): \(frame)"
                )
            }
            // Stop when a swipe no longer moves anything.
            let signature = elements.prefix(6).map { "\($0.label)@\(Int($0.frame.minY))" }.joined(separator: "|")
            if signature == previous {
                break
            }
            previous = signature
            app.swipeUp()
        }
        XCTAssertGreaterThan(checked, 10, "\(state): the screen's contents were actually checked")
    }
}
