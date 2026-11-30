import XCTest

final class ChallengeTimerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testJoinSponsoredChallengeShowsDisclosureAndAddsPrivateGoal() {
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        app.tabBars.buttons["Explore"].tap()
        XCTAssertTrue(app.staticTexts["Challenges"].waitForExistence(timeout: 8))
        let card = app.staticTexts["30-Day Reading Sprint"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.descendants(matching: .any)["challenge.sponsor"].waitForExistence(timeout: 5), "sponsor is disclosed")
        XCTAssertTrue(app.staticTexts["Fictional sample sponsor"].exists, "development sponsors are labelled fictional")
        UITestSupport.snap("50-challenge-detail", in: self)
        UITestSupport.tap("challenge.join", in: app)
        XCTAssertTrue(app.buttons["challenge.redeem"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["challenge.redeem"].isEnabled, "reward locked until the challenge is complete")
        UITestSupport.snap("51-challenge-joined", in: self)
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["30-Day Reading Sprint"].waitForExistence(timeout: 5), "challenge goal appears on Today")
    }

    func testFocusTimerRunsOnDurationGoal() {
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        // Ask Milo for a duration goal, approve it, open it from Today, start the timer.
        app.tabBars.buttons["Milo"].tap()
        let composer = app.descendants(matching: .any)["milo.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        composer.tap()
        composer.typeText("I want to study more")
        app.buttons["milo.send"].tap()
        UITestSupport.tap("milo.approve", in: app)
        app.tabBars.buttons["Today"].tap()
        let goal = app.staticTexts["Study 45 minutes a day"].firstMatch
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        goal.tap()
        UITestSupport.tap("goal.timer", in: app)
        UITestSupport.tap("timer.toggle", in: app)
        let clock = app.staticTexts["timer.clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 5))
        let ticking = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != '00:00'"), object: clock)
        XCTAssertEqual(XCTWaiter().wait(for: [ticking], timeout: 6), .completed, "the clock advances")
        UITestSupport.snap("52-focus-timer", in: self)
        UITestSupport.tap("timer.toggle", in: app) // pause
        XCTAssertTrue(app.buttons["timer.finish"].exists)
    }
}
