import XCTest

/// InIt AI on the Milo screen with the on-device mock gateway. Runs only in a build made with
/// `AI_MODE=mock` (e.g. `xcodebuild … AI_MODE=mock test`); the default build has AI off and skips it.
final class MiloAIUITests: XCTestCase {
    func testConsentThenGoalFromPlainWords() throws {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Milo", in: app).tap()
        let invitation = app.descendants(matching: .any)["milo.aiInvitation"]
        guard invitation.waitForExistence(timeout: 8) else {
            throw XCTSkip("This build has InIt AI off (AI_MODE=off).")
        }
        UITestSupport.snap("60-milo-ai-invitation", in: self)
        invitation.tap()
        let consent = app.switches["ai.consent.external"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        UITestSupport.snap("61-milo-ai-settings-off", in: self)
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() // the switch itself, not the label
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: consent)
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 5), .completed, "consent switched on")
        let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Development mock'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5), "says where answers come from")
        UITestSupport.snap("62-milo-ai-settings-on", in: self)
        app.navigationBars.buttons["Done"].tap()

        let composer = app.descendants(matching: .any)["milo.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        composer.tap()
        composer.typeText("I want to get healthier and start going to the gym again")
        app.buttons["milo.send"].tap()
        XCTAssertTrue(app.staticTexts["Work out twice a week"].waitForExistence(timeout: 10), "a validated draft, not yet a goal")
        UITestSupport.dismissKeyboard(app)
        UITestSupport.snap("63-milo-ai-proposal", in: self)
        UITestSupport.tap("milo.approve", in: app)
        XCTAssertTrue(app.staticTexts["Added to Today"].waitForExistence(timeout: 5))
        UITestSupport.tab("Today", in: app).tap()
        XCTAssertTrue(app.staticTexts["Work out twice a week"].waitForExistence(timeout: 5), "created through the normal goal path")
        UITestSupport.snap("64-today-with-ai-goal", in: self)
    }

    /// Conversational actions as native cards (mock gateway; numbers from InIt). Screenshots 65–69.
    func testConversationalActionCards() throws {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-reminders"])
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Milo", in: app).tap()
        let invitation = app.descendants(matching: .any)["milo.aiInvitation"]
        guard invitation.waitForExistence(timeout: 8) else {
            throw XCTSkip("This build has InIt AI off (AI_MODE=off).")
        }
        invitation.tap()
        let consent = app.switches["ai.consent.external"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        app.navigationBars.buttons["Done"].tap()

        let composer = app.descendants(matching: .any)["milo.composer"]
        // An achievement celebration can appear at any moment and covers everything; clear it before each step.
        func tap(_ id: String) {
            UITestSupport.clearAchievementCelebration(app)
            UITestSupport.tap(id, in: app)
        }
        func say(_ text: String) {
            UITestSupport.clearAchievementCelebration(app)
            XCTAssertTrue(composer.waitForExistence(timeout: 8))
            composer.tap()
            composer.typeText(text)
            app.buttons["milo.send"].tap()
        }
        func card(_ kind: String, timeout: TimeInterval = 10) -> Bool {
            app.descendants(matching: .any)["milo.action.\(kind)"].waitForExistence(timeout: timeout)
        }

        say("I want to get healthier and start going to the gym again")
        XCTAssertTrue(app.staticTexts["Work out twice a week"].waitForExistence(timeout: 10))
        tap("milo.approve")
        XCTAssertTrue(app.staticTexts["Added to Today"].waitForExistence(timeout: 5))

        say("Twice a week at the gym is too much for me right now")
        XCTAssertTrue(card("adjust_goal"), "an InIt-built adjustment card")
        UITestSupport.dismissKeyboard(app)
        UITestSupport.clearAchievementCelebration(app)
        UITestSupport.snap("65-milo-action-adjust-offered", in: self)
        tap("milo.action.confirm")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Target is now'")).firstMatch
                .waitForExistence(timeout: 5),
            "changed only after the tap"
        )
        UITestSupport.snap("66-milo-action-adjust-done", in: self)

        say("What did I accomplish this week?")
        XCTAssertTrue(card("weekly_summary"), "answered on the device")
        UITestSupport.dismissKeyboard(app)
        UITestSupport.clearAchievementCelebration(app)
        UITestSupport.snap("67-milo-action-weekly-summary", in: self)

        say("I keep forgetting the gym, remind me in the evening")
        XCTAssertTrue(card("add_reminder"), "reminders are available, so the card is offered")
        UITestSupport.dismissKeyboard(app)
        UITestSupport.clearAchievementCelebration(app)
        UITestSupport.snap("68-milo-action-reminder", in: self)
        tap("milo.action.confirm")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Reminder set'")).firstMatch
                .waitForExistence(timeout: 5),
            "set only after the tap"
        )

        say("I have an exam tomorrow and can't focus")
        if card("start_focus") {
            UITestSupport.dismissKeyboard(app)
            UITestSupport.snap("69-milo-action-focus", in: self)
        }
    }

    /// A conversation survives closing the app; Profile > Milo & AI and the history screen. Screenshots 70–74.
    func testConversationSurvivesRelaunchAndSettings() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Milo", in: app).tap()
        let composer = app.descendants(matching: .any)["milo.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        composer.tap()
        composer.typeText("Help me plan a calm evening")
        app.buttons["milo.send"].tap()
        let mine = app.staticTexts["Help me plan a calm evening"]
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        sleep(2) // the reply arrives and is saved
        UITestSupport.dismissKeyboard(app)
        UITestSupport.snap("70-milo-conversation-before-relaunch", in: self)

        // Close the app completely and open it again (no reset).
        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launchArguments += ["--ui-test-local-backend", "--ui-test-no-tour"]
        relaunched.launch()
        UITestSupport.clearAchievementCelebration(relaunched)
        UITestSupport.tab("Milo", in: relaunched).tap()
        let back = relaunched.descendants(matching: .any)["milo.resume"]
        if back.waitForExistence(timeout: 3) {
            back.tap()
        }
        XCTAssertTrue(relaunched.staticTexts["Help me plan a calm evening"].waitForExistence(timeout: 8), "restored after relaunch")
        UITestSupport.snap("71-milo-conversation-after-relaunch", in: self)

        UITestSupport.clearAchievementCelebration(relaunched)
        UITestSupport.tab("Profile", in: relaunched).tap()
        // Milo & AI lives in Settings, opened from the gear on Profile.
        UITestSupport.openSettings(relaunched)
        UITestSupport.tap("profile.miloSettings", in: relaunched)
        XCTAssertTrue(relaunched.descendants(matching: .any)["settings.milo"].waitForExistence(timeout: 5))
        UITestSupport.snap("72-settings-milo-and-ai", in: self)
        UITestSupport.tap("settings.milo.conversations", in: relaunched)
        XCTAssertTrue(relaunched.switches["milo.history.saving"].waitForExistence(timeout: 5))
        XCTAssertTrue(relaunched.staticTexts["Help me plan a calm evening"].waitForExistence(timeout: 5), "listed in history")
        UITestSupport.snap("73-settings-conversations", in: self)
        UITestSupport.tap("milo.history.deleteAll", in: relaunched)
        relaunched.buttons["Delete all"].firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["No saved conversations"].waitForExistence(timeout: 5))
        UITestSupport.snap("74-settings-conversations-deleted", in: self)
    }
}
