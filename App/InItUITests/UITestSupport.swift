import XCTest

/// Shared helpers: fresh app launch, account creation, onboarding, screenshots.
enum UITestSupport {
    static var screenshotDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["INIT_SCREENSHOT_DIR"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// - Parameter showsTour: most tests aren't about the walkthrough and the leaf reveal that follow
    ///   onboarding, which would cover the app they are testing, so they are turned off unless asked for.
    static func launchFresh(
        extraArguments: [String] = [], environment: [String: String] = [:], showsTour: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--reset-local-store", "--ui-test-local-backend", "-AppleLanguages", "(en)"] + extraArguments
        app.launchEnvironment.merge(environment) { _, new in new }
        if !showsTour {
            app.launchArguments.append("--ui-test-no-tour")
        }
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
        dismissKeyboard(app)
        let reveal = app.buttons["\(id).reveal"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 5), "missing reveal for \(id)")
        reveal.tap()
        type(text, into: app.textFields[id])
    }

    /// The software keyboard covers footers and submit buttons; dismiss it first.
    static func dismissKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        // Forms with a keyboard Done button: use it, like a person would. A swipe there can miss.
        // New Goal puts its own "hide keyboard" button beside Create goal instead of a keyboard toolbar.
        // It comes in with the keyboard, so give it a moment.
        let inlineDone = app.buttons["keyboard.done"]
        let done = inlineDone.waitForExistence(timeout: 1.5) ? inlineDone : app.toolbars.buttons["Done"]
        if done.exists, done.isHittable {
            done.tap()
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
            if XCTWaiter().wait(for: [gone], timeout: 2) == .completed {
                return
            }
        }
        // Scroll views dismiss interactively; a Return key would add blank lines to multi-line composers.
        app.swipeDown()
        if app.keyboards.firstMatch.exists, app.keyboards.buttons["Return"].exists || app.keyboards.buttons["return"].exists {
            let hasMultiline = app.textViews.firstMatch.exists
            if !hasMultiline {
                app.typeText("\n")
            }
        }
    }

    /// An unlock celebration covers everything until it is tapped. Tests that are not about achievements
    /// clear one that is on screen before acting on whatever is underneath it.
    static func clearAchievementCelebration(_ app: XCUIApplication) {
        let dismiss = app.buttons["achievement.celebration.dismiss"]
        var guardCount = 0
        while dismiss.exists, guardCount < 6 {
            dismiss.tap()
            _ = dismiss.waitForNonExistence(timeout: 2)
            guardCount += 1
        }
    }

    /// The ending is a mandatory time-lapse: "I'm InIt" does not exist until it is over (about
    /// 17 seconds), and nothing on screen can end it early.
    static func finishEnding(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["onboarding.continue"]
        XCTAssertTrue(
            button.waitForExistence(timeout: 45),
            "the ending's button appears when the time-lapse finishes",
            file: file,
            line: line
        )
        button.tap()
    }

    /// Opens a menu and taps one of its items. A tap on the menu button can be swallowed while an
    /// achievement celebration is still fading out, so the menu is opened again if its items don't appear.
    static func tapMenuItem(_ item: String, inMenu menu: String, in app: XCUIApplication) {
        dismissAchievementCelebrations(app)
        for _ in 0 ..< 3 {
            tap(menu, in: app)
            if app.buttons[item].waitForExistence(timeout: 3) {
                break
            }
        }
        tap(item, in: app)
    }

    /// Checks in on the first goal that is waiting: the button on its row.
    static func tapCheckIn(in app: XCUIApplication) {
        clearAchievementCelebration(app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'today.quick.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "a goal is waiting for a check-in")
        tap(row.identifier, in: app)
    }

    static func tap(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 8) {
        if id != "achievement.celebration.dismiss" {
            clearAchievementCelebration(app)
        }
        dismissKeyboard(app)
        let button = app.buttons[id]
        // Creating and joining a circle are in the menu behind the plus on Circles.
        if id == "circles.create" || id == "circles.join", !button.exists, app.buttons["circles.add"].waitForExistence(timeout: timeout) {
            app.buttons["circles.add"].tap()
        }
        // Controls below the fold may not be in the hierarchy yet: scroll toward them like a person would.
        var swipes = 0
        while !button.waitForExistence(timeout: swipes == 0 ? timeout / 2 : 1), swipes < 12 {
            nudge(app, towardsEnd: true)
            swipes += 1
        }
        guard button.exists else {
            XCTFail("missing button \(id)")
            return
        }
        // Read the same XCUIElement properties for polling and failure diagnostics.
        let ready = NSPredicate { _, _ in
            button.exists && button.isEnabled && isReachable(button, in: app)
        }
        for attempt in 0 ..< 14 {
            let enabled = XCTNSPredicateExpectation(predicate: ready, object: nil)
            let result = XCTWaiter().wait(for: [enabled], timeout: attempt == 0 ? timeout / 2 : 1)
            // The control can settle between the waiter's final poll and the next scroll.
            if result == .completed || ready.evaluate(with: nil) {
                button.tap()
                return
            }
            bringCloser(button, in: app)
        }
        // The final scroll may have brought the button into view after the last timed poll.
        if ready.evaluate(with: nil) {
            button.tap()
            return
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
                "enabled=\(button.exists && button.isEnabled) hittable=\(button.exists && isReachable(button, in: app)) " +
                "frame=\(button.exists ? button.frame : .zero) window=\(window)"
        )
    }

    /// On screen and able to take a tap. `isHittable` records a failure of its own when asked about
    /// something scrolled off to the side, so it is only consulted for what is on screen.
    static func isReachable(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let window = app.windows.firstMatch.frame
        let frame = element.frame
        guard !frame.isEmpty, window.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
        // The floating tab bar sits over the content, and isHittable still says yes for what's
        // underneath it: a tap there lands on the bar. Treat that strip as covered.
        let tab = app.buttons["tab.today"]
        // Only when the bar is really on screen: under a sheet it stays in the hierarchy but isn't hittable.
        // A hidden bar has no valid tap point, and asking whether it's hittable then fails the test:
        // check that its frame is on screen first.
        if !element.identifier.hasPrefix("tab."), tab.exists, !tab.frame.isEmpty,
           window.contains(CGPoint(x: tab.frame.midX, y: tab.frame.midY)), tab.isHittable,
           frame.midY > tab.frame.minY - 8 {
            return false
        }
        return element.isHittable
    }

    /// One short scroll toward an element that is off screen or covered: sideways along its own row
    /// when it is off to the left or right, otherwise up or down.
    static func bringCloser(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let bounds = window.frame
        guard element.exists, !element.frame.isEmpty else {
            nudge(app, towardsEnd: true)
            return
        }
        let frame = element.frame
        if frame.midX > bounds.maxX || frame.midX < bounds.minX {
            let row = min(max(frame.midY, bounds.minY + 80), bounds.maxY - 80) / bounds.height
            let forward = frame.midX > bounds.maxX
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.8 : 0.2, dy: row))
            let to = window.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.3 : 0.7, dy: row))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
            return
        }
        // Something scrolled past the top needs the opposite gesture from something still below the
        // fold. Anything in the lower part of the screen may be under the floating tab bar.
        nudge(app, towardsEnd: frame.midY >= bounds.height * 0.5)
    }

    /// Activates a goal's navigation control by its displayed title.
    static func openGoal(_ title: String, in app: XCUIApplication) {
        let goal = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "today.goal.", title
        )).firstMatch
        guard goal.waitForExistence(timeout: 8) else {
            XCTFail("Missing goal row for \(title)")
            return
        }
        let scroll = app.scrollViews.firstMatch
        for _ in 0 ..< 6 {
            if isReachable(goal, in: app) {
                goal.tap()
                return
            }
            scroll.swipeUp()
        }
        guard isReachable(goal, in: app) else {
            XCTFail("Goal row for \(title) is outside the scroll viewport")
            return
        }
        goal.tap()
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
        screenshots: Bool = false,
        dismissCelebrations: Bool = true
    ) -> XCUIApplication {
        let stamp = createAccount(app, test: test, screenshots: screenshots)
        onboard(
            app, test: test, goalTitle: goalTitle, handle: "sam\(stamp)", participation: participation, screenshots: screenshots,
            dismissCelebrations: dismissCelebrations
        )
        return app
    }

    /// Unlock celebrations appear over everything, once, and wait for a tap. Tests that aren't about
    /// them dismiss whatever is queued so the screen underneath can be reached.
    static func dismissAchievementCelebrations(_ app: XCUIApplication, timeout: TimeInterval = 4) {
        // The ordinary unlock card, or the full-screen milestone for a big one.
        let card = app.buttons["achievement.celebration.dismiss"]
        let milestone = app.buttons["milestone.celebration.dismiss"]
        while card.waitForExistence(timeout: timeout) || milestone.exists {
            (card.exists ? card : milestone).tap()
        }
    }

    /// Welcome (where Milo says hello) → create an email account. Leaves the app on the personal
    /// introduction. Returns a number unique enough to build a username from.
    @discardableResult
    static func createAccount(_ app: XCUIApplication, test: XCTestCase, screenshots: Bool = false) -> Int {
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        XCTAssertTrue(
            app.descendants(matching: .any)["auth.milo.line"].waitForExistence(timeout: 8),
            "Milo introduces himself before sign-in"
        )
        openSignUp(app)
        if screenshots {
            snap("01-welcome", in: test)
        }
        tap("auth.email.continue", in: app)
        // The welcome screen fades in from the splash; a tap landing mid-fade can be dropped.
        if !app.textFields["auth.email"].waitForExistence(timeout: 3) {
            tap("auth.email.continue", in: app)
        }
        type("tester\(stamp)@example.com", into: app.textFields["auth.email"])
        XCTAssertFalse(app.textFields["auth.confirm"].exists || app.secureTextFields["auth.confirm"].exists, "one password field only")
        typePassword("password123", id: "auth.password", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["auth.password.valid"].waitForExistence(timeout: 4),
            "the password rule is answered as it is typed"
        )
        if screenshots {
            snap("02-create-account", in: test)
        }
        tap("auth.submit", in: app)
        XCTAssertTrue(scene("name", in: app).waitForExistence(timeout: 10), "onboarding starts with personal introduction after sign-in")
        return stamp
    }

    /// The welcome's two doors: "Let's grow" (new) or "I already have an account". Either one shows
    /// the ways in, Google and email.
    static func openSignUp(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["auth.start"].waitForExistence(timeout: 10), "the welcome offers Let's grow")
        // The buttons rise into place after Milo's entrance and the words; tap once they are there.
        _ = app.staticTexts["Small steps. Big growth."].waitForExistence(timeout: 12)
        Thread.sleep(forTimeInterval: 1.4)
        tap("auth.start", in: app)
        assertWaysIn(app)
    }

    /// Email is always offered. Google is offered only when it can work: in tests that is when the run supplies
    /// Google's labelled test double (`--ui-test-google*`); the local test backend has no Google client id, and a
    /// sign-in method that can't work is not shown (friends-beta rule).
    static func assertWaysIn(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["auth.email.continue"].waitForExistence(timeout: 5), "the welcome offers email")
        let googleExpected = app.launchArguments.contains { $0.hasPrefix("--ui-test-google") }
        XCTAssertEqual(app.buttons["auth.google"].exists, googleExpected, "Google is offered only when it can work")
    }

    static func openSignIn(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["auth.signIn"].waitForExistence(timeout: 10), "the welcome offers signing in")
        _ = app.staticTexts["Small steps. Big growth."].waitForExistence(timeout: 12)
        Thread.sleep(forTimeInterval: 1.4)
        tap("auth.signIn", in: app)
        assertWaysIn(app)
    }

    /// Settings (sign out, delete account, the tour, the activity log) is opened from the gear on Profile.
    static func openSettings(_ app: XCUIApplication) {
        tap("profile.settings", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.settings"].waitForExistence(timeout: 8), "Settings opens from Profile")
    }

    /// A destination in the floating tab bar, by its visible title ("Today", "Explore", ...).
    /// The bar is the app's own, so its buttons are addressed directly rather than through the
    /// system tab-bar query.
    static func tab(_ title: String, in app: XCUIApplication) -> XCUIElement {
        clearAchievementCelebration(app)
        return app.buttons["tab.\(title.lowercased())"]
    }

    static func scene(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["onboarding.scene.\(name)"]
    }

    /// What the Apple Health step must show: Milo's line, the headline, the five readings and both buttons.
    static func assertAppleHealthStep(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let everything = app.descendants(matching: .any)
        XCTAssertTrue(
            scene("appleHealth", in: app).waitForExistence(timeout: 6),
            "the Apple Health step is on screen",
            file: file,
            line: line
        )
        XCTAssertTrue(everything["onboarding.milo.line"].exists, "Milo is on the Apple Health step", file: file, line: line)
        XCTAssertTrue(app.staticTexts["Less logging. More living."].exists, file: file, line: line)
        // Only the readings the person's commitments could use are listed. When none could (everything
        // is checked in by hand) the step says so and has nothing to connect.
        // Matched by identifier, not title: the readings depend on the commitment (a running goal lists
        // "Running workouts"), so a fixed list of titles goes stale.
        let listed = everything.matching(NSPredicate(format: "identifier BEGINSWITH %@", "onboarding.health.category."))
            .allElementsBoundByIndex
        let nothingToCount = everything["onboarding.health.nothingToCount"].exists
        XCTAssertTrue(
            nothingToCount != !listed.isEmpty,
            "either the readings are listed or the step says there is nothing to count",
            file: file,
            line: line
        )
        let connect = app.buttons["onboarding.health.connect"]
        let unavailable = everything["onboarding.health.unavailable"].exists
        if nothingToCount {
            // Nothing to connect: no Connect button at all, and a plain Continue.
            XCTAssertFalse(connect.exists, "no Connect button when nothing can be counted", file: file, line: line)
            XCTAssertEqual(app.buttons["onboarding.continue"].label, "Continue", file: file, line: line)
        } else {
            XCTAssertTrue(connect.exists, file: file, line: line)
            XCTAssertEqual(connect.label, "Connect Apple Health", file: file, line: line)
            XCTAssertEqual(app.buttons["onboarding.continue"].label, unavailable ? "Continue" : "Maybe later", file: file, line: line)
        }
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

    /// Onboarding after sign-in, from the personal introduction to the app:
    /// name → interests → first goal and commitment → Apple Health → shared pod and how to grow → friends → ready.
    /// - Parameters:
    ///   - participation: How the person prefers to grow. Today opens after setup.
    ///   - connectHealth: tap Connect on the Apple Health step instead of "Maybe later". Only for
    ///     launches with `--ui-test-apple-health`, where the request is a labelled stand-in.
    static func onboard(
        _ app: XCUIApplication,
        test: XCTestCase,
        goalTitle: String? = "Read 20 pages",
        displayName: String? = "Sam Rivera",
        handle: String?,
        participation: String = "independently",
        connectHealth: Bool? = nil,
        screenshots: Bool = false,
        dismissCelebrations: Bool = true
    ) {
        onboardToAppleHealth(app, test: test, goalTitle: goalTitle, displayName: displayName, handle: handle, screenshots: screenshots)
        finishOnboarding(app, test: test, participation: participation, connectHealth: connectHealth, screenshots: screenshots)
        if dismissCelebrations {
            dismissAchievementCelebrations(app)
        }
    }

    /// Advances once and verifies the destination before interacting with its controls.
    static func proceed(to next: String, in app: XCUIApplication) {
        dismissKeyboard(app)
        let button = app.buttons["onboarding.continue"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), "missing onboarding Continue")
        XCTAssertTrue(button.isEnabled, "the current onboarding scene can continue")
        button.tap()
        XCTAssertTrue(scene(next, in: app).waitForExistence(timeout: 10), "onboarding should reach \(next)")
    }

    /// Name → interests → first goal and commitment, stopping on the Apple Health step.
    static func onboardToAppleHealth(
        _ app: XCUIApplication,
        test: XCTestCase,
        goalTitle: String? = "Read 20 pages",
        displayName: String? = "Sam Rivera",
        handle: String?,
        interests: [String] = ["reading", "fitness"],
        screenshots: Bool = false
    ) {
        func shot(_ name: String) {
            if screenshots {
                snap(name, in: test)
            }
        }
        func proceed(to next: String) {
            Self.proceed(to: next, in: app)
        }
        // Milo introduces himself on the welcome screen, before authentication.
        XCTAssertTrue(scene("name", in: app).waitForExistence(timeout: 10), "onboarding starts with personal introduction after sign-in")
        if let displayName {
            replaceText(displayName, in: app.textFields["onboarding.displayName"])
        }
        dismissKeyboard(app)
        shot("04-onboarding-name")
        // The name and the username are separate screens.
        proceed(to: "username")
        if let handle {
            replaceText(handle, in: app.textFields["onboarding.handle"])
        }
        dismissKeyboard(app)
        XCTAssertTrue(
            app.descendants(matching: .any)["onboarding.handle.available"].waitForExistence(timeout: 6),
            "the username is confirmed available before continuing"
        )
        shot("04b-onboarding-username")

        // 3. Interests
        proceed(to: "interests")
        interests.forEach { tap("onboarding.interest.\($0)", in: app) }
        let selected = NSPredicate(format: "isSelected == true")
        let picked = interests.map { XCTNSPredicateExpectation(predicate: selected, object: app.buttons["onboarding.interest.\($0)"]) }
        XCTAssertEqual(XCTWaiter().wait(for: picked, timeout: 4), .completed, "the tapped interests are the selected ones")
        // Interests beyond the first nine sit under "More to grow"; one not picked may not be on screen.
        if !interests.contains("music"), app.buttons["onboarding.interest.music"].exists {
            XCTAssertFalse(app.buttons["onboarding.interest.music"].isSelected)
        }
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
            XCTAssertTrue(
                app.descendants(matching: .any)["onboarding.goal.saved"].waitForExistence(timeout: 6),
                "accepting a commitment adds it to the list"
            )
            proceed(to: "appleHealth")
        } else {
            proceed(to: "appleHealth")
        }

        // 5. Apple Health: for every goal, straight after the commitment.
        assertAppleHealthStep(in: app)
        shot("08-onboarding-apple-health")
    }

    /// From the Apple Health step to the app: Connect or "Maybe later" → shared pod → friends → ready.
    static func finishOnboarding(
        _ app: XCUIApplication,
        test: XCTestCase,
        participation: String = "independently",
        connectHealth: Bool? = nil,
        screenshots: Bool = false
    ) {
        func shot(_ name: String) {
            if screenshots {
                snap(name, in: test)
            }
        }
        func proceed(to next: String) {
            Self.proceed(to: next, in: app)
        }
        // Both ways out of Apple Health lead to the pod.
        assertAppleHealthStep(in: app)
        let simulated = app.launchArguments.contains("--ui-test-apple-health")
        if connectHealth ?? simulated {
            XCTAssertTrue(simulated, "UI tests only tap Connect against the stand-in; the system Health sheet is not driven")
            XCTAssertTrue(app.staticTexts["Simulated Apple Health setup (development)"].exists)
            tap("onboarding.health.connect", in: app)
            XCTAssertTrue(scene("circles", in: app).waitForExistence(timeout: 6), "Connect advances to the shared pod")
        } else {
            proceed(to: "circles")
        }

        // 6. Circles: friends arrive and come together; how to grow is chosen here.
        XCTAssertFalse(scene("personalize", in: app).exists, "onboarding has no customize-Milo step")
        shot("10-onboarding-circles-start")
        if screenshots {
            // Let the other peas settle into the pod before the second picture.
            _ = app.staticTexts["Things are better with your people."].waitForExistence(timeout: 4)
            shot("11-onboarding-circles-pod")
        }
        tap("onboarding.participation.\(participation)", in: app)
        shot("12-onboarding-participation")

        // 8. Ready
        proceed(to: "ready")
        shot("13-onboarding-ready")
        UITestSupport.finishEnding(in: app)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10), "the app opens after onboarding")
    }
}

extension XCTestCase {
    func wait(for expectations: [XCTestExpectation], timeout: TimeInterval) {
        let waiter = XCTWaiter()
        _ = waiter.wait(for: expectations, timeout: timeout)
    }
}
