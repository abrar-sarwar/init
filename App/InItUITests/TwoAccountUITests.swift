import XCTest

/// Two real accounts on two simulators against one Supabase stack: friends, presence, shared focus,
/// a group challenge from Milo, and both devices seeing the same results.
///
/// Skipped unless run on purpose, because it needs a backend and two prepared accounts:
///   1. `supabase start` (a local stack), then `scripts/local-two-accounts.sh <project-dir>`.
///   2. A development build configured for that stack (Config/Secrets.Development.xcconfig).
///   3. Each step on its own simulator, in order, with TEST_RUNNER_INIT_TWO_ACCOUNT=1:
///      odd steps as Alex on one simulator, even steps as Bea on another.
/// Nothing here resets local data or uses the test backend switch: it is the app as people use it.
final class TwoAccountUITests: XCTestCase {
    private static let password = "local-verify-1"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["INIT_TWO_ACCOUNT"] == "1", "two-account verification runs only on request")
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)"]
        app.launch()
        return app
    }

    /// Signs in with email if the app is on the welcome screen; otherwise it's already signed in.
    private func signIn(_ email: String, in app: XCUIApplication) {
        let today = UITestSupport.tab("Today", in: app)
        let welcome = app.buttons["auth.signIn"]
        // A first launch on a fresh simulator can take a while to draw anything.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in today.exists || welcome.exists }, object: nil)
        _ = XCTWaiter().wait(for: [ready], timeout: 30)
        if today.exists {
            return
        }
        UITestSupport.openSignIn(app)
        UITestSupport.tap("auth.email.continue", in: app)
        if app.buttons["auth.mode.signIn"].waitForExistence(timeout: 2) {
            UITestSupport.tap("auth.mode.signIn", in: app)
        }
        UITestSupport.type(email, into: app.textFields["auth.email"])
        UITestSupport.typePassword(Self.password, id: "auth.password", in: app)
        UITestSupport.tap("auth.submit", in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 15), "\(email) reaches the app")
    }

    private func openFriends(in app: XCUIApplication) {
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.friends", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.friends"].waitForExistence(timeout: 8))
    }

    /// `waitForExistence` returns at once while something is still there; this waits for it to go.
    private func gone(_ element: XCUIElement, within timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    // MARK: Steps

    func test01_AlexSignsInAndSendsBeaAFriendRequest() {
        let app = launch()
        signIn("alex@verify.local", in: app)
        openFriends(in: app)
        UITestSupport.type("beaverify", into: app.textFields["friends.search"])
        UITestSupport.tap("friends.request.beaverify", in: app)
        UITestSupport.dismissKeyboard(app)
        app.textFields["friends.search"].clearAndType("")
        UITestSupport.tap("friends.filter.requests", in: app)
        XCTAssertTrue(app.staticTexts["Bea Verify"].waitForExistence(timeout: 8), "the sent request is listed")
        UITestSupport.snap("two-01-alex-request-sent", in: self)
    }

    func test02_BeaAcceptsAndSharesPresence() {
        let app = launch()
        signIn("bea@verify.local", in: app)
        openFriends(in: app)
        UITestSupport.tap("friends.filter.requests", in: app)
        XCTAssertTrue(app.staticTexts["Alex Verify"].waitForExistence(timeout: 8), "Alex's request arrived on Bea's phone")
        UITestSupport.snap("two-02-bea-request-received", in: self)
        UITestSupport.tap("friends.accept.alexverify", in: app)
        UITestSupport.tap("friends.filter.all", in: app)
        XCTAssertTrue(app.staticTexts["Alex Verify"].waitForExistence(timeout: 8), "now friends")
        let sharing = app.switches["friends.presence.sharing"]
        XCTAssertTrue(sharing.waitForExistence(timeout: 8))
        if sharing.value as? String != "1" {
            sharing.switches.firstMatch.tap()
        }
        UITestSupport.snap("two-02-bea-friends", in: self)
    }

    func test03_AlexSharesPresenceAndStartsAFocusSession() {
        let app = launch()
        signIn("alex@verify.local", in: app)
        openFriends(in: app)
        XCTAssertTrue(app.staticTexts["Bea Verify"].waitForExistence(timeout: 8), "Bea accepted")
        let sharing = app.switches["friends.presence.sharing"]
        XCTAssertTrue(sharing.waitForExistence(timeout: 8))
        if sharing.value as? String != "1" {
            sharing.switches.firstMatch.tap()
        }
        UITestSupport.snap("two-03-alex-sees-bea", in: self)
        UITestSupport.tab("Today", in: app).tap()
        UITestSupport.tap("today.lockIn", in: app)
        UITestSupport.tap("focus.options", in: app)
        UITestSupport.type("Finance reading", into: app.textFields["lockin.note"])
        UITestSupport.dismissKeyboard(app)
        UITestSupport.tap("lockin.length.45", in: app)
        UITestSupport.tap("lockin.audience.friends", in: app)
        UITestSupport.tap("lockin.start", in: app)
        XCTAssertTrue(element("lockin.clock", in: app).waitForExistence(timeout: 10), "the session is running")
        UITestSupport.snap("two-03-alex-focusing", in: self)
        UITestSupport.tap("lockin.close", in: app) // minimise: the session keeps running
    }

    func test04_BeaSeesAlexFocusingAndJoins() {
        let app = launch()
        signIn("bea@verify.local", in: app)
        let card = element("today.friendsRightNow", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let room = element("lockin.room", in: app)
        var tries = 0
        while !room.exists, tries < 6 {
            app.swipeDown() // pull to refresh
            tries += 1
            _ = room.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(room.exists, "Alex's session is listed on Bea's Today")
        XCTAssertTrue(app.staticTexts["Finance reading"].exists)
        UITestSupport.snap("two-04-bea-sees-session", in: self)
        UITestSupport.tap("today.lockIn", in: app)
        UITestSupport.tap("focus.options", in: app)
        UITestSupport.type("Swift", into: app.textFields["lockin.note"])
        UITestSupport.dismissKeyboard(app)
        // Today's row is still in the hierarchy under the sheet: join from the sheet itself.
        let join = element("screen.lockIn", in: app).buttons["lockin.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 8))
        join.tap()
        XCTAssertTrue(element("lockin.clock", in: app).waitForExistence(timeout: 10), "Bea is in the session")
        let people = app.descendants(matching: .any).matching(identifier: "lockin.person")
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: people)
        XCTAssertEqual(XCTWaiter().wait(for: [both], timeout: 20), .completed, "both people are in the room")
        UITestSupport.snap("two-04-bea-in-session", in: self)
        UITestSupport.tap("lockin.close", in: app)
    }

    func test05_AlexSeesBeaInTheRoomThenAsksMiloForAChallenge() {
        let app = launch()
        signIn("alex@verify.local", in: app)
        UITestSupport.tap("today.lockIn", in: app)
        let people = app.descendants(matching: .any).matching(identifier: "lockin.person")
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: people)
        XCTAssertEqual(XCTWaiter().wait(for: [both], timeout: 30), .completed, "Alex's phone shows Bea joined")
        UITestSupport.snap("two-05-alex-sees-bea-in-room", in: self)
        UITestSupport.tap("lockin.close", in: app)

        UITestSupport.tab("Milo", in: app).tap()
        let composer = element("milo.composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        composer.tap()
        composer.typeText("Give me and my friends a study challenge")
        app.buttons["milo.send"].tap()
        XCTAssertTrue(element("milo.challengeProposal", in: app).waitForExistence(timeout: 10), "Milo drafts a challenge")
        UITestSupport.snap("two-05-alex-milo-draft", in: self)
        UITestSupport.tap("milo.challenge.create", in: app)
        XCTAssertTrue(element("screen.groupChallengeEditor", in: app).waitForExistence(timeout: 8), "the draft opens for review")
        UITestSupport.tap("groupChallenge.invite.beaverify", in: app)
        UITestSupport.snap("two-05-alex-reviews-draft", in: self)
        UITestSupport.tap("groupChallenge.create", in: app)
        XCTAssertTrue(gone(element("screen.groupChallengeEditor", in: app), within: 15), "created after confirming")
    }

    func test06_BeaAcceptsTheChallengeInvitation() {
        let app = launch()
        signIn("bea@verify.local", in: app)
        let invitation = element("groupChallenge.invitation", in: app)
        var tries = 0
        while !invitation.exists, tries < 6 {
            app.swipeDown()
            tries += 1
            _ = invitation.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(invitation.exists, "the invitation reached Bea; she isn't enrolled yet")
        UITestSupport.snap("two-06-bea-invitation", in: self)
        UITestSupport.tap("groupChallenge.accept", in: app)
        XCTAssertTrue(gone(invitation, within: 15), "the invitation is answered")
        UITestSupport.snap("two-06-bea-joined", in: self)
    }

    func test07_BothSeeTheSameChallengeResults() {
        // Run on each simulator in turn: the members and totals must match.
        let app = launch()
        let email = ProcessInfo.processInfo.environment["INIT_TWO_ACCOUNT_EMAIL"] ?? "alex@verify.local"
        signIn(email, in: app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'today.groupChallenge.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the challenge is on Today")
        row.tap()
        let members = app.descendants(matching: .any).matching(identifier: "groupChallenge.member")
        let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: members)
        XCTAssertEqual(XCTWaiter().wait(for: [two], timeout: 15), .completed, "both members are listed")
        UITestSupport.snap("two-07-\(email.split(separator: "@").first ?? "")-challenge", in: self)
    }

    func test08_AlexMessagesBea() {
        let app = launch()
        signIn("alex@verify.local", in: app)
        openFriends(in: app)
        UITestSupport.tap("friends.person.beaverify", in: app)
        UITestSupport.tap("friend.message", in: app)
        XCTAssertTrue(element("screen.directChat", in: app).waitForExistence(timeout: 10))
        UITestSupport.type("Lock in at 7?", into: app.textFields["dm.draft"])
        app.buttons["dm.send"].tap()
        XCTAssertTrue(app.staticTexts["Lock in at 7?"].waitForExistence(timeout: 10), "the message is sent")
        UITestSupport.snap("two-08-alex-sent", in: self)
    }

    func test09_BeaReadsAndReplies() {
        let app = launch()
        signIn("bea@verify.local", in: app)
        UITestSupport.tap("messages.open", in: app)
        UITestSupport.tap("messages.direct.alexverify", in: app)
        XCTAssertTrue(app.staticTexts["Lock in at 7?"].waitForExistence(timeout: 10), "Alex's message reached Bea")
        UITestSupport.type("See you there", into: app.textFields["dm.draft"])
        app.buttons["dm.send"].tap()
        XCTAssertTrue(app.staticTexts["See you there"].waitForExistence(timeout: 10))
        UITestSupport.snap("two-09-bea-replied", in: self)
    }
}

private extension XCUIElement {
    func clearAndType(_ text: String) {
        guard exists else { return }
        tap()
        if let value = value as? String, !value.isEmpty, value != placeholderValue {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        typeText(text)
    }
}
