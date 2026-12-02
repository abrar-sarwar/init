import XCTest

final class RewardsUITests: XCTestCase {
    private func everything(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any)
    }

    /// A first check-in unlocks "Showed up" and its reward, the celebration shows Milo wearing it, and the
    /// wardrobe then shows what is owned, what is New, and what is still locked (with its requirement).
    func testRewardCelebrationAndWardrobeStates() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self, dismissCelebrations: false)
        // "First step" (no reward) first, then check in for "Showed up", which hands out the crown.
        UITestSupport.dismissAchievementCelebrations(app)
        UITestSupport.tap("today.quick.checkIn", in: app)
        // "Read 20 pages" is an amount, so Check in opens the sheet: log the whole 20 to finish the day.
        let quantity = app.textFields["checkin.quantity"]
        XCTAssertTrue(quantity.waitForExistence(timeout: 8), "an amount goal asks how much")
        UITestSupport.type("20", into: quantity)
        UITestSupport.dismissKeyboard(app)
        UITestSupport.tap("checkin.save", in: app)

        let open = app.buttons["achievement.celebration.wardrobe"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "an unlock with a reward offers the wardrobe")
        XCTAssertTrue(app.staticTexts["Unlocked for Milo"].exists, "the reward is previewed on Milo")
        UITestSupport.snap("70-reward-celebration", in: self)
        open.tap()

        // "Open wardrobe" takes the person to Milo's place, where the wardrobe door says how many are new.
        XCTAssertTrue(everything(app)["milo.growth"].waitForExistence(timeout: 8), "Milo's place shows his growth")
        UITestSupport.snap("77-milo-with-new-items", in: self)
        UITestSupport.tap("milo.door.wardrobe", in: app)
        XCTAssertTrue(everything(app)["screen.wardrobe"].waitForExistence(timeout: 8))

        UITestSupport.tap("wardrobe.category.hat", in: app)
        XCTAssertTrue(app.buttons["milo.hat.crown"].waitForExistence(timeout: 6))
        XCTAssertTrue(
            app.buttons["milo.hat.crown"].label.hasSuffix("new"),
            "the unlocked crown is marked New: \(app.buttons["milo.hat.crown"].label)"
        )
        XCTAssertTrue(app.buttons["milo.hat.laurel"].label.contains("locked"), "the laurel is locked")
        UITestSupport.snap("71-wardrobe-owned-new-and-locked", in: self)

        // A locked reward previews on Milo without equipping, and says what it takes.
        UITestSupport.tap("milo.hat.laurel", in: app)
        XCTAssertFalse(app.buttons["milo.hat.laurel"].isSelected)
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Century Club'")).firstMatch.waitForExistence(timeout: 4),
            "the requirement is shown"
        )
        UITestSupport.snap("72-wardrobe-locked-preview", in: self)

        // Wearing the New crown equips it; the choice survives Save.
        UITestSupport.tap("milo.hat.crown", in: app)
        XCTAssertTrue(app.buttons["milo.hat.crown"].isSelected, "equipped state is shown")
        UITestSupport.snap("73-wardrobe-equipped", in: self)

        UITestSupport.tap("wardrobe.category.profile", in: app)
        XCTAssertTrue(everything(app)["wardrobe.profile.profileframe:leaf"].waitForExistence(timeout: 5))
        UITestSupport.snap("74-wardrobe-profile-rewards", in: self)

        UITestSupport.tap("wardrobe.category.decoration", in: app)
        XCTAssertTrue(app.buttons["milo.decoration.lanterns"].waitForExistence(timeout: 5), "circle and seasonal decorations are listed")
        UITestSupport.snap("75-wardrobe-decorations", in: self)
        UITestSupport.tap("wardrobe.save", in: app)
    }

    /// Milo's tab shows his growth stage, a quiet bar that only ever fills.
    func testMiloShowsGrowth() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Milo", in: app).tap()
        XCTAssertTrue(everything(app)["milo.growth"].waitForExistence(timeout: 8))
        XCTAssertTrue(everything(app)["milo.growth"].label.contains("Seed") || everything(app)["milo.growth"].label.contains("Sprout"))
        UITestSupport.snap("76-milo-growth", in: self)
    }
}
