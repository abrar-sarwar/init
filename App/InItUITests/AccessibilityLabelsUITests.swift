import XCTest

/// Req 22: the key controls on Today, New Goal and a friend's profile have the spoken labels VoiceOver reads. Each is
/// found by its identifier and its label is checked; a control drawn as an icon only must carry a written label.
final class AccessibilityLabelsUITests: XCTestCase {
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    func testKeyControlsHaveSpokenLabels() {
        continueAfterFailure = true
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-sample-friends"])
        let stamp = UITestSupport.createAccount(app, test: self)
        UITestSupport.onboard(app, test: self, goalTitle: "Read 20 pages", handle: "a11y\(stamp)")
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 15))

        // Today: icon-only buttons say what they are.
        XCTAssertTrue(element("today.notifications", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(
            element("today.notifications", in: app).label.hasPrefix("Notifications"),
            element("today.notifications", in: app).label
        )
        XCTAssertEqual(element("today.milo.avatar", in: app).label, "Your Milo")
        XCTAssertEqual(element("today.newGoal", in: app).label, "New goal")
        let checkIn = element("today.quick.checkIn", in: app)
        if checkIn.waitForExistence(timeout: 4) {
            XCTAssertTrue(checkIn.label.hasPrefix("Check in, "), checkIn.label)
        }
        let rowButtons = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'today.quick.' AND identifier != 'today.quick.checkIn'"))
        for index in 0 ..< rowButtons.count {
            let button = rowButtons.element(boundBy: index)
            XCTAssertTrue(["Quick check-in", "Log progress"].contains(button.label), "\(button.identifier): \(button.label)")
        }

        // New Goal: the area picker reads its value; cancel and save are named.
        UITestSupport.tap("today.newGoal", in: app)
        XCTAssertTrue(element("goal.category", in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(element("goal.category", in: app).label.hasPrefix("Area: "), element("goal.category", in: app).label)
        XCTAssertEqual(element("goal.cancel", in: app).label, "Cancel")
        XCTAssertFalse(element("goal.save", in: app).label.isEmpty)
        UITestSupport.tap("goal.cancel", in: app)

        // A friend's profile: the picture is named, and so is every action.
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.friends", in: app)
        UITestSupport.tap("friends.person.maya.runs", in: app)
        XCTAssertTrue(element("screen.friendProfile", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("friend.avatar", in: app).label.hasSuffix("'s picture"), element("friend.avatar", in: app).label)
        XCTAssertTrue(element("friend.block", in: app).waitForExistence(timeout: 8))
        XCTAssertEqual(element("friend.block", in: app).label, "Block @maya.runs")
        if element("friend.message", in: app).exists {
            XCTAssertEqual(element("friend.message", in: app).label, "Message")
        }
    }
}
