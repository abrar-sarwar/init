import XCTest

final class WrappedUITests: XCTestCase {
    /// Recap -> Wrapped story -> share preview. A health-derived or private stat never starts on, and the
    /// preview (with its card) is on screen before any share control does anything.
    func testStoryThenSharePreview() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)

        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.recap", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.recap"].waitForExistence(timeout: 8))
        UITestSupport.tap("recap.wrapped", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.wrapped"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["wrapped.story"].waitForExistence(timeout: 8))
        UITestSupport.snap("70-wrapped-story-intro", in: self)

        app.swipeLeft()
        UITestSupport.snap("71-wrapped-story-next", in: self)

        app.buttons["Month"].tap()
        UITestSupport.snap("72-wrapped-month", in: self)
        app.buttons["Week"].tap()

        UITestSupport.tap("wrapped.share", in: app)
        UITestSupport.snap("72b-after-share-tap", in: self)
        XCTAssertTrue(app.descendants(matching: .any)["screen.wrapped.preview"].waitForExistence(timeout: 8))
        XCTAssertTrue(
            app.descendants(matching: .any)["wrapped.preview.card"].waitForExistence(timeout: 8),
            "the card is shown before sharing"
        )
        XCTAssertTrue(app.buttons["wrapped.export"].exists)
        UITestSupport.snap("73-wrapped-share-preview", in: self)

        app.swipeUp()
        UITestSupport.snap("74-wrapped-share-toggles", in: self)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        UITestSupport.tap("wrapped.settings", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.wrapped.settings"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.switches["wrapped.pref.weekly"].value as? String, "0", "the ready notification is off by default")
        UITestSupport.snap("75-wrapped-settings", in: self)
    }
}
