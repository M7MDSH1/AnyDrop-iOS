import XCTest

/// AnyDrop the way a person uses it, on the test media CI serves at FIXTURE_HTTP_BASE.
/// Screenshots are kept for the CI artifacts.
final class AppUITests: XCTestCase {
    private let base = ProcessInfo.processInfo.environment["FIXTURE_HTTP_BASE"] ?? "http://127.0.0.1:8765"

    override func setUp() {
        continueAfterFailure = false
    }

    /// A link from another app (anydrop://add?url=…, what AnyDrop in the share sheet sends), in Arabic.
    func testArabicAndALinkFromAnotherApp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_SA"]
        app.launch()
        let library = app.tabBars.buttons["المكتبة"]
        XCTAssertTrue(library.waitForExistence(timeout: 30), "AnyDrop isn't in Arabic")
        keepScreenshot(app, "ar-1-deck")

        let link = "\(base)/page.html".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        app.open(URL(string: "anydrop://add?url=\(link)")!)
        waitForChoices(app)
        keepScreenshot(app, "ar-2-choices")
        app.buttons["choice.0"].tap()

        library.tap()
        XCTAssertTrue(libraryItem(app, "AnyDrop test page").waitForExistence(timeout: 120), "never reached the library")
        keepScreenshot(app, "ar-3-library")
    }

    /// Type a link, pick 240p: it downloads and joins, lands in the library, plays, and goes to Photos.
    func testDownloadPlayAndSaveToPhotos() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/dash/manifest.mpd")
        waitForChoices(app)
        keepScreenshot(app, "1-choices")
        app.buttons["choice.1"].tap()

        app.tabBars.buttons["Library"].tap()
        let item = libraryItem(app, "manifest")
        XCTAssertTrue(item.waitForExistence(timeout: 120), "never reached the library")
        keepScreenshot(app, "2-library")

        item.tap()
        let title = app.descendants(matching: .any)["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the player didn't open")
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 30), .completed, "it never played")
        keepScreenshot(app, "3-playing")
        app.buttons["Done"].tap()

        let row = app.cells.containing(NSPredicate(format: "label BEGINSWITH 'manifest'")).firstMatch
        row.buttons["library.more"].tap()
        app.buttons["Save to Photos"].tap()
        // iOS's own question, in case CI couldn't allow it beforehand.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 30), "not saved to Photos")
        keepScreenshot(app, "4-saved-to-photos")
    }

    /// A slow download shows how far it has got, and Cancel stops it.
    func testProgressAndCancel() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/slow/progressive.mp4")
        waitForChoices(app)
        app.buttons["choice.0"].tap()

        let bar = app.progressIndicators.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 30), "no progress shown")
        keepScreenshot(app, "5-downloading")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 20), "the download didn't stop")
        keepScreenshot(app, "6-cancelled")
    }

    private func type(_ app: XCUIApplication, _ link: String) {
        let field = app.textFields["deck.link"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        field.typeText(link + "\n")
    }

    private func waitForChoices(_ app: XCUIApplication) {
        let error = app.staticTexts["deck.error"]
        XCTAssertTrue(app.buttons["choice.0"].waitForExistence(timeout: 60), error.exists ? error.label : "no choices")
    }

    private func libraryItem(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'library.item' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func keepScreenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
