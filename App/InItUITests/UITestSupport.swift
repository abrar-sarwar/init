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
        while !button.waitForExistence(timeout: swipes == 0 ? timeout / 2 : 1), swipes < 12 {
            nudge(app, towardsEnd: true)
            swipes += 1
        }
        XCTAssertTrue(button.exists, "missing button \(id)")
        // Screens re-render as async data lands; wait until the control is settled and hittable.
        for attempt in 0 ..< 14 {
            let enabled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true"),
                object: button
            )
            if XCTWaiter().wait(for: [enabled], timeout: attempt == 0 ? timeout / 2 : 1) == .completed {
                button.tap()
                return
            }
            // Bring it into view from whichever side it is on: something scrolled past the top needs
            // the opposite gesture from something still below the fold.
            let window = app.windows.firstMatch.frame
            nudge(app, towardsEnd: !(button.exists && button.frame.midY < window.height * 0.5))
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "99-FAIL-\(id)"
        shot.lifetime = .keepAlways
        XCTContext.runActivity(named: "failure screenshot") { $0.add(shot) }
        if let dir = screenshotDirectory {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("FAIL-\(id).png"))
        }
        let matches = app.buttons.matching(identifier: id).count
        let window = app.windows.firstMatch.frame
        XCTFail(
            "button \(id) never became hittable: matches=\(matches) exists=\(button.exists) " +
                "enabled=\(button.exists && button.isEnabled) hittable=\(button.exists && button.isHittable) " +
                "frame=\(button.exists ? button.frame : .zero) window=\(window)"
        )
    }

    /// A short, inertia-free scroll of about a fifth of the screen. A full swipe overshoots on
    /// screens whose scrolling area is small (the wardrobe sits between a preview and a footer),
    /// so the control being looked for jumps from below the fold to above it and back.
    static func nudge(_ app: XCUIApplication, towardsEnd: Bool) {
        let window = app.windows.firstMatch
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsEnd ? 0.74 : 0.6))
        let to = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsEnd ? 0.56 : 0.78))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
    }

    /// Create account → finish onboarding with a first goal. Returns the app on Today
    /// (or on the tab the chosen `participation` opens).
    @discardableResult
    static func createAccountAndOnboard(
        _ app: XCUIApplication,
        test: XCTestCase,
        goalTitle: String = "Read 20 pages",
        participation: String = "independently",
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

        onboard(app, test: test, goalTitle: goalTitle, handle: "sam\(stamp)", participation: participation, screenshots: screenshots)
        return app
    }

    /// A destination in the floating tab bar, by its visible title ("Today", "Explore", ...).
    /// The bar is the app's own, so its buttons are addressed directly rather than through the
    /// system tab-bar query.
    static func tab(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["tab.\(title.lowercased())"]
    }

    static func scene(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["onboarding.scene.\(name)"]
    }

    /// Replaces whatever a field already holds (onboarding prefills from sign-in).
    static func replaceText(_ text: String, in field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "missing field \(field)")
        field.tap()
        if let existing = field.value as? String, !existing.isEmpty, existing != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        field.typeText(text)
    }

    /// The eight onboarding scenes, from Meet Milo to the app. Starts on Meet Milo.
    /// - Parameter participation: `independently` lands on Today, `withFriends` on Circles, `findCommunity` on Explore.
    static func onboard(
        _ app: XCUIApplication,
        test: XCTestCase,
        goalTitle: String? = "Read 20 pages",
        displayName: String? = "Sam Rivera",
        handle: String?,
        participation: String = "independently",
        screenshots: Bool = false
    ) {
        func shot(_ name: String) {
            if screenshots {
                snap(name, in: test)
            }
        }
        // Taps the main button and waits for the next scene. A tap that lands while the previous
        // scene is still settling can be dropped, so it is retried once.
        func proceed(to next: String) {
            tap("onboarding.continue", in: app)
            if !scene(next, in: app).waitForExistence(timeout: 4) {
                tap("onboarding.continue", in: app)
            }
            XCTAssertTrue(scene(next, in: app).waitForExistence(timeout: 6), "onboarding should reach \(next)")
        }
        // 1. Meet Milo
        XCTAssertTrue(scene("meetMilo", in: app).waitForExistence(timeout: 10), "onboarding opens with Milo")
        shot("03-onboarding-meet-milo")

        // 2. Name
        proceed(to: "name")
        if let displayName {
            replaceText(displayName, in: app.textFields["onboarding.displayName"])
        }
        if let handle {
            replaceText(handle, in: app.textFields["onboarding.handle"])
        }
        dismissKeyboard(app)
        XCTAssertTrue(
            app.descendants(matching: .any)["onboarding.handle.available"].waitForExistence(timeout: 6),
            "the username is confirmed available before continuing"
        )
        shot("04-onboarding-name")

        // 3. Interests
        proceed(to: "interests")
        tap("onboarding.interest.reading", in: app)
        tap("onboarding.interest.fitness", in: app)
        let selected = NSPredicate(format: "isSelected == true")
        let both = [
            XCTNSPredicateExpectation(predicate: selected, object: app.buttons["onboarding.interest.reading"]),
            XCTNSPredicateExpectation(predicate: selected, object: app.buttons["onboarding.interest.fitness"])
        ]
        XCTAssertEqual(XCTWaiter().wait(for: both, timeout: 4), .completed, "the tapped interests are the selected ones")
        XCTAssertFalse(app.buttons["onboarding.interest.finance"].isSelected)
        shot("05-onboarding-interests")

        // 4. First goal: in the person's own words, then Milo's suggested commitment.
        proceed(to: "firstGoal")
        shot("06-onboarding-first-goal")
        if let goalTitle {
            type(goalTitle, into: app.textFields["onboarding.goal.custom"])
            dismissKeyboard(app)
            tap("onboarding.goal.custom.go", in: app)
            XCTAssertTrue(app.buttons["onboarding.goal.accept"].waitForExistence(timeout: 5), "Milo proposes a commitment")
            shot("07-onboarding-commitment")
            tap("onboarding.goal.accept", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["onboarding.goal.saved"].waitForExistence(timeout: 5), "the goal is saved")
            shot("08-onboarding-goal-saved")
        }

        // 5. Personalise Milo
        proceed(to: "personalize")
        if screenshots {
            tap("onboarding.look.accessory.glasses", in: app)
            shot("09-onboarding-personalize")
        }

        // 6. Circles: the pod fills by itself; skipping is always allowed.
        proceed(to: "circles")
        if screenshots {
            shot("10-onboarding-circles-start")
            let skip = app.buttons["onboarding.circles.skip"]
            if skip.exists, skip.isHittable {
                skip.tap()
            }
            shot("11-onboarding-circles-pod")
        }

        // 7. How to grow
        proceed(to: "participation")
        tap("onboarding.participation.\(participation)", in: app)
        shot("12-onboarding-participation")

        // 8. Ready
        proceed(to: "ready")
        shot("13-onboarding-ready")
        tap("onboarding.continue", in: app)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10), "the app opens after onboarding")
    }
}

extension XCTestCase {
    func wait(for expectations: [XCTestExpectation], timeout: TimeInterval) {
        let waiter = XCTWaiter()
        _ = waiter.wait(for: expectations, timeout: timeout)
    }
}
