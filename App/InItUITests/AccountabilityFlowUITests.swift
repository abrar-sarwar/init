import XCTest

/// THE COMPLETION CRITERION, end to end in the real app against a REAL local Supabase stack:
/// an account is created in the app, onboarding is completed, a circle is joined with a friend, a shared
/// commitment is created, progress is contributed automatically, a circle achievement unlocks, a reward is
/// claimed and equipped, and the result is visible across the authorised accounts.
///
/// Skipped unless run on purpose (INIT_E2E_FLOW=1, passed as TEST_RUNNER_INIT_E2E_FLOW=1) because it needs:
///   * a local Supabase stack with migrations 0001-0029 and email confirmations off,
///   * a Development build pointed at it (gitignored Config/Secrets.Development.xcconfig),
///   * a simulator, ONE at a time, and the steps in order (test01...).
///
/// What is REAL: GoTrue sign-up in the app, every RPC, every screen. What is SCRIPTED-HEALTH: the HealthKit
/// read, replaced by the DEBUG-only `UITestDeviceHealthProvider` (`--ui-test-device-health` plus the
/// `INIT_UITEST_HEALTH_DAYS` environment variable); real HealthKit stays unverified until the device checklist.
/// What is HARNESS: `scripts/e2e-time-travel.sh`, run by the operator between the steps that need it.
/// Circle membership is REAL since migration 0029 (ADR 0029): Alex creates the circle on the server, Bea redeems his
/// code in the app, and the member list is read back from the server. There is no bridge script any more.
/// See docs/E2E_FLOW_VERIFICATION.md. Nothing here uses `--ui-test-local-backend`; the only reset of the local store
/// is the deliberate "second device" step (`--reset-local-store` with the server kept).
final class AccountabilityFlowUITests: XCTestCase {
    static let password = "flow-verify-1"
    static let accounts: [String: (email: String, handle: String, name: String)] = [
        "alex": ("alex.flow@verify.local", "alexflow", "Alex Flow"),
        "bea": ("bea.flow@verify.local", "beaflow", "Bea Flow"),
        "cam": ("cam.flow@verify.local", "camflow", "Cam Flow"),
        // A fresh account for the screens that need an onboarding (tutorial overlay, Health step at large type). Unique per run.
        "dee": ("dee.\(stamp)@verify.local", "dee\(stamp)", "Dee Flow"),
    ]
    private static let stamp = Int(Date().timeIntervalSince1970) % 1_000_000
    static let circleName = "Flow Walkers"
    static let commitmentTitle = "Steps together"
    /// Shared between steps run in one xcodebuild invocation; otherwise INIT_E2E_INVITE_CODE.
    nonisolated(unsafe) static var inviteCode: String?

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["INIT_E2E_FLOW"] == "1", "the end-to-end flow runs only on request")
    }

    // MARK: Launch and navigation

    /// The app of the running step, so the step can leave the device signed out (see `tearDown`).
    private var launched: XCUIApplication?

    /// Every launch uses ONE scripted Health history for whichever account the test is about. If the previous step
    /// had left another account signed in, the app would sync that script under the wrong person before the test
    /// switches accounts. So each step ends signed out, and the next launch starts on the welcome screen.
    /// (Signing out also drops this device's counting choices, by design: the steps that need one choose it again.)
    override func tearDownWithError() throws {
        guard let app = launched, app.state == .runningForeground, app.buttons["tab.profile"].exists else { return }
        // A celebration that is still up covers the tab bar.
        let nice = circleCelebrationButton(app)
        if nice.exists {
            nice.tap()
            _ = gone(nice, within: 5)
        }
        UITestSupport.dismissAchievementCelebrations(app, timeout: 1)
        app.buttons["tab.profile"].tap()
        let signOut = app.buttons["profile.signOut"]
        var swipes = 0
        while !(signOut.exists && signOut.isHittable), swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        if signOut.exists {
            signOut.tap()
            _ = app.buttons["auth.signIn"].waitForExistence(timeout: 20)
        }
    }

    /// Values the operator's harness steps need (the circle id), written next to the screenshots' host folder.
    func writeState(_ name: String, _ value: String) {
        guard let dir = ProcessInfo.processInfo.environment["INIT_E2E_STATE_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? value.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
    }

    /// - Parameter health: JSON for INIT_UITEST_HEALTH_DAYS. Every launch uses the scripted device Health
    ///   (an empty history until the step that needs days), so the permission step behaves like a device.
    @discardableResult
    func launch(
        health: String = #"{"steps":{},"authorization":"notDetermined"}"#, extra: [String] = [], showsTour: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "--ui-test-device-health"] + extra
        if !showsTour {
            app.launchArguments.append("--ui-test-no-tour")
        }
        app.launchEnvironment["INIT_UITEST_HEALTH_DAYS"] = health
        app.launch()
        launched = app
        return app
    }

    func el(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    func gone(_ element: XCUIElement, within timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Waits for a label to appear anywhere (static text or any element whose label matches).
    func waitForText(_ text: String, in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        return match.waitForExistence(timeout: timeout)
    }

    func pullToRefresh(_ app: XCUIApplication, until element: XCUIElement, tries: Int = 6) {
        var attempts = 0
        while !element.exists, attempts < tries {
            app.swipeDown()
            attempts += 1
            _ = element.waitForExistence(timeout: 3)
        }
    }

    func scrollTo(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 30) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < maxSwipes {
            app.swipeUp(velocity: .slow)
            swipes += 1
        }
    }

    // MARK: Accounts

    /// Creates the account on the welcome screen with real GoTrue, then completes onboarding. Alex asks Health for
    /// the readings his commitment uses (Sleep left off); Bea chooses "Maybe later" and connects later.
    func createAccountInApp(_ who: String, app: XCUIApplication, connectHealth: Bool) {
        let account = Self.accounts[who]!
        // A cold simulator under load can sit on the splash for 40 s or more (infrastructure, not product).
        XCTAssertTrue(app.buttons["auth.start"].waitForExistence(timeout: 240), "the welcome appears after the splash")
        UITestSupport.openSignUp(app)
        UITestSupport.snap("flow-A01-\(who)-welcome", in: self)
        UITestSupport.tap("auth.email.continue", in: app)
        if !app.textFields["auth.email"].waitForExistence(timeout: 3) {
            UITestSupport.tap("auth.email.continue", in: app)
        }
        UITestSupport.type(account.email, into: app.textFields["auth.email"])
        UITestSupport.typePassword(Self.password, id: "auth.password", in: app)
        XCTAssertTrue(el("auth.password.valid", in: app).waitForExistence(timeout: 4))
        UITestSupport.snap("flow-A02-\(who)-sign-up-form", in: self)
        UITestSupport.tap("auth.submit", in: app)
        XCTAssertTrue(UITestSupport.scene("name", in: app).waitForExistence(timeout: 20), "real GoTrue sign-up reaches onboarding")

        UITestSupport.replaceText(account.name, in: app.textFields["onboarding.displayName"])
        UITestSupport.dismissKeyboard(app)
        UITestSupport.proceed(to: "username", in: app)
        UITestSupport.replaceText(account.handle, in: app.textFields["onboarding.handle"])
        UITestSupport.dismissKeyboard(app)
        XCTAssertTrue(el("onboarding.handle.available", in: app).waitForExistence(timeout: 10), "the username is free on the real server")
        UITestSupport.proceed(to: "interests", in: app)
        ["fitness", "reading"].forEach { UITestSupport.tap("onboarding.interest.\($0)", in: app) }
        UITestSupport.proceed(to: "firstGoal", in: app)
        UITestSupport.type("Walk 8000 steps a day", into: app.textFields["onboarding.goal.custom"])
        UITestSupport.dismissKeyboard(app)
        UITestSupport.tap("onboarding.goal.custom.go", in: app)
        XCTAssertTrue(app.buttons["onboarding.goal.accept"].waitForExistence(timeout: 8), "Milo proposes a commitment")
        // Bug c of the previous run: the person's own words said 8000 while Milo's proposal said 6,000. They agree now.
        XCTAssertTrue(
            waitForText("8,000", in: app, timeout: 6),
            "the proposed commitment is the amount the person typed (no silent 6,000)"
        )
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '6,000'")).firstMatch.exists)
        UITestSupport.snap("flow-A03-\(who)-first-commitment", in: self)
        UITestSupport.tap("onboarding.goal.accept", in: app)
        XCTAssertTrue(el("onboarding.goal.saved", in: app).waitForExistence(timeout: 8))
        UITestSupport.proceed(to: "appleHealth", in: app)

        // The Health step: exactly what the commitment uses; Sleep is optional and stays off.
        XCTAssertTrue(el("onboarding.health.category.healthkit.steps", in: app).waitForExistence(timeout: 6), "daily steps are listed")
        let sleep = el("onboarding.health.sleepOption", in: app)
        XCTAssertTrue(sleep.waitForExistence(timeout: 4), "the optional Sleep row is offered")
        XCTAssertEqual(sleep.value as? String, "0", "Sleep is off unless the person turns it on")
        XCTAssertFalse(el("onboarding.health.category.healthkit.sleep", in: app).exists, "no Sleep reading is requested")
        UITestSupport.snap("flow-A04-\(who)-health-step", in: self)
        if connectHealth {
            UITestSupport.tap("onboarding.health.connect", in: app)
            XCTAssertTrue(UITestSupport.scene("circles", in: app).waitForExistence(timeout: 8), "Connect (scoped to steps) advances")
        } else {
            UITestSupport.proceed(to: "circles", in: app)
        }
        UITestSupport.tap("onboarding.participation.withFriends", in: app)
        UITestSupport.proceed(to: "friends", in: app)
        UITestSupport.proceed(to: "habit", in: app)
        UITestSupport.proceed(to: "ready", in: app)
        UITestSupport.snap("flow-A05-\(who)-ready", in: self)
        UITestSupport.finishEnding(in: app)
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 20), "\(who) lands on Today")
        UITestSupport.dismissAchievementCelebrations(app, timeout: 3)
        UITestSupport.snap("flow-A06-\(who)-today", in: self)
    }

    /// Signs in with the real session when the welcome screen is up; a no-op when already signed in.
    func signIn(_ who: String, in app: XCUIApplication) {
        let account = Self.accounts[who]!
        let today = UITestSupport.tab("Today", in: app)
        let welcome = app.buttons["auth.signIn"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in today.exists || welcome.exists }, object: nil)
        _ = XCTWaiter().wait(for: [ready], timeout: 240)
        if today.exists {
            return
        }
        UITestSupport.openSignIn(app)
        UITestSupport.tap("auth.email.continue", in: app)
        if app.buttons["auth.mode.signIn"].waitForExistence(timeout: 2) {
            UITestSupport.tap("auth.mode.signIn", in: app)
        }
        UITestSupport.type(account.email, into: app.textFields["auth.email"])
        UITestSupport.typePassword(Self.password, id: "auth.password", in: app)
        UITestSupport.tap("auth.submit", in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 30), "\(who) signs in to a real session")
        UITestSupport.dismissAchievementCelebrations(app, timeout: 3)
    }

    func signOut(in app: XCUIApplication) {
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.signOut", in: app)
        XCTAssertTrue(app.buttons["auth.signIn"].waitForExistence(timeout: 15), "signed out to the welcome screen")
    }

    // MARK: A-E

    func test01_AlexCreatesAnAccountAndOnboards() {
        let app = launch()
        createAccountInApp("alex", app: app, connectHealth: true)
    }

    func test02_AlexCreatesACircleAndGetsTheInviteCode() {
        let app = launch()
        signIn("alex", in: app)
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.create", in: app)
        UITestSupport.type(Self.circleName, into: app.textFields["circle.name"])
        UITestSupport.dismissKeyboard(app)
        let invite = app.buttons["circle.visibility.inviteOnly"]
        var tries = 0
        while !(invite.exists && invite.isHittable), tries < 8 {
            if tries % 2 == 0 {
                app.swipeUp()
            } else {
                app.swipeDown()
            }
            tries += 1
        }
        XCTAssertTrue(invite.exists, "the invite-only option is on the form")
        // The default is Private, which accepts no code. The form says so in one line and offers one tap to change it.
        XCTAssertTrue(el("circle.privateHint", in: app).exists, "a new (private) circle explains that it has no invite code")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'no invite code'")).firstMatch.exists,
            "the hint says plainly that a private circle has no invite code"
        )
        UITestSupport.snap("flow-B00-alex-circle-editor-private-hint", in: self)
        let useCode = app.buttons["circle.visibility.useInviteCode"]
        XCTAssertTrue(useCode.exists, "one tap to use an invite code")
        useCode.tap()
        XCTAssertTrue(invite.waitForExistence(timeout: 3) && invite.isSelected, "Invite only is selected by that tap")
        XCTAssertFalse(el("circle.privateHint", in: app).exists, "the hint goes away once a code can work")
        UITestSupport.snap("flow-B01-alex-circle-editor", in: self)
        app.swipeUp()
        UITestSupport.tap("circle.save", in: app)
        XCTAssertTrue(el("circle.celebration.line", in: app).waitForExistence(timeout: 15), "the circle exists on the real server")
        UITestSupport.snap("flow-B02-alex-circle-created", in: self)
        UITestSupport.tap("circle.celebration.enter", in: app)
        // Making a circle earns a personal achievement ("Day One Crew"): looked at once, then dismissed.
        if app.buttons["achievement.celebration.dismiss"].waitForExistence(timeout: 8) {
            UITestSupport.snap("flow-B02c-alex-personal-celebration", in: self)
        }
        UITestSupport.dismissAchievementCelebrations(app, timeout: 3)
        UITestSupport.tap("circle.tab.members", in: app)
        let code = el("circle.inviteCode", in: app)
        if !code.waitForExistence(timeout: 20) {
            UITestSupport.snap("flow-B02b-FAIL-no-invite-code", in: self)
        }
        XCTAssertTrue(code.exists, "the owner sees the invite code")
        let value = code.label
        XCTAssertEqual(value.count, 10, "a 10-character server-made code")
        Self.inviteCode = value
        UITestSupport.snap("flow-B03-alex-invite-code", in: self)
        // Handed to the next invocation when the steps run one by one (INIT_E2E_INVITE_CODE).
        writeState("invite-code.txt", value)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let listed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.'")).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 15), "the new circle is in the owner's list")
    }

    func test03_AlexSignsOutAndBeaCreatesAnAccount() {
        let app = launch()
        signIn("alex", in: app)
        signOut(in: app)
        createAccountInApp("bea", app: app, connectHealth: false)
    }

    func test03b_BeaJoinsWithTheCode() throws {
        let app = launch()
        ensureAccount("bea", in: app)
        let code = try XCTUnwrap(Self.inviteCode ?? ProcessInfo.processInfo.environment["INIT_E2E_INVITE_CODE"], "invite code from step 2")
        UITestSupport.tab("Circles", in: app).tap()
        // Discoverable: the Circles tab itself offers joining with a code, in plain words, before anything else is tried.
        let join = app.buttons["circles.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 10), "the Circles tab offers joining with a code")
        XCTAssertEqual(join.label, "Use a code")
        UITestSupport.snap("flow-C00-bea-circles-before-join", in: self)
        UITestSupport.tap("circles.join", in: app)
        XCTAssertTrue(app.alerts["Join with a code"].waitForExistence(timeout: 5), "the join dialog opens")
        XCTAssertTrue(
            app.alerts.staticTexts["Ask a friend for their circle's 10-character code."].exists,
            "and says where the code comes from"
        )
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(code)
        UITestSupport.snap("flow-C01-bea-code-entered", in: self)
        app.alerts.buttons["Join"].tap()
        if app.alerts.buttons["Join"].waitForExistence(timeout: 3), app.alerts.buttons["Join"].isHittable {
            // The first tap can be swallowed while the keyboard is settling.
            app.alerts.buttons["Join"].tap()
        }
        if app.alerts["Couldn't join"].waitForExistence(timeout: 6) {
            UITestSupport.snap("flow-C02a-FAIL-bea-join-error", in: self)
            XCTFail("redeeming the code failed: \(app.alerts["Couldn't join"].staticTexts.allElementsBoundByIndex.map { $0.label })")
        }
        let joined = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.' AND label CONTAINS %@", Self.circleName)).firstMatch
        if !joined.waitForExistence(timeout: 25) {
            UITestSupport.snap("flow-C02b-FAIL-bea-join", in: self)
        }
        XCTAssertTrue(joined.exists, "Bea is in Alex's circle")
        UITestSupport.snap("flow-C02-bea-joined", in: self)
        // Joining a circle earns "Day One Crew": the celebration covers the screen until it is dismissed.
        UITestSupport.dismissAchievementCelebrations(app, timeout: 5)
        // Server truth, not a copy: she opens the circle and sees both members.
        joined.tap()
        XCTAssertTrue(app.staticTexts[Self.circleName].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["circle.tab.members"].waitForExistence(timeout: 30), "the circle opened")
        UITestSupport.tap("circle.tab.members", in: app)
        XCTAssertTrue(el("circle.member.\(Self.accounts["alex"]!.handle)", in: app).waitForExistence(timeout: 20), "Bea sees Alex")
        UITestSupport.snap("flow-C03-bea-sees-members", in: self)
    }

    // MARK: D-E

    func openCircle(in app: XCUIApplication) {
        UITestSupport.tab("Circles", in: app).tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the circle is listed")
        row.tap()
        XCTAssertTrue(app.staticTexts[Self.circleName].firstMatch.waitForExistence(timeout: 15))
    }

    /// Makes sure `who` is the signed-in account: signs the current one out first when it is someone else.
    /// How many times each account has been shown the circle celebration in this run.
    nonisolated(unsafe) static var circleCelebrations: [String: Int] = [:]

    func circleCelebrationButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circle.achievement.celebration' AND label == 'Nice'")).firstMatch
    }

    /// The circle celebration covers everything until it is tapped. Look at it (screenshot, the reward line), then dismiss it.
    func captureCircleCelebration(_ who: String, in app: XCUIApplication, wait: TimeInterval = 12, signedInIsKnown: Bool = false) {
        let nice = circleCelebrationButton(app)
        guard nice.waitForExistence(timeout: wait) else { return }
        // A session restored from the previous step may belong to someone else: that person's celebration is theirs.
        let firstName = String(Self.accounts[who]!.name.split(separator: " ").first ?? "")
        let greeting = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", firstName + ".")).firstMatch
        guard greeting.exists || signedInIsKnown else {
            nice.tap()
            _ = gone(nice, within: 8)
            return
        }
        Self.circleCelebrations[who, default: 0] += 1
        UITestSupport.snap("flow-G-\(who)-circle-celebration-\(Self.circleCelebrations[who]!)", in: self)
        let reward = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'You took part, so you earned'")).firstMatch
        XCTAssertTrue(reward.exists, "\(who) is told what they earned for taking part")
        nice.tap()
        XCTAssertTrue(gone(nice, within: 8), "the celebration is dismissed")
    }

    func ensureAccount(_ who: String, in app: XCUIApplication) {
        let today = UITestSupport.tab("Today", in: app)
        let welcome = app.buttons["auth.signIn"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in today.exists || welcome.exists }, object: nil)
        _ = XCTWaiter().wait(for: [ready], timeout: 240)
        if today.exists {
            captureCircleCelebration(who, in: app)
            UITestSupport.tab("Profile", in: app).tap()
            if app.staticTexts[Self.accounts[who]!.name].waitForExistence(timeout: 6) {
                UITestSupport.tab("Today", in: app).tap()
                return
            }
            UITestSupport.tap("profile.signOut", in: app)
            XCTAssertTrue(welcome.waitForExistence(timeout: 20))
        }
        signIn(who, in: app)
    }

    func test04_AlexSignsInAndCreatesATogetherCommitment() {
        let app = launch()
        ensureAccount("alex", in: app)
        openCircle(in: app)
        UITestSupport.snap("flow-D01-alex-circle-overview", in: self)
        // Alex signed out and back in: his member list is the server's, and Bea (who redeemed his code) is on it.
        XCTAssertTrue(waitForText("2 members", in: app, timeout: 20), "the circle header counts both members")
        UITestSupport.tap("circle.tab.members", in: app)
        XCTAssertTrue(
            el("circle.member.\(Self.accounts["bea"]!.handle)", in: app).waitForExistence(timeout: 30),
            "Alex's member list shows Bea after she joined with his code"
        )
        UITestSupport.snap("flow-D00-alex-members-with-bea", in: self)
        UITestSupport.tap("circle.tab.activity", in: app)
        UITestSupport.snap("flow-D01b-alex-circle-activity-before", in: self)
        UITestSupport.tap("circle.commitment.create", in: app)
        XCTAssertTrue(el("groupCommitment.create", in: app).waitForExistence(timeout: 15), "the creation flow opens")
        UITestSupport.snap("flow-D02-alex-create-owner", in: self)
        UITestSupport.tap("groupCommitment.create.mode.together", in: app)
        UITestSupport.tap("groupCommitment.create.kind.steps", in: app)
        UITestSupport.replaceText(Self.commitmentTitle, in: app.textFields["groupCommitment.create.title"])
        UITestSupport.dismissKeyboard(app)
        // Alex shares his amounts (More options); Bea will keep hers to completion only.
        let more = app.buttons["More options"]
        if more.waitForExistence(timeout: 3) {
            more.tap()
        }
        let share = app.switches["Share my amounts too"]
        if share.waitForExistence(timeout: 4), share.value as? String != "1" {
            share.switches.firstMatch.tap()
        }
        UITestSupport.snap("flow-D03-alex-create-filled", in: self)
        UITestSupport.tap("groupCommitment.create.submit", in: app)
        XCTAssertTrue(gone(el("groupCommitment.create", in: app), within: 30), "created on the real server")
        let created = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'circle.commitment.' AND identifier != 'circle.commitment.create'"))
            .firstMatch
        XCTAssertTrue(created.waitForExistence(timeout: 20), "the commitment is listed in the circle")
        UITestSupport.snap("flow-D04-alex-commitment-listed", in: self)
    }

    func test05_BeaSeesTheInvitationOnTodayAndInCirclesAndAccepts() {
        // Her scripted device Health has today's steps. The permission is still "not determined", like a fresh install:
        // choosing "Count it for me" asks for it (the stand-in answers) and the first day must be sent right then.
        let app = launch(health: #"{"steps":{"0":9000},"authorization":"notDetermined"}"#)
        ensureAccount("bea", in: app)
        UITestSupport.tab("Today", in: app).tap()
        // Scoped to Today's own section: the Circles tab keeps its own copy of the card in the hierarchy.
        let section = el("today.groupCommitments", in: app)
        let accept = section.buttons["commitment.invitation.accept"]
        scrollTo(accept, in: app)
        if !accept.exists {
            pullToRefresh(app, until: accept)
            scrollTo(accept, in: app)
        }
        XCTAssertTrue(accept.waitForExistence(timeout: 20), "the invitation is on Today")
        XCTAssertFalse(app.staticTexts["Challenge invitation"].exists, "the commitment is not also drawn as a legacy challenge invitation")
        UITestSupport.snap("flow-E01-bea-invitation-today", in: self)
        UITestSupport.tab("Circles", in: app).tap()
        let strip = el("circles.invitations", in: app)
        XCTAssertTrue(strip.waitForExistence(timeout: 15))
        XCTAssertTrue(strip.buttons["commitment.invitation.accept"].waitForExistence(timeout: 15), "and in the Circles tab")
        UITestSupport.snap("flow-E02-bea-invitation-circles", in: self)
        // Accept on Today, choosing automatic counting (the toggle is shown on).
        UITestSupport.tab("Today", in: app).tap()
        let count = section.switches["Count it for me"]
        scrollTo(count, in: app)
        XCTAssertTrue(count.waitForExistence(timeout: 10), "the automatic option is offered")
        XCTAssertEqual(count.value as? String, "1", "automatic is the default choice")
        UITestSupport.snap("flow-E03-bea-before-accept", in: self)
        scrollTo(accept, in: app)
        accept.tap()
        let row = section.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'today.commitment.' AND NOT (identifier ENDSWITH 'checkIn')"
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "Bea's Today now shows the commitment")
        UITestSupport.snap("flow-E04-bea-accepted", in: self)
        // Bug a of the previous run: the first contribution used to wait for the next app open. It is sent right after the
        // choice now, in the background: the same app session, no relaunch, shows her day on the commitment.
        row.tap()
        XCTAssertTrue(el("groupCommitment.detail", in: app).waitForExistence(timeout: 20), "the commitment screen opens")
        // Today is the first day: the screen shows it as "Kept today" on her own row (no "N of M days" before a day has closed).
        var counted = false
        for _ in 0 ..< 6 where !counted {
            let kept = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Kept today'")).firstMatch
            if kept.waitForExistence(timeout: 15) {
                counted = true
            } else {
                app.navigationBars.buttons.element(boundBy: 0).tap()
                UITestSupport.tab("Today", in: app).tap()
                commitmentRow(in: app).tap()
            }
        }
        XCTAssertTrue(counted, "her first day arrived without relaunching the app")
        UITestSupport.snap("flow-E05-bea-first-day-counted-without-relaunch", in: self)
    }

    // MARK: Cam, a third account that is not in the circle

    func test05b_CamIsNotAMemberAndCannotSeeTheCircle() {
        let app = launch()
        createAccountInApp("cam", app: app, connectHealth: false)
        // Today: no commitment, no invitation from a circle he is not in.
        UITestSupport.tab("Today", in: app).tap()
        XCTAssertFalse(el("commitment.invitation.accept", in: app).exists, "no invitation to someone else's circle")
        XCTAssertFalse(waitForText(Self.commitmentTitle, in: app, timeout: 3), "the commitment is not visible to him")
        UITestSupport.snap("flow-K01-cam-today", in: self)
        // Circles tab: never lists it (or its member count, members, banner or commitment).
        UITestSupport.tab("Circles", in: app).tap()
        XCTAssertTrue(app.buttons["circles.join"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(waitForText(Self.circleName, in: app, timeout: 4), "Flow Walkers is not in his Circles tab")
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.' AND label CONTAINS %@", Self.circleName)).count,
            0
        )
        XCTAssertFalse(app.buttons["commitment.invitation.accept"].exists, "no invitation card in the Circles tab")
        UITestSupport.snap("flow-K02-cam-circles", in: self)
        // Explore never offers an invite-only circle either.
        UITestSupport.tab("Explore", in: app).tap()
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(waitForText(Self.circleName, in: app, timeout: 3), "an invite-only circle is not in Explore")
        UITestSupport.snap("flow-K03-cam-explore", in: self)
        // A wrong code fails with the generic message, which gives nothing away about which codes exist.
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.join", in: app)
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("ZZZZZZ")
        app.alerts.buttons["Join"].tap()
        if app.alerts.buttons["Join"].waitForExistence(timeout: 2), app.alerts.buttons["Join"].isHittable {
            app.alerts.buttons["Join"].tap()
        }
        let failed = app.alerts["Couldn't join"]
        XCTAssertTrue(failed.waitForExistence(timeout: 15), "a wrong code is refused")
        XCTAssertTrue(
            failed.staticTexts["That invite code doesn't match any circle."].exists,
            "with the generic message: \(failed.staticTexts.allElementsBoundByIndex.map { $0.label })"
        )
        UITestSupport.snap("flow-K04-cam-wrong-code", in: self)
        failed.buttons["OK"].tap()
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.'")).count, 0,
            "a refused code leaves him in no circle"
        )
    }

    /// What a plain member (not the owner) sees in the creation flow: Together and Side by side are open to her, the
    /// friendly competition is explained as an owner's or admin's. Nothing is created.
    func test05c_BeaSeesTheCreateFlowAsAMember() {
        let app = launch()
        ensureAccount("bea", in: app)
        openCircle(in: app)
        UITestSupport.tap("circle.tab.activity", in: app)
        UITestSupport.tap("circle.commitment.create", in: app)
        XCTAssertTrue(el("groupCommitment.create", in: app).waitForExistence(timeout: 15), "members can start something together")
        UITestSupport.snap("flow-D02b-bea-create-member", in: self)
        XCTAssertTrue(
            waitForText("owner or admin", in: app, timeout: 6),
            "a member is told plainly that a friendly competition is started by an owner or admin"
        )
        UITestSupport.snap("flow-D02c-bea-create-member-competitive-refused", in: self)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(gone(el("groupCommitment.create", in: app), within: 10))
    }

    // MARK: F (after the HARNESS has moved the commitment back INIT_E2E_DAYS days)

    var harnessDays: Int {
        Int(ProcessInfo.processInfo.environment["INIT_E2E_DAYS"] ?? "") ?? 12
    }

    /// Scripted device Health: the same days for the same offsets the harness moved the commitment back by.
    func healthScript(steps: Int) -> String {
        let days = (0 ..< harnessDays).map { "\"\(-$0)\":\(steps)" }.joined(separator: ",")
        return "{\"steps\":{\(days)},\"authorization\":\"requested\"}"
    }

    func commitmentRow(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'today.commitment.' AND NOT (identifier ENDSWITH 'checkIn')"
        )).firstMatch
    }

    /// The largest "N of M days kept" count shown for anyone on the open commitment screen.
    func keptDays(in app: XCUIApplication) -> [Int] {
        let labels = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' days kept'")).allElementsBoundByIndex
            .map { $0.label }
        return labels.compactMap { Int($0.split(separator: " ").first ?? "") }
    }

    func openCommitmentFromToday(in app: XCUIApplication) {
        UITestSupport.tab("Today", in: app).tap()
        let row = commitmentRow(in: app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the commitment is on Today")
        row.tap()
        XCTAssertTrue(el("groupCommitment.detail", in: app).waitForExistence(timeout: 20), "the commitment screen opens")
    }

    /// Waits (reopening the screen, which reloads it) until `account`'s contributions have arrived.
    func waitForContributions(in app: XCUIApplication, atLeast days: Int, rounds: Int = 8) -> Bool {
        for _ in 0 ..< rounds {
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline {
                if keptDays(in: app).contains(where: { $0 >= days }) {
                    return true
                }
                Thread.sleep(forTimeInterval: 2)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            UITestSupport.tab("Today", in: app).tap()
            commitmentRow(in: app).tap()
        }
        return keptDays(in: app).contains(where: { $0 >= days })
    }

    func contributes(_ who: String, steps: Int, tag: String) {
        let app = launch(health: healthScript(steps: steps))
        ensureAccount(who, in: app)
        openCommitmentFromToday(in: app)
        _ = el("commitment.automaticCard", in: app).waitForExistence(timeout: 20)
        UITestSupport.snap("flow-F-\(tag)-\(who)-opened", in: self)
        // Signing out drops the device-only counting choice (by design), so after signing in again the person who chose
        // "By itself" is shown the hand check-in with the way back. Taking it is what a person would do.
        let back = app.buttons["commitment.countAutomatically"]
        if !el("commitment.automaticCard", in: app).exists, back.exists {
            UITestSupport.snap("flow-F-\(tag)-\(who)-after-sign-in-by-hand", in: self)
            back.tap()
            XCTAssertTrue(el("commitment.automaticCard", in: app).waitForExistence(timeout: 15), "counting by itself again")
        }
        XCTAssertTrue(el("commitment.automaticCard", in: app).exists, "counted automatically: no hand check-in")
        XCTAssertTrue(app.staticTexts["Counted for you"].exists, "\(who) sees 'Counted for you'")
        XCTAssertTrue(app.buttons["commitment.countByHand"].exists, "and the way to count by hand")
        XCTAssertFalse(el("groupCommitment.checkIn", in: app).exists, "no manual check-in card")
        UITestSupport.snap("flow-F-\(tag)-\(who)-automatic", in: self)
        // The app syncs when it opens: relaunch with the account still signed in, like a person coming back tomorrow.
        app.terminate()
        let again = launch(health: healthScript(steps: steps))
        ensureAccount(who, in: again)
        openCommitmentFromToday(in: again)
        XCTAssertTrue(
            waitForContributions(in: again, atLeast: harnessDays - 2),
            "\(who)'s scripted days arrive through the sync (kept days seen: \(keptDays(in: again)))"
        )
        UITestSupport.snap("flow-F-\(tag)-\(who)-commitment", in: self)
        again.navigationBars.buttons.element(boundBy: 0).tap()
        UITestSupport.snap("flow-F-\(tag)-\(who)-today", in: self)
    }

    func test06_AlexContributesFromScriptedDeviceHealth() {
        contributes("alex", steps: 11_000, tag: "06")
    }

    func test07_BeaContributesFromScriptedDeviceHealth() {
        contributes("bea", steps: 9000, tag: "07")
    }

    func test08_AlexSeesBeasKeptDaysButNotHerAmount() {
        let app = launch(health: healthScript(steps: 11_000))
        ensureAccount("alex", in: app)
        openCommitmentFromToday(in: app)
        XCTAssertTrue(waitForContributions(in: app, atLeast: harnessDays - 2), "both members' kept days show")
        let counts = keptDays(in: app)
        XCTAssertGreaterThanOrEqual(counts.count, 2, "two members listed with kept days: \(counts)")
        // Alex chose to share amounts; Bea chose completion only: exactly one member row shows an amount.
        let amounts = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]{1,3}(,[0-9]{3})+$")).allElementsBoundByIndex
            .map { $0.label }
        XCTAssertEqual(amounts.count, 1, "only the member who chose to share shows an amount: \(amounts)")
        UITestSupport.snap("flow-F-08-alex-sees-both", in: self)
        // The circle's unlock reaches him when the app evaluates after Bea's days: capture it here if it appears now (the
        // later steps only check it was shown exactly once in this run).
        captureCircleCelebration("alex", in: app, wait: 45, signedInIsKnown: true)
    }

    // MARK: G

    func celebrates(_ who: String) {
        let script = healthScript(steps: who == "alex" ? 11_000 : 9000)
        let first = launch(health: script)
        ensureAccount(who, in: first)
        // The circle's unlocks are looked for when the app opens: come back with the session kept.
        first.terminate()
        let app = launch(health: script)
        ensureAccount(who, in: app)
        if Self.circleCelebrations[who, default: 0] == 0 {
            // The server also evaluates when a member opens the circle: nudge it like a person would.
            openCircle(in: app)
            captureCircleCelebration(who, in: app, wait: 30)
        }
        XCTAssertEqual(Self.circleCelebrations[who], 1, "\(who) is shown the circle celebration once")
        // Once only: after another launch it is not shown again.
        app.terminate()
        let again = launch(health: script)
        ensureAccount(who, in: again)
        XCTAssertEqual(Self.circleCelebrations[who], 1, "the celebration is not shown again after a relaunch")
        // The gallery's Circle section holds it.
        UITestSupport.tab("Profile", in: again).tap()
        UITestSupport.tap("profile.achievements", in: again)
        XCTAssertTrue(el("screen.achievements", in: again).waitForExistence(timeout: 15))
        let section = el("achievements.circles", in: again)
        scrollTo(section, in: again, maxSwipes: 20)
        XCTAssertTrue(section.exists, "the gallery has a Circle section")
        UITestSupport.snap("flow-G-\(who)-gallery-circle-section", in: self)
    }

    func test09_AlexCelebratesTheCircleAchievement() {
        celebrates("alex")
    }

    func test10_BeaCelebratesTheCircleAchievement() {
        celebrates("bea")
    }

    // MARK: H and I

    func equipFlow(_ who: String) {
        let app = launch(health: healthScript(steps: 9000))
        ensureAccount(who, in: app)
        UITestSupport.dismissAchievementCelebrations(app, timeout: 2)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.rewards", in: app)
        XCTAssertTrue(el("screen.profileRewards", in: app).waitForExistence(timeout: 15))
        let banner = app.buttons["wardrobe.profile.profilebanner:steadyweek"]
        scrollTo(banner, in: app)
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "the circle banner is listed")
        UITestSupport.snap("flow-H-\(who)-rewards-owned", in: self)
        XCTAssertTrue(
            banner.label.contains("Others can see this one"),
            "the banner is marked as visible to others"
        )
        banner.tap()
        UITestSupport.snap("flow-H-\(who)-preview", in: self)
        UITestSupport.tap("profile.rewards.wear", in: app)
        XCTAssertTrue(el("profile.rewards.takeOff", in: app).waitForExistence(timeout: 15), "equipped")
        UITestSupport.snap("flow-H-\(who)-equipped", in: self)
        UITestSupport.tap("profile.rewards.takeOff", in: app)
        XCTAssertTrue(el("profile.rewards.wear", in: app).waitForExistence(timeout: 15), "unequipped")
        UITestSupport.tap("profile.rewards.wear", in: app)
        XCTAssertTrue(el("profile.rewards.takeOff", in: app).waitForExistence(timeout: 15), "equipped again")
        UITestSupport.snap("flow-H-\(who)-equipped-again", in: self)
    }

    func test11_BeaEquipsTheCircleBanner() {
        equipFlow("bea")
    }

    func test12_AlexEquipsTheCircleBanner() {
        equipFlow("alex")
    }

    func test13_AlexSeesBeasBannerInTheMemberSheetAndItPersists() {
        let app = launch(health: healthScript(steps: 11_000))
        ensureAccount("alex", in: app)
        openCircle(in: app)
        UITestSupport.tap("circle.tab.members", in: app)
        UITestSupport.tap("circle.member.\(Self.accounts["bea"]!.handle)", in: app)
        XCTAssertTrue(el("screen.circleMember", in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(el("member.header", in: app).waitForExistence(timeout: 20), "Alex sees Bea's banner and frame")
        UITestSupport.snap("flow-I-alex-sees-beas-banner", in: self)
        // Bea's equipped state persists across a relaunch.
        let relaunched = launch(health: healthScript(steps: 9000))
        ensureAccount("bea", in: relaunched)
        UITestSupport.tab("Profile", in: relaunched).tap()
        UITestSupport.tap("profile.rewards", in: relaunched)
        let wearing = relaunched.staticTexts["Wearing"]
        XCTAssertTrue(wearing.waitForExistence(timeout: 20), "the equipped banner is still worn after a relaunch")
        UITestSupport.snap("flow-I-bea-persisted", in: self)
    }

    // MARK: J

    func test14_BeaDeletesHerAccountAndAlexStillSeesAConsistentCircle() {
        let app = launch(health: healthScript(steps: 9000))
        ensureAccount("bea", in: app)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.delete", in: app)
        UITestSupport.snap("flow-J-bea-delete-sheet", in: self)
        UITestSupport.type("DELETE", into: app.textFields["profile.delete.confirmField"])
        UITestSupport.dismissKeyboard(app)
        UITestSupport.tap("profile.delete.confirm", in: app)
        XCTAssertTrue(app.buttons["auth.start"].waitForExistence(timeout: 60), "the deleted account lands on the welcome screen")
        UITestSupport.snap("flow-J-bea-deleted", in: self)

        let alex = launch(health: healthScript(steps: 11_000))
        ensureAccount("alex", in: alex)
        openCommitmentFromToday(in: alex)
        let names = alex.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Bea'"))
        XCTAssertEqual(names.count, 0, "Bea's name is gone from the commitment")
        XCTAssertTrue(keptDays(in: alex).count >= 1, "Alex's own days remain")
        UITestSupport.snap("flow-J-alex-commitment-after", in: self)
        alex.navigationBars.buttons.element(boundBy: 0).tap()
        openCircle(in: alex)
        UITestSupport.tap("circle.tab.members", in: alex)
        XCTAssertFalse(el("circle.member.\(Self.accounts["bea"]!.handle)", in: alex).exists, "Bea is no longer a member")
        // The circle is the server's, so the deletion shows: Alex's own row is the only member, nobody unnamed is left, and
        // the header counts one member (it counted two before).
        XCTAssertTrue(el("circle.member.\(Self.accounts["alex"]!.handle)", in: alex).waitForExistence(timeout: 20), "Alex is listed")
        XCTAssertFalse(
            alex.staticTexts.matching(NSPredicate(format: "label == '?' OR label CONTAINS 'Unknown member'")).firstMatch.exists,
            "no unnamed '?' member is left behind"
        )
        let memberRows = alex.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circle.member.'")).count
        XCTAssertEqual(memberRows, 1, "only Alex is listed")
        UITestSupport.tap("circle.tab.overview", in: alex)
        XCTAssertTrue(waitForText("1 member", in: alex, timeout: 20), "the header member count dropped to 1")
        XCTAssertFalse(waitForText("2 members", in: alex, timeout: 2), "and no longer says 2")
        UITestSupport.snap("flow-J-alex-circle-after", in: self)
    }

    // MARK: Second device (the same account, an empty local store, the server kept)

    /// A second phone or a fresh install: this device's local data is erased at launch (`--reset-local-store`), the session
    /// is signed out first, and Alex signs in again. Everything he sees must come from the server.
    func test17_AlexOnASecondDeviceSeesTheCircleTheCommitmentAndHisBanner() {
        let app = launch(health: healthScript(steps: 11_000), extra: ["--reset-local-store"])
        // The previous step ended signed out; a leftover session would not be a second device.
        signIn("alex", in: app)
        // A device that never saw the celebration shows it again while the unlock is recent (its "seen" list lives on the
        // device): look at it, then dismiss it so the rest can be reached.
        captureCircleCelebration("alex", in: app, wait: 30, signedInIsKnown: true)
        UITestSupport.snap("flow-L01-alex-second-device-today", in: self)
        // The commitment comes from the server.
        let row = commitmentRow(in: app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 40), "the shared commitment is on Today of a device that never saw it")
        UITestSupport.snap("flow-L02-alex-second-device-commitment", in: self)
        // The circle comes from the server.
        UITestSupport.tab("Circles", in: app).tap()
        let listed = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.' AND label CONTAINS %@", Self.circleName)).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 40), "the circle is listed on the second device")
        UITestSupport.snap("flow-L03-alex-second-device-circles", in: self)
        listed.tap()
        XCTAssertTrue(app.staticTexts[Self.circleName].firstMatch.waitForExistence(timeout: 15))
        UITestSupport.tap("circle.tab.members", in: app)
        XCTAssertTrue(el("circle.inviteCode", in: app).waitForExistence(timeout: 20), "the owner still sees the invite code")
        // The equipped banner comes back from the server for the owner (bug b of the previous run).
        UITestSupport.dismissAchievementCelebrations(app, timeout: 2)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.rewards", in: app)
        XCTAssertTrue(el("screen.profileRewards", in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(
            app.staticTexts["Wearing"].waitForExistence(timeout: 30),
            "the banner Alex equipped on his first device is shown as worn on the second"
        )
        let banner = app.buttons["wardrobe.profile.profilebanner:steadyweek"]
        scrollTo(banner, in: app)
        XCTAssertTrue(banner.exists)
        UITestSupport.snap("flow-L04-alex-second-device-banner-worn", in: self)
    }

    // MARK: Screens tour (Alex's account, which still exists after the flow)

    func tourToday(_ app: XCUIApplication, tag: String) {
        UITestSupport.tab("Today", in: app).tap()
        UITestSupport.snap("tour-\(tag)-today-top", in: self)
        let section = el("today.groupCommitments", in: app)
        let row = section.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'today.commitment.' AND NOT (identifier ENDSWITH 'checkIn')"
        )).firstMatch
        scrollTo(row, in: app)
        UITestSupport.snap("tour-\(tag)-today-group-section", in: self)
        UITestSupport.tab("Circles", in: app).tap()
        _ = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.'")).firstMatch.waitForExistence(timeout: 20)
        UITestSupport.snap("tour-\(tag)-circles-list-progress-line", in: self)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.snap("tour-\(tag)-profile", in: self)
    }

    /// The tag for this tour's screenshot names (`light`, `dark`, `xxl`, ...): the operator sets the simulator's appearance
    /// or content size with `simctl ui` and names the run with TEST_RUNNER_INIT_TOUR_TAG.
    var tourTag: String {
        ProcessInfo.processInfo.environment["INIT_TOUR_TAG"] ?? "light"
    }

    func test15_ScreensTour() {
        let tag = tourTag
        let app = launch(health: healthScript(steps: 11_000))
        ensureAccount("alex", in: app)
        tourToday(app, tag: tag)
        UITestSupport.tap("profile.achievements", in: app)
        _ = el("screen.achievements", in: app).waitForExistence(timeout: 15)
        UITestSupport.snap("tour-\(tag)-achievements-top", in: self)
        let circles = el("achievements.circles", in: app)
        scrollTo(circles, in: app, maxSwipes: 20)
        UITestSupport.snap("tour-\(tag)-achievements-circle-section", in: self)
        UITestSupport.tap("achievements.done", in: app)
        UITestSupport.tap("profile.rewards", in: app)
        _ = el("screen.profileRewards", in: app).waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 2) // let the sheet finish rising before the picture
        UITestSupport.snap("tour-\(tag)-frames-and-banners", in: self)
        app.swipeUp()
        UITestSupport.snap("tour-\(tag)-frames-and-banners-lower", in: self)
        app.swipeDown() // back to the top, where the close button is
        if el("profile.rewards.close", in: app).waitForExistence(timeout: 5) {
            UITestSupport.tap("profile.rewards.close", in: app)
        } else {
            app.buttons["Done"].tap()
        }
        UITestSupport.tap("profile.recap", in: app)
        Thread.sleep(forTimeInterval: 3)
        UITestSupport.snap("tour-\(tag)-wrapped", in: self)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        // The circle: overview, Activity, the creation flow, members.
        openCircle(in: app)
        UITestSupport.snap("tour-\(tag)-circle-overview", in: self)
        UITestSupport.tap("circle.tab.activity", in: app)
        Thread.sleep(forTimeInterval: 2)
        UITestSupport.snap("tour-\(tag)-circle-activity", in: self)
        UITestSupport.tap("circle.commitment.create", in: app)
        _ = el("groupCommitment.create", in: app).waitForExistence(timeout: 15)
        UITestSupport.snap("tour-\(tag)-create-flow", in: self)
        app.swipeUp()
        UITestSupport.snap("tour-\(tag)-create-flow-lower", in: self)
        app.buttons["Cancel"].tap()
        UITestSupport.tap("circle.tab.members", in: app)
        UITestSupport.snap("tour-\(tag)-circle-members", in: self)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        UITestSupport.tab("Today", in: app).tap()
        openCommitmentFromToday(in: app)
        UITestSupport.snap("tour-\(tag)-commitment-detail", in: self)
        app.swipeUp()
        UITestSupport.snap("tour-\(tag)-commitment-detail-lower", in: self)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        // The personal goal's automatic-tracking card, in goal detail.
        let goal = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'today.goal.'")).firstMatch
        scrollTo(goal, in: app, maxSwipes: 6)
        if goal.exists, goal.isHittable {
            goal.tap()
            Thread.sleep(forTimeInterval: 2)
            UITestSupport.snap("tour-\(tag)-goal-detail", in: self)
            app.swipeUp()
            UITestSupport.snap("tour-\(tag)-goal-detail-lower", in: self)
        }
    }

    // MARK: A new account: the Health step and the tutorial overlay

    /// A fresh account, onboarding with the tour switched ON: captures the Health step (Sleep row) and the tutorial
    /// overlay, which the other steps hide with `--ui-test-no-tour`. Run once per appearance or text size.
    func test18_NewAccountHealthStepAndTutorialOverlay() {
        // A fresh local store: whether the walkthrough was already shown lives on the device, not in the account.
        let app = launch(extra: ["--reset-local-store"], showsTour: true)
        createAccountInApp("dee", app: app, connectHealth: false)
        let overlay = el("tutorial.overlay", in: app)
        XCTAssertTrue(overlay.waitForExistence(timeout: 20), "the walkthrough starts by itself after onboarding")
        UITestSupport.snap("flow-M01-dee-tutorial-overlay", in: self)
        Thread.sleep(forTimeInterval: 6)
        UITestSupport.snap("flow-M02-dee-tutorial-overlay-later", in: self)
        UITestSupport.tap("tutorial.skip", in: app)
        if el("screen.firstLeaf", in: app).waitForExistence(timeout: 10) {
            UITestSupport.snap("flow-M03-dee-first-leaf", in: self)
            UITestSupport.tap("firstLeaf.equip", in: app)
        }
    }
}
