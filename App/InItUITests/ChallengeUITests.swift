import XCTest

final class ChallengeUITests: XCTestCase {
    /// Find a challenge in Explore, join it with a goal, and see the board; then check achievements.
    func testJoinChallengeFromExploreAndSeeLeaderboard() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.section.discover", in: app)
        let sprint = app.buttons["challenge.row.Two-week consistency sprint"]
        var swipes = 0
        while !(sprint.waitForExistence(timeout: 3) && sprint.isHittable), swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(sprint.exists, "open challenges are listed in Explore")
        UITestSupport.snap("70-explore-challenges", in: self)
        sprint.tap()
        XCTAssertTrue(app.buttons["challenge.join"].waitForExistence(timeout: 8))
        // Looking in from outside, who is taking part and how they are doing stays hidden (ADR 0010).
        XCTAssertTrue(
            app.descendants(matching: .any)["challenge.peopleHidden"].exists,
            "people and standings are hidden until the viewer joins"
        )
        XCTAssertFalse(app.staticTexts["Leaderboard"].exists)
        UITestSupport.snap("71-challenge-detail", in: self)
        app.buttons["challenge.join"].tap()
        XCTAssertTrue(app.buttons["challenge.join.confirm"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["challenge.join.goal"].firstMatch.isSelected, "the onboarding goal is offered and preselected")
        UITestSupport.snap("72-challenge-join", in: self)
        app.buttons["challenge.join.confirm"].tap()
        XCTAssertTrue(app.buttons["challenge.leave"].waitForExistence(timeout: 8), "joined")
        XCTAssertTrue(app.staticTexts["Your part"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Leaderboard"].waitForExistence(timeout: 4), "a competitive challenge shows its board to those in it")
        UITestSupport.snap("73-challenge-joined", in: self)

        // The challenge follows the user to Today.
        UITestSupport.tab("Today", in: app).tap()
        let onToday = app.buttons["challenge.row.Two-week consistency sprint"]
        swipes = 0
        while !onToday.waitForExistence(timeout: 3), swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(onToday.exists, "joined challenges show on Today")
        UITestSupport.snap("74-today-challenges", in: self)

        // Joining earned "Game on", which unlocks Cowboy Milo.
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.achievements", in: app)
        let gameOn = app.buttons["achievement.first-challenge"]
        XCTAssertTrue(gameOn.waitForExistence(timeout: 8), "Game on is in the gallery")
        gameOn.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Unlocked for Milo: Cowboy Milo'")).firstMatch
                .waitForExistence(timeout: 6),
            "the detail says which Milo piece it unlocked"
        )
        UITestSupport.snap("75-achievements", in: self)
    }

    /// A circle owner creates a challenge; picking a sensitive area removes the competitive option.
    func testCircleOwnerCreatesChallenge() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.create", in: app)
        UITestSupport.type("Book Club", into: app.textFields["circle.name"])
        UITestSupport.dismissKeyboard(app)
        app.swipeUp()
        UITestSupport.tap("circle.save", in: app)
        XCTAssertTrue(app.staticTexts["Book Club"].waitForExistence(timeout: 5))
        UITestSupport.tap("circle.celebration.enter", in: app)
        UITestSupport.tap("circle.menu", in: app)
        UITestSupport.tap("circle.manage.newChallenge", in: app)
        UITestSupport.type("Read 500 pages together", into: app.textFields["challenge.editor.title"])
        UITestSupport.dismissKeyboard(app)
        XCTAssertTrue(app.buttons["challenge.editor.kind.competitive"].waitForExistence(timeout: 4))
        UITestSupport.tap("challenge.editor.measure.count", in: app)
        UITestSupport.type("500", into: app.textFields["challenge.editor.target"])
        UITestSupport.type("pages", into: app.textFields["challenge.editor.unit"])
        UITestSupport.dismissKeyboard(app)
        UITestSupport.snap("76-challenge-editor", in: self)
        // Choosing a sensitive area takes ranking off the table.
        UITestSupport.tap("challenge.editor.category.recovery", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["challenge.editor.sensitive"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["challenge.editor.kind.competitive"].exists, "no competition for sensitive goals")
        UITestSupport.snap("77-challenge-editor-sensitive", in: self)
        UITestSupport.tap("challenge.editor.category.recovery", in: app)
        UITestSupport.tap("challenge.editor.category.reading", in: app)
        UITestSupport.tap("challenge.editor.save", in: app)
        let created = app.buttons["challenge.row.Read 500 pages together"]
        XCTAssertTrue(created.waitForExistence(timeout: 8), "the new challenge is listed in the circle")
        created.tap()
        // The onboarding goal counts pages in the reading category, so it fits.
        UITestSupport.tap("challenge.join", in: app)
        UITestSupport.tap("challenge.join.confirm", in: app)
        XCTAssertTrue(app.buttons["challenge.leave"].waitForExistence(timeout: 8))
        UITestSupport.snap("78-circle-challenge-joined", in: self)
    }
}
