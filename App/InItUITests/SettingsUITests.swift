import XCTest

/// Phase 6: your own photo and banner are changed by tapping them, and Settings holds the preferences.
final class SettingsUITests: XCTestCase {
    /// iOS 26 shows the menu as a floating card without a Cancel button; tapping outside closes it.
    private func dismissMenu(_ app: XCUIApplication) {
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.12)).tap()
        }
        XCTAssertTrue(app.buttons["Choose from library"].waitForNonExistence(timeout: 5), "the menu closes")
    }

    @MainActor
    func testProfilePhotoMenuAndSettingsSections() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.dismissAchievementCelebrations(app, timeout: 2)
        UITestSupport.tab("Profile", in: app).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 10))
        UITestSupport.snap("phase6-01-profile", in: self)

        // Tapping your own photo offers the library (and the camera where there is one); there is nothing to remove yet.
        UITestSupport.tap("profile.avatar", in: app)
        XCTAssertTrue(app.buttons["Choose from library"].waitForExistence(timeout: 8), "the photo menu opens")
        XCTAssertFalse(app.buttons["Remove photo"].exists, "no photo yet, so nothing to remove")
        UITestSupport.snap("phase6-02-photo-menu", in: self)
        dismissMenu(app)

        UITestSupport.tap("profile.banner", in: app)
        XCTAssertTrue(app.buttons["Choose from library"].waitForExistence(timeout: 8), "the banner menu opens")
        UITestSupport.snap("phase6-03-banner-menu", in: self)

        // The simulator's library has sample photos: pick one, crop it to the banner shape and save it.
        app.buttons["Choose from library"].firstMatch.tap()
        // The system photo picker's cells are labelled "Photo, <date>".
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        let pickerUp = photo.waitForExistence(timeout: 30)
        UITestSupport.snap("phase6-04-photo-picker", in: self)
        if pickerUp {
            photo.tap()
            let save = app.buttons["profile.crop.use"]
            XCTAssertTrue(save.waitForExistence(timeout: 20), "the crop screen opens with the picked photo")
            UITestSupport.snap("phase6-05-banner-crop", in: self)
            save.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 20), "saving closes the crop screen")
            UITestSupport.snap("phase6-06-profile-with-banner", in: self)
            UITestSupport.tap("profile.banner", in: app)
            XCTAssertTrue(app.buttons["Remove banner"].waitForExistence(timeout: 8), "a saved banner can be removed")
            UITestSupport.snap("phase6-07-banner-menu-with-remove", in: self)
            app.buttons["Remove banner"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Remove banner"].waitForNonExistence(timeout: 8))
        } else {
            // The photo picker runs out of process; where its grid can't be reached, the rest of the test still runs.
            print("PHASE6: photo picker grid not reachable from the UI test")
            app.swipeDown(velocity: .fast)
        }

        UITestSupport.openSettings(app)
        UITestSupport.snap("phase6-08-settings-top", in: self)
        for title in ["Account", "Health and Tracking", "Appearance", "Privacy", "Support"] {
            var swipes = 0
            while !app.staticTexts[title.uppercased()].exists, !app.staticTexts[title].exists, swipes < 8 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(app.staticTexts[title.uppercased()].exists || app.staticTexts[title].exists, "section \(title)")
        }
        UITestSupport.snap("phase6-09-settings-bottom", in: self)

        UITestSupport.tap("settings.blocked", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.blockedPeople"].waitForExistence(timeout: 8))
        UITestSupport.snap("phase6-10-blocked-people", in: self)
        app.navigationBars.buttons.firstMatch.tap()

        UITestSupport.tap("profile.signOut", in: app)
        XCTAssertTrue(app.buttons["auth.start"].waitForExistence(timeout: 20), "signed out from Settings")
    }
}
