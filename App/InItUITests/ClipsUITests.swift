import XCTest

final class ClipsUITests: XCTestCase {
    func testWatchClipLikeAndStartJourney() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Explore", in: app).tap()
        UITestSupport.tap("explore.clips", in: app)
        XCTAssertTrue(app.buttons["clips.startJourney"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Sample post · no footage"].firstMatch.exists, "sample clips are labelled")
        app.buttons["clips.like"].firstMatch.tap()
        UITestSupport.snap("60-clips-feed", in: self)
        app.buttons["clips.startJourney"].firstMatch.tap()
        UITestSupport.snap("61-clips-journey", in: self)
        UITestSupport.tap("clips.journey.confirm", in: app)
        UITestSupport.tap("clips.close", in: app)
        UITestSupport.tab("Today", in: app).tap()
        XCTAssertTrue(app.staticTexts["Practice 20 minutes a day"].waitForExistence(timeout: 5), "the adopted journey is a goal on Today")
        UITestSupport.snap("62-today-after-journey", in: self)
    }
}
