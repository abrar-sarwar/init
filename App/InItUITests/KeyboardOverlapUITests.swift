import XCTest

/// The keyboard's "Done" never sits on a sheet's pinned Save. On iOS 27 the system keyboard toolbar drew it over the
/// right end of the save bar, so a tap meant to hide the keyboard could save (Phase 5). Checked here on the check-in
/// correction sheet, whose number pad has no key of its own to put it away; New Goal has its own check in
/// `GoalEditorUITests`. The nutrition sheets use the same `HideKeyboardButton`.
final class KeyboardOverlapUITests: XCTestCase {
    @MainActor
    func testCorrectionSheetHideKeyboardClearOfSave() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self, goalTitle: "Read 20 pages a day")
        XCTAssertTrue(UITestSupport.tab("Today", in: app).waitForExistence(timeout: 10))
        let quick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "today.quick.")).firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout: 8), "a quick check-in")
        quick.tap()
        // An amount goal opens the check-in sheet: enter an amount and save it.
        let quantity = app.textFields["checkin.quantity"]
        if quantity.waitForExistence(timeout: 4) {
            UITestSupport.type("20", into: quantity)
            UITestSupport.tap("checkin.save", in: app)
        }
        UITestSupport.dismissAchievementCelebrations(app)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.openSettings(app)
        UITestSupport.tap("profile.activityLog", in: app)
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "log.row.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "the check-in is in the log")
        row.tap()
        let field = app.textFields["log.entry.value"]
        XCTAssertTrue(field.waitForExistence(timeout: 6), "the amount field")
        field.tap()

        let done = app.buttons["keyboard.done"]
        let save = app.buttons["log.entry.save"]
        XCTAssertTrue(done.waitForExistence(timeout: 4), "a way to put the number pad away")
        UITestSupport.snap("keyboard-correction-sheet", in: self)
        XCTAssertTrue(save.isHittable, "Save stays reachable with the keyboard up")
        XCTAssertFalse(done.frame.intersects(save.frame), "the hide-keyboard button is clear of Save: \(done.frame) vs \(save.frame)")
        done.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 2), "the sheet is still open: that tap saved nothing")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 4), .completed, "the keyboard went away")
    }
}
