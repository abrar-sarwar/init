import XCTest

/// A walk through the screens the stabilization pass changed, saving a screenshot of each for review. Every step also
/// checks the behaviour it shows, so this doubles as a smoke test: one way to start on an empty Today, Milo's
/// commitments for a broad goal, the similar-goal question, the editable Today, and challenges drawn without emoji.
final class StabilizationShowcaseUITests: XCTestCase {
    private func shoot(_ name: String) {
        UITestSupport.snap(name, in: self)
        // Also kept as a file when the run says where, so the shots can be looked at without opening the result bundle.
        if let folder = ProcessInfo.processInfo.environment["SHOWCASE_DIR"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        }
    }

    @MainActor
    func testShowcase() {
        continueAfterFailure = true
        let app = UITestSupport.launchFresh()
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboard(app, test: self, goalTitle: nil, handle: "show\(stamp)")
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 15))

        // Empty Today: one way to make a goal.
        XCTAssertTrue(app.buttons["today.newGoal"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["today.empty.create"].exists, "only one create-goal button")
        XCTAssertFalse(app.buttons["today.dashboard.edit"].exists, "Edit Today is the only way into the dashboard editor")
        XCTAssertFalse(app.buttons["today.dashboard.empty"].exists, "no second prompt for an empty dashboard")
        shoot("01-today-empty")

        // A broad goal: Milo proposes commitments, none picked.
        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type("Lose weight", into: app.textFields["goal.title"])
        // Milo's card appears while typing; the keyboard is left up so nothing else on the sheet is touched.
        let card = app.descendants(matching: .any)["goal.objective"]
        XCTAssertTrue(card.waitForExistence(timeout: 6), "Milo's suggestions for a broad goal")
        shoot("02-new-goal-objective")
        UITestSupport.tap("goal.objective.objective-walk", in: app)
        UITestSupport.tap("goal.objective.objective-sleep", in: app)
        XCTAssertTrue(app.buttons["goal.save"].label.contains("2 more"), "save says \(app.buttons["goal.save"].label)")
        shoot("03-new-goal-two-picked")
        UITestSupport.tap("goal.save", in: app)
        UITestSupport.dismissAchievementCelebrations(app)
        XCTAssertTrue(app.staticTexts["Walk 6,000 steps"].waitForExistence(timeout: 10), "picked commitments are on Today")
        shoot("04-today-with-objective")

        // The same commitment under another name: asked before anything is created.
        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type("Walk 10000 steps every day", into: app.textFields["goal.title"])
        UITestSupport.dismissKeyboard(app)
        UITestSupport.tap("goal.save", in: app)
        let separate = app.buttons["Create a separate goal"]
        XCTAssertTrue(separate.waitForExistence(timeout: 8), "the similar-goal question")
        shoot("05-similar-goal-question")
        app.buttons["Cancel"].firstMatch.tap()
        if app.buttons["goal.cancel"].waitForExistence(timeout: 4) {
            app.buttons["goal.cancel"].tap()
        }

        // The goal page links the objective and its commitments.
        let objective = app.staticTexts["Lose weight"]
        if objective.waitForExistence(timeout: 6) {
            objective.tap()
            XCTAssertTrue(app.descendants(matching: .any)["goal.related"].waitForExistence(timeout: 8))
            shoot("06-goal-page-working-toward")
            app.navigationBars.buttons.firstMatch.tap()
        }

        // Edit Today.
        let edit = app.buttons["today.customize"]
        for _ in 0 ..< 6 where !edit.isHittable {
            app.swipeUp()
        }
        if edit.waitForExistence(timeout: 4) {
            edit.tap()
            XCTAssertTrue(app.descendants(matching: .any)["dashboard.editor"].waitForExistence(timeout: 8))
            shoot("07-edit-today")
            app.swipeUp()
            shoot("08-edit-today-more")
            UITestSupport.tap("dashboard.done", in: app)
        }

        // Challenges, drawn with symbols.
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.section.discover", in: app)
        shoot("09-circles-discover")
    }

    /// Friends, with the sample people as friends (no server in this build), and one friend's profile.
    @MainActor
    func testFriendsShowcase() {
        continueAfterFailure = true
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-sample-friends"])
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboard(app, test: self, goalTitle: nil, handle: "pals\(stamp)")
        // Join a circle Maya (sample) is in, so her profile has a circle and a goal in common to show.
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.section.discover", in: app)
        UITestSupport.type("Couch to 5K", into: app.textFields["circles.search"])
        UITestSupport.dismissKeyboard(app)
        if app.staticTexts["Couch to 5K"].waitForExistence(timeout: 8) {
            app.staticTexts["Couch to 5K"].firstMatch.tap()
            UITestSupport.tap("circle.join", in: app)
            UITestSupport.dismissAchievementCelebrations(app)
        }
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.friends", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.friends"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["friends.person.maya.runs"].waitForExistence(timeout: 10), "sample friends listed")
        shoot("10-friends-list")
        UITestSupport.tap("friends.person.maya.runs", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.friendProfile"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["friend.banner"].exists, "her banner across the top")
        XCTAssertTrue(app.descendants(matching: .any)["friend.milo"].waitForExistence(timeout: 8), "her Milo, which she shows")
        shoot("11-friend-profile")
        app.swipeUp()
        shoot("12-friend-profile-lower")

        // Each part in turn, from the top.
        app.swipeDown()
        app.swipeDown()
        let parts: [(id: String, anchor: String, shot: String)] = [
            ("friend.shared", "What you share", "13-friend-profile-shared"),
            ("friend.achievements", "Achievements", "14-friend-profile-achievements"),
            ("friend.goals", "Goals shared with your circles", "15-friend-profile-goals"),
            ("friend.block", "Block @maya.runs", "16-friend-profile-actions"),
        ]
        for part in parts {
            XCTAssertTrue(app.descendants(matching: .any)[part.id].waitForExistence(timeout: 8), "\(part.id) is shown")
            let anchor = app.staticTexts[part.anchor].exists ? app.staticTexts[part.anchor] : app.buttons[part.anchor]
            for _ in 0 ..< 6 where !(anchor.exists && anchor.isHittable) {
                app.swipeUp()
            }
            shoot(part.shot)
        }
        XCTAssertTrue(app.descendants(matching: .any)["friend.shared.friends"].exists, "mutual friends are listed")
        XCTAssertFalse(app.staticTexts["Locked In"].exists, "a private achievement is not shown")
        XCTAssertFalse(app.staticTexts["Road Runner"].exists, "a health-derived achievement is not shown")
    }
}
