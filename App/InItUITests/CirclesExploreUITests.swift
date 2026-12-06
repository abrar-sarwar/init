import XCTest

final class CirclesExploreUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
    }

    func testCreateCircleShowsInviteCodeAndAppearsInList() {
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.snap("20-circles-empty", in: self)
        UITestSupport.tap("circles.create", in: app)
        UITestSupport.type("Sunday Long Runs", into: app.textFields["circle.name"])
        UITestSupport.dismissKeyboard(app)
        app.buttons["circle.visibility.inviteOnly"].tap()
        UITestSupport.snap("21-circle-editor", in: self)
        app.swipeUp()
        UITestSupport.tap("circle.save", in: app)
        XCTAssertTrue(app.staticTexts["Sunday Long Runs"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["circle.celebration.line"].waitForExistence(timeout: 5))
        UITestSupport.snap("22-circle-created", in: self)
        UITestSupport.tap("circle.celebration.enter", in: app)
        // Joining unlocks "Day One Crew", whose celebration can arrive just after the tab is tapped and swallow
        // the tap: wait it out, and tap the tab again if the code isn't there.
        let code = app.descendants(matching: .any)["circle.inviteCode"]
        for _ in 0 ..< 3 {
            UITestSupport.dismissAchievementCelebrations(app)
            UITestSupport.tap("circle.tab.members", in: app)
            if code.waitForExistence(timeout: 4) {
                break
            }
        }
        XCTAssertTrue(
            code.exists,
            "owner of an invite-only circle sees its code"
        )
        UITestSupport.snap("23-circle-detail-owner", in: self)
    }

    func testCirclesRecommendsAndJoinsCommunity() {
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.section.recommended", in: app)
        XCTAssertTrue(app.staticTexts["Recommended for you"].waitForExistence(timeout: 8))
        UITestSupport.snap("24-circles-recommended", in: self)
        // Reading was chosen as an interest and the first goal; Couch to 5K is open and fitness-related.
        XCTAssertTrue(app.staticTexts["Couch to 5K"].waitForExistence(timeout: 5))
        app.staticTexts["Couch to 5K"].firstMatch.tap()
        UITestSupport.tap("circle.join", in: app)
        XCTAssertTrue(app.staticTexts["Collective progress"].waitForExistence(timeout: 5))
        UITestSupport.tap("circle.tab.members", in: app)
        XCTAssertTrue(app.buttons["circle.leave"].waitForExistence(timeout: 5), "joined → leave button appears")
        UITestSupport.snap("25-circle-detail-joined", in: self)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        UITestSupport.tap("circles.section.mine", in: app)
        XCTAssertTrue(app.staticTexts["Couch to 5K"].waitForExistence(timeout: 5), "joined community listed under my circles")
    }
}

final class CircleChatUITests: XCTestCase {
    func testJoinCommunityChatAndSeeLeaderboard() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.section.discover", in: app)
        UITestSupport.snap("26-circles-discover", in: self)
        UITestSupport.type("Study Lock-In", into: app.textFields["circles.search"])
        UITestSupport.dismissKeyboard(app)
        XCTAssertTrue(app.staticTexts["Study Lock-In"].waitForExistence(timeout: 8))
        app.staticTexts["Study Lock-In"].firstMatch.tap()
        UITestSupport.tap("circle.join", in: app)
        UITestSupport.tap("circle.tab.members", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["circle.leaderboard"].waitForExistence(timeout: 5),
            "opt-in leaderboard shows for this study circle"
        )
        UITestSupport.snap("31-circle-leaderboard", in: self)
        UITestSupport.tap("circle.chat", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["chat.motd"].waitForExistence(timeout: 5), "message of the day is pinned in chat")
        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        UITestSupport.snap("29-circle-chat-opened", in: self)
        composer.tap()
        composer.typeText("Stats homework, 50 minutes. Go!")
        app.buttons["chat.send"].tap()
        XCTAssertTrue(app.staticTexts["Stats homework, 50 minutes. Go!"].waitForExistence(timeout: 5), "sent message appears live")
        UITestSupport.dismissKeyboard(app)
        UITestSupport.snap("30-circle-chat", in: self)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        UITestSupport.tab("Today", in: app).tap()
        UITestSupport.tap("messages.open", in: app)
        XCTAssertTrue(app.staticTexts["Study Lock-In"].waitForExistence(timeout: 5))
        UITestSupport.snap("32-messages", in: self)
    }
}
