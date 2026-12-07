import XCTest

/// Circle pictures end to end: default, custom emblem, editing, removal and relaunch.
final class CircleIdentityUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Return key, not UITestSupport.dismissKeyboard: its swipe can dismiss the sheet we are in.
    private func endEditing() {
        if app.keyboards.firstMatch.exists {
            app.typeText("\n")
        }
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
    }

    private func openCreate() {
        UITestSupport.tab("Circles", in: app).tap()
        UITestSupport.tap("circles.create", in: app)
    }

    func testCreateWithDefaultPictureThenCelebrate() {
        openCreate()
        UITestSupport.snap("90-circle-create", in: self)
        UITestSupport.type("Early Readers", into: app.textFields["circle.name"])
        endEditing()
        UITestSupport.tap("circle.save", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["circle.celebration.line"].waitForExistence(timeout: 6))
        sleep(2)
        UITestSupport.snap("91-circle-celebration", in: self)
        UITestSupport.tap("circle.celebration.enter", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["circle.avatar"].waitForExistence(timeout: 6))
        UITestSupport.snap("92-circle-overview", in: self)
    }

    func testCustomEmblemEditRemoveAndRelaunch() {
        openCreate()
        UITestSupport.type("Iron Club", into: app.textFields["circle.name"])
        endEditing()
        UITestSupport.tap("circle.identity.open", in: app)
        UITestSupport.tap("circle.identity.source.emblem", in: app)
        UITestSupport.tap("circle.identity.emblem.dumbbell", in: app)
        UITestSupport.tap("circle.identity.background.forest", in: app)
        UITestSupport.tap("circle.identity.foreground.pea", in: app)
        UITestSupport.tap("circle.identity.pattern.rings", in: app)
        UITestSupport.snap("93-identity-editor", in: self)
        UITestSupport.tap("circle.identity.done", in: app)
        UITestSupport.snap("94-create-with-emblem", in: self)
        UITestSupport.tap("circle.save", in: app)
        UITestSupport.tap("circle.celebration.enter", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["circle.avatar"].waitForExistence(timeout: 6))
        UITestSupport.snap("95-overview-emblem", in: self)

        // Edit: switch to initials, then remove back to the default pod.
        UITestSupport.tap("circle.menu", in: app)
        app.buttons["Edit circle"].tap()
        UITestSupport.tap("circle.identity.open", in: app)
        UITestSupport.tap("circle.identity.source.initials", in: app)
        UITestSupport.snap("96-identity-initials", in: self)
        UITestSupport.tap("circle.identity.source.default", in: app)
        UITestSupport.tap("circle.identity.done", in: app)
        UITestSupport.tap("circle.save", in: app)

        // Persistence across relaunch.
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        UITestSupport.tab("Circles", in: app).tap()
        XCTAssertTrue(app.staticTexts["Iron Club"].waitForExistence(timeout: 8))
        UITestSupport.snap("97-circles-after-relaunch", in: self)
    }
}

