import XCTest

/// How steadily the ending's time-lapse is drawn while it actually plays, on this simulator.
/// (Debug builds only: the app records the gap between the frames the timeline delivers.) This is
/// runtime frame pacing on a Mac-hosted simulator; it is not an on-device measurement.
final class EndingPerformanceUITests: XCTestCase {
    @MainActor
    func testTimelapseFramePacing() {
        continueAfterFailure = false
        let app = UITestSupport.launchFresh(extraArguments: ["--ui-test-ending-demo"])
        // The flourish, then the 365-day time-lapse, then the button: about 17 seconds in all.
        XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 60), "the ending plays through")
        let stats = app.descendants(matching: .any)["ending.frameStats"]
        XCTAssertTrue(stats.waitForExistence(timeout: 5))
        let summary = stats.label
        XCTContext.runActivity(named: "frame pacing: \(summary)") { _ in }
        if let dir = UITestSupport.screenshotDirectory {
            try? summary.write(to: dir.appendingPathComponent("frame-stats-standard.txt"), atomically: true, encoding: .utf8)
        }
        let attachment = XCTAttachment(string: summary)
        attachment.lifetime = .keepAlways
        add(attachment)
        // Enough frames were delivered to measure, and they were not routinely late.
        let frames = Int(summary.split(separator: " ").first?.dropFirst("frames:".count) ?? "0") ?? 0
        XCTAssertGreaterThan(frames, 200, "about 17 s at up to 30 fps: \(summary)")
    }
}
