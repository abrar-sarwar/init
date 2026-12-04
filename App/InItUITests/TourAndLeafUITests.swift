import XCTest

/// The walkthrough over the real app, and the First Leaf reveal that follows it.
final class TourAndLeafUITests: XCTestCase {
    static let lines = [
        "This is where we show up every day.",
        "Want to grow something new? Let's plant another goal!",
        "Find inspiration and see what others are growing!",
        "Growing is better together!",
        "Find your friends and keep each other going!",
        "Make this space yours! Add a picture and tell us about yourself.",
        "And I'm Milo! Every time you grow, I grow with you.",
    ]

    private func overlay(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["tutorial.overlay"]
    }

    @MainActor
    private func startTour() -> XCUIApplication {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh(showsTour: true)
        UITestSupport.createAccountAndOnboard(app, test: self)
        return app
    }

    @MainActor
    func testTourWalksTheRealAppAndEndsInTheLeaf() {
        let app = startTour()
        XCTAssertTrue(overlay(app).waitForExistence(timeout: 15), "the tour starts by itself after onboarding")
        let started = Date()
        for (index, line) in Self.lines.enumerated() {
            XCTAssertTrue(app.staticTexts[line].waitForExistence(timeout: 14), "step \(index + 1) says: \(line)")
            UITestSupport.snap("tour-\(index + 1)", in: self)
        }
        // The tour ends in the reveal, with no tap needed.
        let reveal = app.descendants(matching: .any)["screen.firstLeaf"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 14), "the leaf is revealed when the tour ends")
        let duration = Date().timeIntervalSince(started)
        XCTAssertLessThan(duration, 42, "the default tour is about 26 seconds (tests add overhead): \(duration)")
        XCTAssertGreaterThan(duration, 18, "and it wasn't cut short: \(duration)")
        XCTAssertTrue(app.staticTexts["You planted your first goals! Look what we've earned together!"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["firstLeaf.achievement"].exists)
        UITestSupport.snap("leaf-1-reveal", in: self)

        UITestSupport.tap("firstLeaf.equip", in: app)
        UITestSupport.snap("leaf-2-equipping", in: self)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 12), "equipping lands on Today")
        XCTAssertTrue(reveal.waitForNonExistence(timeout: 8), "the reveal closes")
        XCTAssertTrue(overlay(app).waitForNonExistence(timeout: 8), "and nothing of the tour is left")
        UITestSupport.snap("leaf-3-today", in: self)

        // Relaunch: no tour, no second reveal.
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 15))
        XCTAssertFalse(overlay(app).waitForExistence(timeout: 3), "a finished tour is not shown again")
        XCTAssertFalse(app.descendants(matching: .any)["screen.firstLeaf"].exists, "and the leaf is not offered twice")

        // Replay from Profile, then skip: still no second reward.
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.openSettings(app)
        UITestSupport.tap("profile.replayTutorial", in: app)
        XCTAssertTrue(overlay(app).waitForExistence(timeout: 8), "the tour can be replayed from Profile")
        UITestSupport.snap("tour-replay", in: self)
        UITestSupport.tap("tutorial.skip", in: app)
        XCTAssertTrue(overlay(app).waitForNonExistence(timeout: 8))
        XCTAssertFalse(
            app.descendants(matching: .any)["screen.firstLeaf"].waitForExistence(timeout: 3),
            "replaying never gives the leaf again"
        )
    }

    @MainActor
    func testSkippingTheTourStillOffersTheLeaf() {
        let app = startTour()
        XCTAssertTrue(overlay(app).waitForExistence(timeout: 15))
        UITestSupport.tap("tutorial.skip", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["screen.firstLeaf"].waitForExistence(timeout: 8),
            "skipping the tour doesn't lose the reward"
        )
        UITestSupport.tap("firstLeaf.equip", in: app)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 12))
    }

    @MainActor
    func testTapsMoveTheTourOnWithoutTouchingTheAppBeneath() {
        let app = startTour()
        XCTAssertTrue(app.staticTexts[Self.lines[0]].waitForExistence(timeout: 15))
        // A tap anywhere (here, where Today's first goal sits) advances the tour, and does not check in.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        XCTAssertTrue(app.staticTexts[Self.lines[1]].waitForExistence(timeout: 6), "a tap moves to the next stop")
        UITestSupport.tap("tutorial.skip", in: app)
        _ = app.descendants(matching: .any)["screen.firstLeaf"].waitForExistence(timeout: 8)
        UITestSupport.tap("firstLeaf.equip", in: app)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["Done"].exists, "nothing was checked in by the tour's taps")
    }
}