/// The same CircleAvatar across every screen that shows a circle, plus the photo flow.
final class CircleIdentitySurfacesUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Return key, not UITestSupport.dismissKeyboard: its swipe can dismiss the sheet we are in.
    private func endEditing() {
        if app.keyboards.firstMatch.exists {
            app.typeText("\n")
        }
    }

    /// Generous waits: these tests share a busy machine with other simulators.
    private func tap(_ id: String, in app: XCUIApplication) {
        // Tab views stay alive off-screen, so the same id can exist twice: tap the one you can see.
        let query = app.descendants(matching: .any).matching(identifier: id)
        func visible() -> XCUIElement? {
            query.allElementsBoundByIndex.first { $0.exists && $0.isHittable }
        }
        let deadline = Date().addingTimeInterval(50)
        var swiped = false
        while Date() < deadline {
            // Creating and joining a circle are in the menu behind the plus on Circles.
            if id == "circles.create", visible() == nil, app.buttons["circles.add"].isHittable {
                app.buttons["circles.add"].tap()
            }
            if let found = visible() {
                found.tap()
                return
            }
            if !swiped, Date() > deadline.addingTimeInterval(-30) {
                app.swipeUp()
                swiped = true
            }
            usleep(500_000)
        }
        XCTFail("missing \(id)")
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestSupport.launchFresh(extraArguments: ["--ui-test-sample-photos"])
        UITestSupport.createAccountAndOnboard(app, test: self)
    }

    private func createCircle(named name: String, emblem: String = "dumbbell") {
        UITestSupport.tab("Circles", in: app).tap()
        tap("circles.create", in: app)
        UITestSupport.type(name, into: app.textFields["circle.name"])
        endEditing()
        tap("circle.identity.open", in: app)
        tap("circle.identity.source.emblem", in: app)
        tap("circle.identity.emblem.\(emblem)", in: app)
        tap("circle.identity.background.forest", in: app)
        tap("circle.identity.foreground.pea", in: app)
        tap("circle.identity.done", in: app)
        tap("circle.save", in: app)
        tap("circle.celebration.enter", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["circle.avatar"].waitForExistence(timeout: 6))
    }

    func testSameAvatarOnEverySurface() {
        createCircle(named: "Iron Club")
        UITestSupport.snap("100-circle-overview", in: self)

        // Chat header
        tap("circle.chat", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["screen.circleChat"].waitForExistence(timeout: 6))
        UITestSupport.snap("101-circle-chat-header", in: self)
        app.navigationBars.buttons.firstMatch.tap()

        // Settings (edit)
        tap("circle.menu", in: app)
        app.buttons["Edit circle"].tap()
        XCTAssertTrue(app.buttons["circle.identity.open"].waitForExistence(timeout: 5))
        UITestSupport.snap("102-circle-settings", in: self)
        app.buttons["Cancel"].tap()

        // Recap share card
        tap("circle.tab.activity", in: app)
        tap("circle.recap", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["recap.card"].waitForExistence(timeout: 6))
        UITestSupport.snap("103-share-card", in: self)
        app.navigationBars.buttons.firstMatch.tap()

        // A circle challenge: the circle chip on its detail screen.
        UITestSupport.tapMenuItem("circle.manage.newChallenge", inMenu: "circle.menu", in: app)
        UITestSupport.type("Lift together", into: app.textFields["challenge.editor.title"])
        endEditing()
        tap("challenge.editor.measure.count", in: app)
        UITestSupport.type("50", into: app.textFields["challenge.editor.target"])
        UITestSupport.type("sessions", into: app.textFields["challenge.editor.unit"])
        endEditing()
        tap("challenge.editor.category.reading", in: app)
        UITestSupport.tap("challenge.editor.save", in: app)
        tap("circle.tab.overview", in: app)
        let row = app.buttons["challenge.row.Lift together"]
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.challenge"].waitForExistence(timeout: 6))
        UITestSupport.snap("104-challenge-circle-chip", in: self)
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
    }

    func testCircleListMessagesDiscoverTodayNotifications() {
        createCircle(named: "Iron Club")
        app.navigationBars.buttons.firstMatch.tap()
        // My Circles, Discover, Recommended
        XCTAssertTrue(app.staticTexts["Iron Club"].waitForExistence(timeout: 30))
        UITestSupport.snap("105-my-circles", in: self)
        tap("circles.section.discover", in: app)
        sleep(2)
        UITestSupport.snap("107-discover", in: self)
        tap("circles.section.recommended", in: app)
        sleep(2)
        UITestSupport.snap("108-recommended", in: self)

        // Today, Messages and Notifications (Messages opens from Today)
        UITestSupport.tab("Today", in: app).tap()
        sleep(1)
        UITestSupport.snap("109-today", in: self)
        // Kept-alive tabs leave a second, off-screen copy of this button; Today's sits left of the bell.
        let shortcuts = app.buttons.matching(identifier: "messages.open").allElementsBoundByIndex
        XCTAssertTrue(shortcuts.first?.waitForExistence(timeout: 30) ?? false)
        shortcuts.min { $0.frame.midX < $1.frame.midX }?.tap()
        XCTAssertTrue(app.staticTexts["Iron Club"].firstMatch.waitForExistence(timeout: 30), "the circle's conversation row")
        UITestSupport.snap("106-messages", in: self)
        if app.buttons["Done"].exists {
            app.buttons["Done"].firstMatch.tap()
        } else {
            app.swipeDown()
        }
        tap("today.notifications", in: app)
        sleep(1)
        UITestSupport.snap("110-notifications", in: self)
    }

    /// Crop, zoom, position, upload, persistence, replace and remove, with a generated photo standing in for
    /// the system picker (DEBUG + `--ui-test-sample-photos`).
    func testSamplePhotoCropReplaceRemoveFlow() {
        UITestSupport.tab("Circles", in: app).tap()
        tap("circles.create", in: app)
        UITestSupport.type("Photo Club", into: app.textFields["circle.name"])
        endEditing()
        tap("circle.identity.open", in: app)
        tap("circle.identity.source.image", in: app)
        tap("circle.identity.samplePhoto", in: app)
        XCTAssertTrue(app.sliders["circle.crop.zoom"].waitForExistence(timeout: 30), "crop screen opens")
        UITestSupport.snap("131-crop", in: self)
        app.sliders["circle.crop.zoom"].adjust(toNormalizedSliderPosition: 0.6)
        app.otherElements["circle.crop.window"].swipeLeft()
        UITestSupport.snap("132-crop-zoomed-moved", in: self)
        tap("circle.crop.use", in: app)
        XCTAssertTrue(app.buttons["circle.identity.removePhoto"].waitForExistence(timeout: 30), "photo saved")
        UITestSupport.snap("133-photo-chosen", in: self)

        // Replace
        tap("circle.identity.samplePhoto", in: app)
        XCTAssertTrue(app.sliders["circle.crop.zoom"].waitForExistence(timeout: 30))
        tap("circle.crop.use", in: app)
        XCTAssertTrue(app.buttons["circle.identity.removePhoto"].waitForExistence(timeout: 30))
        UITestSupport.snap("134-photo-replaced", in: self)
        tap("circle.identity.done", in: app)
        tap("circle.save", in: app)
        tap("circle.celebration.enter", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["circle.avatar"].waitForExistence(timeout: 30))
        UITestSupport.snap("135-overview-photo", in: self)

        // Persists across relaunch
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        UITestSupport.tab("Circles", in: app).tap()
        XCTAssertTrue(app.staticTexts["Photo Club"].waitForExistence(timeout: 30))
        UITestSupport.snap("136-photo-after-relaunch", in: self)

        // Remove restores the pea pod
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'circles.row.'")).firstMatch.tap()
        tap("circle.menu", in: app)
        app.buttons["Edit circle"].tap()
        tap("circle.identity.open", in: app)
        tap("circle.identity.removePhoto", in: app)
        XCTAssertFalse(app.buttons["circle.identity.removePhoto"].exists)
        UITestSupport.snap("137-photo-removed", in: self)
    }

    /// Photo library selection, crop/zoom/position, persistence, replace and remove.
    /// Needs two photos in the simulator library (`simctl addmedia`).
    func testPhotoLibraryFlow() {
        UITestSupport.tab("Circles", in: app).tap()
        tap("circles.create", in: app)
        UITestSupport.type("Photo Club", into: app.textFields["circle.name"])
        endEditing()
        tap("circle.identity.open", in: app)
        tap("circle.identity.source.image", in: app)
        UITestSupport.snap("120-photo-source", in: self)
        tap("circle.identity.photoPicker", in: app)
        let photo = app.scrollViews.images.firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 12), "photo picker shows library photos")
        photo.tap()
        sleep(4)
        UITestSupport.snap("121a-after-pick", in: self)
        XCTAssertTrue(app.sliders["circle.crop.zoom"].waitForExistence(timeout: 30), "crop screen opens")
        UITestSupport.snap("121-crop", in: self)
        app.sliders["circle.crop.zoom"].adjust(toNormalizedSliderPosition: 0.6)
        app.otherElements["circle.crop.window"].swipeLeft()
        UITestSupport.snap("122-crop-zoomed-moved", in: self)
        tap("circle.crop.use", in: app)
        XCTAssertTrue(app.buttons["circle.identity.removePhoto"].waitForExistence(timeout: 10), "photo saved")
        UITestSupport.snap("123-photo-chosen", in: self)

        // Replace
        tap("circle.identity.photoPicker", in: app)
        let second = app.scrollViews.images.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 12))
        second.tap()
        XCTAssertTrue(app.sliders["circle.crop.zoom"].waitForExistence(timeout: 12))
        tap("circle.crop.use", in: app)
        XCTAssertTrue(app.buttons["circle.identity.removePhoto"].waitForExistence(timeout: 10))
        UITestSupport.snap("124-photo-replaced", in: self)
        tap("circle.identity.done", in: app)
        tap("circle.save", in: app)
        tap("circle.celebration.enter", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["circle.avatar"].waitForExistence(timeout: 6))
        UITestSupport.snap("125-overview-photo", in: self)

        // Persists across relaunch
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-local-store" }
        app.launch()
        UITestSupport.tab("Circles", in: app).tap()
        XCTAssertTrue(app.staticTexts["Photo Club"].waitForExistence(timeout: 8))
        UITestSupport.snap("126-photo-after-relaunch", in: self)

        // Remove restores the pea pod
        app.staticTexts["Photo Club"].firstMatch.tap()
        tap("circle.menu", in: app)
        app.buttons["Edit circle"].tap()
        tap("circle.identity.open", in: app)
        tap("circle.identity.removePhoto", in: app)
        XCTAssertFalse(app.buttons["circle.identity.removePhoto"].exists)
        UITestSupport.snap("127-photo-removed", in: self)
    }
}
