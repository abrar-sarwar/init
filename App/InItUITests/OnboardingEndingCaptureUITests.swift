import XCTest

/// Captures the ending from the real app, moment by moment, using Developer Tools' "Jump" menu
/// (DEBUG builds only) to hold the ending's clock at named moments. Screenshots go to
/// INIT_SCREENSHOT_DIR. Variants cover Reduce Motion and large text. (Real dark mode is verified by running the walkthrough with the
/// simulator set to dark; Developer Tools' "Dark" does not change the app's colour tokens.)
final class OnboardingEndingCaptureUITests: XCTestCase {
    static let allStops = [
        "Flourish",
        "Day 1",
        "Day 5",
        "Day 10",
        "Day 30",
        "Day 100",
        "Day 1,000",
        "Day 1,000,000,000",
        "Message 1",
        "Final"
    ]

    private func slug(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "-")
    }

    /// Picks `label` from a Developer Tools picker (a menu or a pushed list).
    @MainActor
    private func choose(_ label: String, in picker: String, app: XCUIApplication) {
        UITestSupport.tap(picker, in: app)
        let option = app.buttons[label].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "no option \(label)")
        option.tap()
        let back = app.navigationBars.buttons["Developer Tools"]
        if back.exists, back.isHittable {
            back.tap()
        }
    }

    @MainActor
    private func capture(prefix: String, stops: [String], dark: Bool = false, reduceMotion: Bool = false, textSize: String? = nil) {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh()
        UITestSupport.createAccountAndOnboard(app, test: self)
        UITestSupport.tab("Profile", in: app).tap()
        UITestSupport.tap("profile.developerTools", in: app)
        if dark {
            choose("Dark", in: "developer.appearance", app: app)
        }
        if let textSize {
            choose(textSize, in: "developer.textSize", app: app)
        }
        if reduceMotion {
            let toggle = app.switches["developer.reduceMotion"]
            var swipes = 0
            while !toggle.exists, swipes < 8 {
                app.swipeUp()
                swipes += 1
            }
            toggle.tap()
        }
        // The options live at the bottom of the form; the preview button is at the top.
        let completion = app.buttons["developer.onboarding.completion"]
        var up = 0
        while !(completion.exists && completion.isHittable), up < 14 {
            app.swipeDown()
            up += 1
        }
        completion.tap()
        XCTAssertTrue(UITestSupport.scene("ready", in: app).waitForExistence(timeout: 8))
        let jump = app.buttons["developer.ending.jump"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        for stop in stops {
            jump.tap()
            let item = app.buttons[stop].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 4), "no stop \(stop)")
            item.tap()
            Thread.sleep(forTimeInterval: 0.7)
            let seconds = app.staticTexts["developer.ending.scrubValue"].label
            XCTContext.runActivity(named: "\(stop) at \(seconds)") { _ in }
            UITestSupport.snap("\(prefix)-\(slug(stop))", in: self)
        }
        XCTAssertTrue(
            app.buttons["onboarding.continue"].exists || stops.last != "Final",
            "the button exists once the sequence has played out"
        )
    }

    @MainActor func testCaptureLight() {
        capture(prefix: "light", stops: Self.allStops)
    }

    @MainActor func testCaptureReduceMotion() {
        capture(prefix: "reduced", stops: Self.allStops, reduceMotion: true)
    }

    @MainActor func testCaptureLargeText() {
        capture(prefix: "xxl", stops: ["Flourish", "Message 1", "Final"], textSize: "Accessibility 3")
    }
}
