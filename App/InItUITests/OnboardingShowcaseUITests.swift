import XCTest

/// Walks the real onboarding and records its key moments, for review: Milo's entrance, interests
/// growing leaves (and one taken away), the first goal with its rhythm, the shared pod and the
/// ending. Also checks the behaviour those moments promise.
final class OnboardingShowcaseUITests: XCTestCase {
    /// Milo walks in with a seed, plants it and says hello; the choices appear when he's done, and a
    /// tap skips the rest.
    @MainActor
    func testWelcomeEntrance() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        let start = app.buttons["auth.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        UITestSupport.snap("41-show-welcome-walking", in: self)
        Thread.sleep(forTimeInterval: 1.2)
        UITestSupport.snap("42-show-welcome-planting", in: self)
        XCTAssertTrue(app.descendants(matching: .any)["auth.milo.line"].waitForExistence(timeout: 4), "Milo says hello once the seed is in")
        XCTAssertTrue(app.staticTexts["Small steps. Big growth."].exists)
        XCTAssertTrue(app.buttons["auth.signIn"].exists, "an existing account has its own way in")
        XCTAssertFalse(app.buttons["auth.google"].exists, "the ways in wait until one of the two choices is made")
        UITestSupport.snap("43-show-welcome-hello", in: self)
        UITestSupport.openSignUp(app)
        UITestSupport.snap("44-show-welcome-ways-in", in: self)

        // Relaunched, a tap on the garden skips straight to the end of the intro.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["garden"].waitForExistence(timeout: 10))
        app.descendants(matching: .any)["garden"].tap()
        XCTAssertTrue(app.staticTexts["Hey, I'm Milo."].waitForExistence(timeout: 2), "a tap skips the intro")
    }

