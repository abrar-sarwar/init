import XCTest

/// Focus Mode 2.0 and goal matching: every screen from sample data, then a real solo session in the running app.
final class FocusMatchingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
    }

    /// The same id can exist twice (kept-alive tabs): tap the one that is visible.
    private func tap(_ id: String, label: String? = nil, timeout: TimeInterval = 40) {
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@", id, label ?? id))
        let deadline = Date().addingTimeInterval(timeout)
        var swipes = 0
        var lastSwipe = Date()
        while Date() < deadline {
            if let found = query.allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }) {
                found.tap()
                return
            }
            // Long lists: scroll a little every few seconds while the row isn't on screen.
            if swipes < 6, Date().timeIntervalSince(lastSwipe) > 3,
               query.firstMatch.exists || swipes > 0 || Date() > deadline.addingTimeInterval(-timeout + 6) {
                app.swipeUp()
                swipes += 1
                lastSwipe = Date()
            }
            usleep(400_000)
        }
        XCTFail("missing \(id)")
    }

    /// The new way in: Today's Focus card, then the immersive place with friends already seated.
    func testTodayCardOpensImmersiveFocusPlace() {
        tap("tab.profile")
        tap("profile.developerTools")
        tap("developer.focuslab")
        tap("developer.focuslab.todayFocus")
        XCTAssertTrue(app.descendants(matching: .any)["screen.todayFocus"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 1.5)
        UITestSupport.snap("220-today-focus-card", in: self)
        let card = app.staticTexts["Maya and Sam are focusing"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        card.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.lockIn"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        UITestSupport.snap("221-immersive-focus-place", in: self)
        // Optionally stay here so someone can watch the simulator.
        if let hold = ProcessInfo.processInfo.environment["INIT_HOLD_SECONDS"].flatMap(TimeInterval.init) {
            Thread.sleep(forTimeInterval: hold)
        }
    }

    /// The real Today tab: a Focus button at the top, one tap into the immersive place.
    func testFocusButtonOnTodayOpensFocusPlace() {
        tap("tab.today")
        let button = app.staticTexts["Start a session. Friends can join you."]
        XCTAssertTrue(button.waitForExistence(timeout: 40), "Focus button on Today")
        Thread.sleep(forTimeInterval: 1)
        UITestSupport.snap("230-today-with-focus-button", in: self)
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.lockIn"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        UITestSupport.snap("231-focus-place-from-today", in: self)
        if let hold = ProcessInfo.processInfo.environment["INIT_HOLD_SECONDS"].flatMap(TimeInterval.init) {
            Thread.sleep(forTimeInterval: hold)
        }
    }

    func testPreviewsOfEveryScreen() {
        tap("tab.profile")
        tap("profile.developerTools")
        XCTAssertTrue(app.navigationBars["Developer Tools"].waitForExistence(timeout: 20))
        tap("developer.focuslab")
        let screens: [(String, String, String)] = [
            ("goalMatch", "200-goal-match-discovery", "screen.goalMatch"),
            ("invitation", "201-shared-commitment-invitation", "match.editor.title"),
            ("circleGround", "202-circle-things-in-common", "circle.commonGround"),
            ("focusHome", "203-focus-home", "screen.lockIn"),
            ("activeSolo", "204-active-solo-focus", "screen.focusSession"),
            ("environments", "205-environment-selection", "focus.env.cozyStudy"),
            ("multiplayer", "206-multiplayer-focus-room", "screen.focusSession"),
            ("breakScreen", "207-break-screen", "screen.focusSession"),
            ("completion", "208-session-completion", "screen.focusDone"),
            ("analytics", "209-focus-analytics", "screen.focusStats"),
        ]
        for (route, name, readyID) in screens {
            tap("developer.focuslab.\(route)")
            XCTAssertTrue(app.descendants(matching: .any)[readyID].waitForExistence(timeout: 30), "\(route) opens")
            // Let animations finish (the discovery moment plays for about three seconds).
            Thread.sleep(forTimeInterval: route == "goalMatch" ? 4.5 : 1.8)
            UITestSupport.snap(name, in: self)
            if route == "goalMatch" {
                // Customize, then send: the invitation and its confirmation.
                tap("match.customize")
                _ = app.descendants(matching: .any)["match.editor.title"].waitForExistence(timeout: 10)
                Thread.sleep(forTimeInterval: 0.8)
                UITestSupport.snap("201a-customize-shared-commitment", in: self)
                tap("match.editor.done")
                tap("match.invite")
                XCTAssertTrue(app.descendants(matching: .any)["match.sent"].waitForExistence(timeout: 15))
                Thread.sleep(forTimeInterval: 0.6)
                UITestSupport.snap("201b-invitations-sent", in: self)
            }
            tap("developer.preview.exit")
            XCTAssertTrue(app.navigationBars["Focus and matching"].waitForExistence(timeout: 15))
        }
    }

    /// A real session on this device: start, pause, resume, finish; it is saved and the stats move.
    func testSoloFocusSessionInTheRunningApp() {
        tap("tab.today")
        let card = app.staticTexts["Maya and Sam are focusing"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        card.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.lockIn"].waitForExistence(timeout: 20))
        UITestSupport.snap("210-focus-home-real", in: self)
        tap("lockin.length.45")
        tap("lockin.start")
        // The first session asks (once, from the person's own tap) whether InIt may send break and end-of-session alerts.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 8) {
            UITestSupport.snap("210a-notification-permission", in: self)
            allow.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["lockin.clock"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)
        UITestSupport.snap("211-focus-running-real", in: self)
        tap("lockin.pause", label: "Pause")
        Thread.sleep(forTimeInterval: 1)
        UITestSupport.snap("212-focus-paused-real", in: self)
        tap("lockin.pause", label: "Resume")
        // A session must last a minute to be kept.
        Thread.sleep(forTimeInterval: 65)
        tap("lockin.leave", label: "Finish")
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'End and save'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.focusDone"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        UITestSupport.snap("213-focus-complete-real", in: self)
        tap("focus.done.close")
        tap("focus.stats.open")
        XCTAssertTrue(app.descendants(matching: .any)["focus.wrapped.card"].waitForExistence(timeout: 15))
        UITestSupport.snap("214-focus-stats-real", in: self)
    }
}
