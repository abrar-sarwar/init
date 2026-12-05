import XCTest

/// Each presentation level in the real app, driven by the Debug-only demo (`--ui-test-notification-demo=<level>`), with
/// a screenshot of each. Also: swipe up dismisses, tap opens what the banner is about, a burst folds into one banner,
/// the settings screen and the notification center open.
final class NotificationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func relaunch(_ level: String? = nil, frameProbe: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        // Held 3x as long as usual, so a loaded machine can't miss the 1.6-second confirmation; it still leaves on its own.
        app.launchArguments += [
            "--ui-test-local-backend", "--ui-test-no-tour", "-AppleLanguages", "(en)", "--ui-test-notification-hold=3",
        ]
        if let level {
            app.launchArguments.append("--ui-test-notification-demo=\(level)")
        }
        if frameProbe {
            app.launchArguments.append("--ui-test-frame-probe")
        }
        app.launch()
        // Not for the milestone level: the helper would close the very celebration this test is waiting for.
        if level != "milestone" {
            UITestSupport.dismissAchievementCelebrations(app, timeout: 2)
        }
        return app
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    func testEveryPresentationLevel() {
        let first = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(first, test: self)
        first.terminate()

        // Level 1: a confirmation pill.
        var app = relaunch("micro")
        XCTAssertTrue(element("notification.feedback", in: app).waitForExistence(timeout: 12), "the confirmation appears")
        UITestSupport.snap("notif-01-micro", in: self)
        XCTAssertTrue(element("notification.feedback", in: app).waitForNonExistence(timeout: 6), "and leaves on its own")
        app.terminate()

        // Level 2: a friend request banner, swiped away.
        app = relaunch("social")
        let banner = element("notification.banner", in: app)
        XCTAssertTrue(banner.waitForExistence(timeout: 12), "the banner appears")
        XCTAssertTrue(element("banner.action.acceptFriend", in: app).exists, "with its inline actions")
        UITestSupport.snap("notif-02-social", in: self)
        banner.swipeUp()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 4), "swiping up dismisses it")
        // The screen underneath is untouched and still usable.
        XCTAssertTrue(app.buttons["today.notifications"].isHittable)
        app.terminate()

        // Level 2: tapping opens what it's about, over the current tab.
        app = relaunch("social")
        XCTAssertTrue(banner.waitForExistence(timeout: 12))
        banner.tap()
        XCTAssertTrue(app.buttons["routed.done"].waitForExistence(timeout: 6), "the friends screen opens")
        UITestSupport.snap("notif-03-social-opened", in: self)
        app.buttons["routed.done"].tap()
        app.terminate()

        // A burst from one circle: one banner, folded.
        app = relaunch("burst")
        XCTAssertTrue(banner.waitForExistence(timeout: 12))
        sleep(1)
        UITestSupport.snap("notif-04-burst-folded", in: self)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "notification.banner").count, 1, "never stacked")
        app.terminate()

        // Level 3: a celebration banner.
        app = relaunch("achievement")
        XCTAssertTrue(banner.waitForExistence(timeout: 12))
        sleep(1)
        UITestSupport.snap("notif-05-achievement", in: self)
        app.terminate()

        // Level 4: the full-screen milestone.
        app = relaunch("milestone")
        XCTAssertTrue(element("milestone.celebration", in: app).waitForExistence(timeout: 12))
        sleep(3)
        UITestSupport.snap("notif-06-milestone", in: self)
        UITestSupport.tap("milestone.celebration.dismiss", in: app)
        XCTAssertTrue(element("milestone.celebration", in: app).waitForNonExistence(timeout: 4))

        // The notification center holds what arrived, and settings open from it.
        UITestSupport.tap("today.notifications", in: app)
        XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout: 6))
        UITestSupport.snap("notif-07-center", in: self)
        UITestSupport.tap("notifications.settings", in: app)
        XCTAssertTrue(element("screen.notificationSettings", in: app).waitForExistence(timeout: 6))
        UITestSupport.snap("notif-08-settings", in: self)
    }
}
