import XCTest

/// Shared helpers: fresh app launch, account creation, onboarding, screenshots.
enum UITestSupport {
    static var screenshotDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["INIT_SCREENSHOT_DIR"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func launchFresh() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--reset-local-store", "--ui-test-local-backend", "-AppleLanguages", "(en)"]
        app.launch()
        return app
    }

    /// Saves a full-screen PNG when INIT_SCREENSHOT_DIR is set; always attaches it to the test log.
    static func snap(_ name: String, in test: XCTestCase) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
        if let dir = screenshotDirectory {
            try? shot.pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
        }
    }

    static func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "missing field \(field)")
        field.tap()
        field.typeText(text)
    }

    /// Secure fields reject simulated typing in some simulator configurations; reveal first, then type.
    static func typePassword(_ text: String, id: String, in app: XCUIApplication) {
        let reveal = app.buttons["\(id).reveal"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 5), "missing reveal for \(id)")
        reveal.tap()
        type(text, into: app.textFields[id])
    }

    /// The software keyboard covers footers and submit buttons; dismiss it first.
    static func dismissKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        // Scroll views dismiss interactively; a Return key would add blank lines to multi-line composers.
        app.swipeDown()
        if app.keyboards.firstMatch.exists, app.keyboards.buttons["Return"].exists || app.keyboards.buttons["return"].exists {
            let hasMultiline = app.textViews.firstMatch.exists
            if !hasMultiline {
                app.typeText("\n")
            }
        }
    }

    static func tap(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 8) {
        dismissKeyboard(app)
        let button = app.buttons[id]
        // Controls below the fold may not be in the hierarchy yet: scroll toward them like a person would.
        var swipes = 0
        while !button.waitForExistence(timeout: swipes == 0 ? timeout / 2 : 1.5), swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(button.exists, "missing button \(id)")
        // Screens re-render as async data lands; wait until the control is settled and hittable.
        for _ in 0 ..< 6 {
            let enabled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true"),
                object: button
            )
            if XCTWaiter().wait(for: [enabled], timeout: timeout / 2) == .completed {
                button.tap()
                return
            }
            app.swipeUp(velocity: .slow)
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "99-FAIL-\(id)"
        shot.lifetime = .keepAlways
        XCTContext.runActivity(named: "failure screenshot") { $0.add(shot) }
        if let dir = screenshotDirectory {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("FAIL-\(id).png"))
        }
        XCTFail("button \(id) never became hittable")
    }

    /// Create account → finish onboarding with a first goal. Returns the app on Today.
    @discardableResult
    static func createAccountAndOnboard(
        _ app: XCUIApplication,
        test: XCTestCase,
        goalTitle: String = "Read 20 pages",
        screenshots: Bool = false
    ) -> XCUIApplication {
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        XCTAssertTrue(app.buttons["auth.google"].waitForExistence(timeout: 10), "welcome offers Google")
        if screenshots {
            snap("01-welcome", in: test)
        }
        tap("auth.email.continue", in: app)
        // The welcome screen fades in from the splash; a tap landing mid-fade can be dropped.
        if !app.textFields["auth.email"].waitForExistence(timeout: 3) {
            tap("auth.email.continue", in: app)
        }
        type("tester\(stamp)@example.com", into: app.textFields["auth.email"])
        typePassword("password123", id: "auth.password", in: app)
        typePassword("password123", id: "auth.confirm", in: app)
        if screenshots {
            snap("02-create-account", in: test)
        }
        tap("auth.submit", in: app)

        // Onboarding: profile
        type("Sam Rivera", into: app.textFields["onboarding.displayName"])
        type("sam\(stamp)", into: app.textFields["onboarding.handle"])
        dismissKeyboard(app)
        if screenshots {
            snap("03-onboarding-profile", in: test)
        }
        tap("onboarding.continue", in: app)
        // Interests
        tap("onboarding.interest.reading", in: app)
        tap("onboarding.interest.fitness", in: app)
        let selected = NSPredicate(format: "isSelected == true")
        let both = [
            XCTNSPredicateExpectation(predicate: selected, object: app.buttons["onboarding.interest.reading"]),
            XCTNSPredicateExpectation(predicate: selected, object: app.buttons["onboarding.interest.fitness"])
        ]
        XCTAssertEqual(XCTWaiter().wait(for: both, timeout: 4), .completed, "the tapped interests are the selected ones")
        XCTAssertFalse(app.buttons["onboarding.interest.finance"].isSelected)
        if screenshots {
            snap("04-onboarding-interests", in: test)
        }
        tap("onboarding.continue", in: app)
        // First goal
        type(goalTitle, into: app.textFields["goal.title"])
        dismissKeyboard(app)
        app.buttons["goal.category.reading"].tap()
        type("20", into: app.textFields["goal.target"])
        type("pages", into: app.textFields["goal.unit"])
        dismissKeyboard(app)
        if screenshots {
            snap("05-onboarding-first-goal", in: test)
        }
        app.swipeUp()
        tap("goal.save", in: app)
        XCTAssertTrue(app.staticTexts[goalTitle].waitForExistence(timeout: 5))
        tap("onboarding.continue", in: app)
        // Milo
        if screenshots {
            snap("06-onboarding-milo", in: test)
        }
        tap("onboarding.continue", in: app)
        // Participation
        app.buttons["onboarding.participation.findCommunity"].tap()
        if screenshots {
            snap("07-onboarding-participation", in: test)
        }
        tap("onboarding.continue", in: app)
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10), "should land on Today after onboarding")
        return app
    }
}

extension XCTestCase {
    func wait(for expectations: [XCTestExpectation], timeout: TimeInterval) {
        let waiter = XCTWaiter()
        _ = waiter.wait(for: expectations, timeout: timeout)
    }
}
