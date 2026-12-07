import XCTest

/// The Today dashboard in the running app: empty, then populated, then rearranged; and the
/// Developer Tools previews of dashboards and circles.
final class DashboardUITests: XCTestCase {
    private func everything(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any)
    }

    @MainActor
    func testTodayFromEmptyToPopulatedAndRearranged() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboard(app, test: self, goalTitle: nil, handle: "dash\(stamp)")
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))

        // Empty: Milo, a way to start, the shortcuts. No blank cards.
        XCTAssertTrue(everything(app)["today.summary"].waitForExistence(timeout: 6))
        // One way to start, not two: the New goal quick action. Milo's card points at it.
        XCTAssertFalse(app.buttons["today.empty.create"].exists, "Milo's card no longer repeats New goal")
        XCTAssertTrue(app.buttons["messages.open"].isHittable)
        XCTAssertTrue(app.buttons["today.notifications"].isHittable)
        XCTAssertTrue(app.buttons["today.newGoal"].isHittable)
        XCTAssertFalse(everything(app)["today.summary.done"].exists, "no numbers are shown before there is anything to count")
        UITestSupport.snap("today-01-empty", in: self)

        // One goal by name, then a check-in from the quick action: the summary follows.
        UITestSupport.tap("today.newGoal", in: app)
        UITestSupport.type("Stretch", into: app.textFields["goal.title"])
        // Through the helper, like every other tap here: it waits until the sheet has settled and the button is reachable.
        UITestSupport.tap("goal.save", in: app)
        XCTAssertTrue(app.staticTexts["Stretch"].waitForExistence(timeout: 8))
        // A first goal unlocks "First step"; its celebration sits over Today until it is dismissed.
        UITestSupport.dismissAchievementCelebrations(app)
        let done = everything(app)["today.summary.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        XCTAssertTrue(done.label.hasPrefix("0 of 1"), "summary shows \(done.label)")
        UITestSupport.snap("today-02-one-goal", in: self)
        UITestSupport.tapCheckIn(in: app)
        let finished = NSPredicate(format: "label BEGINSWITH '1 of 1'")
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: finished, object: done)], timeout: 8), .completed,
            "a check-in moves the summary; it shows \(done.label)"
        )
        // The first completed commitment unlocks "Showed up"; dismiss its celebration.
        UITestSupport.dismissAchievementCelebrations(app)
        XCTAssertFalse(everything(app)["today.log"].exists, "recent activity is off until asked for")
        UITestSupport.snap("today-03-checked-in", in: self)

        // Edit Dashboard: add water, and it says nothing is logged rather than showing a zero. Show
        // recent activity; today's commitments can't be hidden.
        UITestSupport.tap("today.customize", in: app)
        XCTAssertTrue(app.navigationBars["Edit dashboard"].waitForExistence(timeout: 5))
        XCTAssertTrue(everything(app)["dashboard.section.commitments"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["dashboard.show.commitments"].exists, "today's commitments are always shown")
        let recent = app.switches["dashboard.show.recentActivity"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        // The switch itself, not the row's title: a tap on the title doesn't flip a toggle.
        let knob = recent.switches.firstMatch
        if knob.exists {
            knob.tap()
        } else {
            recent.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        let on = NSPredicate(format: "value == '1' OR value == 1")
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: on, object: recent)], timeout: 4),
            .completed,
            "recent activity is switched on"
        )
        UITestSupport.snap("today-04a-edit-sections", in: self)
        UITestSupport.tap("dashboard.add.water", in: app)
        UITestSupport.snap("today-04-edit-dashboard", in: self)
        app.buttons["dashboard.done"].tap()
        let water = everything(app)["today.module.water"]
        XCTAssertTrue(water.waitForExistence(timeout: 6), "the chosen module is on Today")
        XCTAssertTrue(water.label.contains("Nothing logged"), "water tile says \(water.label)")
        let shownLog = everything(app)["today.log"]
        for _ in 0 ..< 8 where !shownLog.exists {
            UITestSupport.nudge(app, towardsEnd: true)
        }
        XCTAssertTrue(shownLog.waitForExistence(timeout: 6), "a section switched on is shown")
        UITestSupport.snap("today-05-with-module", in: self)

        // The arrangement belongs to the account: it is still there after a relaunch. On a small
        // screen the tile may be below the fold, so scroll to it like a person would.
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        XCTAssertTrue(everything(app)["today.summary"].waitForExistence(timeout: 10))
        let kept = everything(app)["today.module.water"]
        for _ in 0 ..< 8 where !kept.exists {
            UITestSupport.nudge(app, towardsEnd: true)
        }
        XCTAssertTrue(kept.waitForExistence(timeout: 4), "the dashboard arrangement is kept")
        let keptLog = everything(app)["today.log"]
        for _ in 0 ..< 8 where !keptLog.exists {
            UITestSupport.nudge(app, towardsEnd: true)
        }
        XCTAssertTrue(keptLog.waitForExistence(timeout: 4), "the section is still on after a relaunch")
        UITestSupport.snap("today-05b-after-relaunch", in: self)

        // Restore the default layout from the link at the end of Today: recent activity is off again.
        UITestSupport.tap("today.customize", in: app)
        XCTAssertTrue(app.navigationBars["Edit dashboard"].waitForExistence(timeout: 5))
        UITestSupport.tap("dashboard.reset", in: app)
        app.buttons["dashboard.done"].tap()
        XCTAssertTrue(everything(app)["today.log"].waitForNonExistence(timeout: 6), "the default layout leaves recent activity off")
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: everything(app)["today.module.water"]
        )
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 6), .completed, "the default tiles follow the goals")

        // Notifications and the log open and close.
        app.buttons["today.notifications"].tap()
        XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout: 5))
        UITestSupport.snap("today-06-notifications", in: self)
        app.buttons["notifications.done"].tap()
        // The full activity log lives in Settings (Profile), not on Today.
        XCTAssertFalse(everything(app)["today.quick.log"].exists, "Today no longer carries a Log button")
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.openSettings(app)
        UITestSupport.tap("profile.activityLog", in: app)
        XCTAssertTrue(everything(app)["screen.activityLog"].waitForExistence(timeout: 6))
        UITestSupport.snap("today-07-activity-log", in: self)
    }

    @MainActor
    func testDeveloperPreviewsOfDashboardsAndCircles() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.developerTools", in: app)
        XCTAssertTrue(app.navigationBars["Developer Tools"].waitForExistence(timeout: 5))

        for scenario in ["empty", "typical", "fitness", "nutrition", "academic", "multipleGoals", "costumeUnlock", "missingData"] {
            UITestSupport.tap("developer.today.\(scenario)", in: app)
            XCTAssertTrue(everything(app)["today.summary"].waitForExistence(timeout: 10), "\(scenario) preview opens Today")
            // Give modules and the pod a moment to load before the picture is taken.
            _ = everything(app)["today.newGoal"].waitForExistence(timeout: 4)
            Thread.sleep(forTimeInterval: 1.2)
            UITestSupport.snap("preview-today-\(scenario)", in: self)
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.6)
            UITestSupport.snap("preview-today-\(scenario)-lower", in: self)
            if scenario == "costumeUnlock" {
                XCTAssertTrue(app.buttons["today.costume.wardrobe"].exists)
            }
            app.buttons["developer.preview.exit"].tap()
            XCTAssertTrue(app.navigationBars["Developer Tools"].waitForExistence(timeout: 5))
        }
        for scenario in ["oneMember", "fiveMembers", "large", "seed", "sprout", "vine", "pod", "garden", "partial", "completed"] {
            UITestSupport.tap("developer.circle.\(scenario)", in: app)
            XCTAssertTrue(app.buttons["developer.preview.exit"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Page Turners"].waitForExistence(timeout: 10), "\(scenario) preview opens the circle")
            Thread.sleep(forTimeInterval: 1.5)
            UITestSupport.snap("preview-circle-\(scenario)", in: self)
            app.buttons["developer.preview.exit"].tap()
            XCTAssertTrue(app.navigationBars["Developer Tools"].waitForExistence(timeout: 5))
        }
        XCTAssertTrue(app.navigationBars["Developer Tools"].exists)
        UITestSupport.tap("Preview Milo and animations", in: app)
        UITestSupport.tap("developer.milo.sheet", in: app)
        XCTAssertTrue(everything(app)["developer.milo.characterSheet"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Default Milo"].exists)
        UITestSupport.snap("character-sheet-default-and-expressions", in: self)
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Costume fit"].exists)
        UITestSupport.snap("character-sheet-poses-and-costumes", in: self)
        // Back twice inside Developer Tools; the Profile bar underneath the sheet also has buttons.
        let tools = everything(app)["screen.developerTools"]
        for _ in 0 ..< 2 {
            let back = tools.navigationBars.buttons["BackButton"]
            XCTAssertTrue(back.waitForExistence(timeout: 4))
            back.tap()
        }

        // Leaving the previews, the signed-in account is as it was.
        app.buttons["Done"].tap()
        UITestSupport.tab("Today", in: app).tap()
        XCTAssertTrue(app.staticTexts["Read 20 pages"].waitForExistence(timeout: 6))
    }
}
