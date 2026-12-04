import XCTest

/// InIt AI on the Milo screen with the on-device mock gateway. Runs only in a build made with
/// `AI_MODE=mock` (e.g. `xcodebuild … AI_MODE=mock test`); the default build has AI off and skips it.
final class MiloAIUITests: XCTestCase {
    func testConsentThenGoalFromPlainWords() throws {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Milo", in: app).tap()
        let invitation = app.descendants(matching: .any)["milo.aiInvitation"]
        guard invitation.waitForExistence(timeout: 8) else {
            throw XCTSkip("This build has InIt AI off (AI_MODE=off).")
        }
        UITestSupport.snap("60-milo-ai-invitation", in: self)
        invitation.tap()
        let consent = app.switches["ai.consent.external"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        UITestSupport.snap("61-milo-ai-settings-off", in: self)
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() // the switch itself, not the label
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: consent)
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 5), .completed, "consent switched on")
        let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Development mock'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5), "says where answers come from")
        UITestSupport.snap("62-milo-ai-settings-on", in: self)
        app.navigationBars.buttons["Done"].tap()

        let composer = app.descendants(matching: .any)["milo.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        composer.tap()
        composer.typeText("I want to get healthier and start going to the gym again")
        app.buttons["milo.send"].tap()
        XCTAssertTrue(app.staticTexts["Work out twice a week"].waitForExistence(timeout: 10), "a validated draft, not yet a goal")
        UITestSupport.dismissKeyboard(app)
        UITestSupport.snap("63-milo-ai-proposal", in: self)
        UITestSupport.tap("milo.approve", in: app)
        XCTAssertTrue(app.staticTexts["Added to Today"].waitForExistence(timeout: 5))
        UITestSupport.tab("Today", in: app).tap()
        XCTAssertTrue(app.staticTexts["Work out twice a week"].waitForExistence(timeout: 5), "created through the normal goal path")
        UITestSupport.snap("64-today-with-ai-goal", in: self)
    }
}
