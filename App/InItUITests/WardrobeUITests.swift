import XCTest

final class WardrobeUITests: XCTestCase {
    /// Customise Milo from Profile, save, relaunch without resetting, and find the same look.
    func testWardrobeCustomisationPersistsAcrossRelaunch() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self, dismissCelebrations: false)
        // The first goal from onboarding earns "First step"; the unlock celebration shows it once.
        XCTAssertTrue(app.buttons["achievement.celebration.dismiss"].waitForExistence(timeout: 20), "first goal is celebrated")
        UITestSupport.snap("50-today-achievement", in: self)
        UITestSupport.dismissAchievementCelebrations(app)

        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.wardrobe", in: app)
        XCTAssertTrue(app.buttons["milo.color.lilac"].waitForExistence(timeout: 8))
        UITestSupport.snap("51-wardrobe-default", in: self)

        app.buttons["milo.color.lilac"].tap()
        // Each kind of piece has a shortcut in the bar above the list.
        UITestSupport.tap("wardrobe.category.outfit", in: app)
        UITestSupport.tap("milo.outfit.chef", in: app)
        XCTAssertFalse(app.buttons["milo.outfit.chef"].isSelected, "previewing a locked outfit never equips it")
        UITestSupport.snap("52-wardrobe-chef", in: self)
        // Locked outfits explain themselves instead of doing nothing.
        UITestSupport.tap("milo.outfit.astronaut", in: app)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Seven days in'")).firstMatch
            .waitForExistence(timeout: 4))
        UITestSupport.tap("milo.outfit.gamer", in: app)
        // Making a goal unlocks no costume: the party hat comes from a finished focus session, so
        // here it only previews.
        UITestSupport.tap("wardrobe.category.hat", in: app)
        UITestSupport.tap("milo.hat.party", in: app)
        XCTAssertFalse(app.buttons["milo.hat.party"].isSelected, "creating a goal didn't unlock the party hat")
        // A free hat on the head takes the gamer outfit off (they overlap); put the outfit back on.
        UITestSupport.tap("milo.hat.beanie", in: app)
        UITestSupport.tap("wardrobe.category.outfit", in: app)
        UITestSupport.tap("milo.outfit.gamer", in: app)
        UITestSupport.tap("wardrobe.category.shoes", in: app)
        UITestSupport.tap("milo.shoes.sneakers", in: app)
        UITestSupport.tap("wardrobe.category.background", in: app)
        UITestSupport.tap("milo.background.sunset", in: app)
        UITestSupport.snap("53-wardrobe-gamer-sunset", in: self)
        UITestSupport.tap("wardrobe.save", in: app)
        XCTAssertTrue(app.buttons["profile.wardrobe"].waitForExistence(timeout: 5), "saving closes the wardrobe")
        UITestSupport.snap("54-profile-with-custom-milo", in: self)

        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        XCTAssertTrue(UITestSupport.tab("Profile", in: app).waitForExistence(timeout: 15), "still signed in after relaunch")
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.wardrobe", in: app)
        XCTAssertTrue(app.buttons["milo.color.lilac"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["milo.color.lilac"].isSelected, "the saved colour is still selected after relaunch")
        UITestSupport.tap("wardrobe.category.outfit", in: app)
        let gamer = app.buttons["milo.outfit.gamer"]
        XCTAssertTrue(gamer.waitForExistence(timeout: 8))
        XCTAssertTrue(gamer.isSelected, "the saved outfit is still selected after relaunch")
        XCTAssertFalse(app.buttons["milo.outfit.chef"].isSelected)
        UITestSupport.snap("55-wardrobe-after-relaunch", in: self)
    }
}
