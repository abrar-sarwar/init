import XCTest

final class MiloUITests: XCTestCase {
    func testMiloProposesGoalAndCustomizes() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Milo", in: app).tap()
        let composer = app.descendants(matching: .any)["milo.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        UITestSupport.snap("40-milo-home", in: self)
        composer.tap()
        composer.typeText("I want to learn how to play guitar")
        app.buttons["milo.send"].tap()
        XCTAssertTrue(app.staticTexts["Practice 20 minutes a day"].waitForExistence(timeout: 8), "Milo proposes a concrete goal")
        UITestSupport.dismissKeyboard(app)
        UITestSupport.snap("41-milo-proposal", in: self)
        UITestSupport.tap("milo.approve", in: app)
        XCTAssertTrue(app.staticTexts["Added to Today"].waitForExistence(timeout: 5))
        UITestSupport.tap("milo.customize", in: app)
        UITestSupport.tap("milo.color.peach", in: app)
        UITestSupport.tap("wardrobe.category.outfit", in: app)
        UITestSupport.tap("milo.outfit.gamer", in: app)
        XCTAssertTrue(app.buttons["milo.outfit.gamer"].isSelected)
        UITestSupport.tap("wardrobe.category.accessory", in: app)
        UITestSupport.tap("milo.accessory.star", in: app)
        UITestSupport.snap("42-milo-customize", in: self)
        UITestSupport.tap("milo.customize.done", in: app)
        UITestSupport.tab("Today", in: app).tap()
        XCTAssertTrue(app.staticTexts["Practice 20 minutes a day"].waitForExistence(timeout: 5), "approved goal is on Today")
        UITestSupport.snap("43-today-with-milo-goal", in: self)
    }
}
