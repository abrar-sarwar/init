import XCTest

final class AchievementsUITests: XCTestCase {
    /// The first goal from onboarding unlocks "First step": the celebration appears once, blocks nothing
    /// afterwards, and the gallery on Profile shows it as earned with the rest locked.
    func testCelebrationThenGallery() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self, dismissCelebrations: false)

        let dismiss = app.buttons["achievement.celebration.dismiss"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 20), "the unlock is celebrated")
        XCTAssertTrue(app.descendants(matching: .any)["achievement.celebration"].exists)
        UITestSupport.snap("60-achievement-celebration", in: self)
        UITestSupport.dismissAchievementCelebrations(app)
        XCTAssertFalse(dismiss.exists, "each unlock is celebrated once")

        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.achievements", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.achievements"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["achievements.summary"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["achievement.first-goal"].waitForExistence(timeout: 8), "the earned badge is in the gallery")
        XCTAssertTrue(
            app.buttons["achievement.century-club"].exists || app.buttons["achievement.seven-days"].exists,
            "locked badges are listed too"
        )
        UITestSupport.snap("61-achievement-gallery", in: self)

        app.buttons["achievement.first-goal"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.achievement.detail"].waitForExistence(timeout: 5))
        UITestSupport.snap("62-achievement-detail", in: self)
    }
}
