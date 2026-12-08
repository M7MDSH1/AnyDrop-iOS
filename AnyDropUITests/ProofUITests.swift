import XCTest

/// Runs the proof in the app the way a person would see it. Screenshots are kept for the CI artifacts.
final class ProofUITests: XCTestCase {
    func testLinkDownloadsJoinsAndPlays() throws {
        let base = ProcessInfo.processInfo.environment["FIXTURE_HTTP_BASE"] ?? "http://127.0.0.1:8765"
        let app = XCUIApplication()
        app.launchArguments = ["-autorun", "\(base)/dash/manifest.mpd"]
        app.launch()
        keepScreenshot(app, "1-started")

        let status = app.staticTexts["proof.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 30))
        let finished = NSPredicate(format: "label BEGINSWITH 'Done' OR label BEGINSWITH 'Failed'")
        wait(for: [XCTNSPredicateExpectation(predicate: finished, object: status)], timeout: 300)
        keepScreenshot(app, "2-finished")
        XCTAssertTrue(status.label.hasPrefix("Done: joined, 1 video + 1 audio"), status.label)

        XCTAssertTrue(app.staticTexts["proof.playing"].waitForExistence(timeout: 30), "the joined video never played")
        keepScreenshot(app, "3-playing")
    }

    private func keepScreenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