    @MainActor
    func testGrowingThroughOnboarding() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.replaceText("Robin Park", in: app.textFields["onboarding.displayName"])
        UITestSupport.dismissKeyboard(app)
        UITestSupport.snap("45-show-name", in: self)
        UITestSupport.proceed(to: "username", in: app)
        UITestSupport.replaceText("robin\(stamp)", in: app.textFields["onboarding.handle"])
        UITestSupport.dismissKeyboard(app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.handle.available"].waitForExistence(timeout: 6))
        UITestSupport.snap("45b-show-username", in: self)
        UITestSupport.proceed(to: "interests", in: app)
        let garden = app.descendants(matching: .any)["garden"]
        XCTAssertEqual(app.staticTexts["onboarding.interest.count"].label, "NONE PICKED YET")
        UITestSupport.snap("46-show-interests-empty", in: self)

        // Each pick grows a leaf; the garden says so.
        UITestSupport.tap("onboarding.interest.fitness", in: app)
        UITestSupport.snap("47-show-interest-fitness-reacting", in: self)
        XCTAssertTrue(app.staticTexts["Getting stronger? I'm in."].waitForExistence(timeout: 3))
        XCTAssertTrue(garden.label.contains("with one leaf"), "one pick, one leaf: \(garden.label)")
        for interest in ["reading", "music", "creative"] {
            UITestSupport.tap("onboarding.interest.\(interest)", in: app)
        }
        XCTAssertTrue(app.buttons["onboarding.interest.music"].isSelected)
        XCTAssertTrue(garden.label.contains("4 leaves"), garden.label)
        XCTAssertEqual(app.staticTexts["onboarding.interest.count"].label, "4 PICKED")
        UITestSupport.snap("48-show-interests-four", in: self)
        // Taking one back takes its leaf with it.
        UITestSupport.tap("onboarding.interest.reading", in: app)
        XCTAssertFalse(app.buttons["onboarding.interest.reading"].isSelected)
        XCTAssertTrue(garden.label.contains("3 leaves"), garden.label)
        UITestSupport.tap("onboarding.interest.more", in: app)
        XCTAssertTrue(app.buttons["onboarding.interest.sleep"].waitForExistence(timeout: 3), "more interests are a tap away")
        UITestSupport.snap("49-show-interests-more", in: self)

        // The first goal, on chosen days.
        UITestSupport.proceed(to: "firstGoal", in: app)
        UITestSupport.snap("50-show-first-goal", in: self)
        let suggestion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'onboarding.goal.suggestion.'")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 4))
        suggestion.tap()
        XCTAssertTrue(app.buttons["onboarding.goal.accept"].waitForExistence(timeout: 4))
        if app.buttons["onboarding.rhythm.weekdays"].exists {
            UITestSupport.tap("onboarding.rhythm.weekdays", in: app)
            XCTAssertTrue(app.buttons["onboarding.rhythm.day.2"].isSelected, "Monday is on for weekdays")
            XCTAssertFalse(app.buttons["onboarding.rhythm.day.1"].isSelected, "Sunday is a rest day")
        }
        UITestSupport.snap("51-show-commitment-rhythm", in: self)
        UITestSupport.tap("onboarding.goal.accept", in: app)
        // Accepting adds the commitment and returns to the list, so more can be added.
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.goal.saved"].waitForExistence(timeout: 6), "the commitment is listed")
        XCTAssertTrue(garden.label.contains("one pea"), "a commitment is a pea: \(garden.label)")
        UITestSupport.snap("51b-show-commitment-added", in: self)
        // A second commitment: another pea, the first one untouched.
        let another = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'onboarding.goal.suggestion.'")).firstMatch
        XCTAssertTrue(another.waitForExistence(timeout: 4))
        another.tap()
        UITestSupport.tap("onboarding.goal.accept", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.goal.row.1"].waitForExistence(timeout: 6))
        XCTAssertTrue(garden.label.contains("2 peas"), garden.label)
        UITestSupport.snap("51c-show-two-commitments", in: self)
        UITestSupport.proceed(to: "appleHealth", in: app)
        XCTAssertTrue(garden.label.contains("a bud at the top"), "the saved goal is a bud: \(garden.label)")
        UITestSupport.snap("52-show-apple-health", in: self)
        UITestSupport.tap("onboarding.back", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["onboarding.goal.saved"].waitForExistence(timeout: 4),
            "going back shows the saved goal"
        )
        XCTAssertTrue(garden.label.contains("a bud at the top"), "and the garden as it was")
        UITestSupport.snap("53-show-goal-saved", in: self)
        UITestSupport.proceed(to: "appleHealth", in: app)

        // Friends arrive, then come together.
        UITestSupport.proceed(to: "circles", in: app)
        UITestSupport.snap("54-show-circles-arriving", in: self)
        XCTAssertTrue(app.staticTexts["Things are better with your people."].waitForExistence(timeout: 4))
        UITestSupport.snap("55-show-circles-together", in: self)
        UITestSupport.tap("onboarding.participation.withFriends", in: app)
        UITestSupport.proceed(to: "friends", in: app)
        XCTAssertFalse(app.alerts.firstMatch.exists, "nothing asks for contacts on arrival")
        UITestSupport.snap("56-show-friends", in: self)
        UITestSupport.proceed(to: "habit", in: app)
        XCTAssertTrue(app.staticTexts["Great things take time."].exists)
        UITestSupport.snap("56b-show-habit", in: self)
        UITestSupport.proceed(to: "ready", in: app)
        XCTAssertTrue(app.staticTexts["Look what we've grown."].waitForExistence(timeout: 4))
        XCTAssertTrue(garden.label.contains("a pea pod"), garden.label)
        XCTAssertFalse(app.buttons["onboarding.continue"].exists, "no button during the flourish")
        XCTAssertFalse(app.buttons["onboarding.back"].exists, "and no way back")
        UITestSupport.snap("57-show-ready", in: self)
        // The time-lapse: capture each milestone as the counter reaches it. It can't be tapped through.
        let day = app.staticTexts["onboarding.ending.day"]
        XCTAssertTrue(day.waitForExistence(timeout: 12), "the time-lapse starts by itself")
        app.tap()
        XCTAssertFalse(app.buttons["onboarding.continue"].exists, "tapping does not skip it")
        // Element queries stall while the time-lapse animates, so frames are taken by the clock:
        // each just after the counter reaches a milestone (see TimelapseTimeline).
        let started = Date()
        for (name, at) in [
            ("day-1", 0.2),
            ("day-5", 1.8),
            ("day-10", 2.9),
            ("day-30", 4.1),
            ("day-100", 5.6),
            ("day-1000", 7.4),
            ("day-1000000000", 10.3)
        ] {
            Thread.sleep(forTimeInterval: max(0, at - Date().timeIntervalSince(started)))
            UITestSupport.snap("57-\(name)", in: self)
        }
        XCTAssertTrue(app.staticTexts["Big things grow from small beginnings."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Your journey starts today."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 8))
        UITestSupport.snap("57-final", in: self)
        XCTAssertEqual(app.buttons["onboarding.continue"].label, "I'm InIt")
        app.buttons["onboarding.continue"].tap()
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))
        UITestSupport.snap("58-show-today", in: self)
    }
}
