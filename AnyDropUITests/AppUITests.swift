import XCTest

/// AnyDrop the way a person uses it, on the test media CI serves at FIXTURE_HTTP_BASE.
/// Screenshots are kept for the CI artifacts.
final class AppUITests: XCTestCase {
    private let base = ProcessInfo.processInfo.environment["FIXTURE_HTTP_BASE"] ?? "http://127.0.0.1:8765"

    override func setUp() {
        continueAfterFailure = false
    }

    /// A link from another app or a Shortcut (anydrop://add?url=…), in Arabic.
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
        download(app, choice: 0)

        library.tap()
        XCTAssertTrue(libraryItem(app, "AnyDrop test page").waitForExistence(timeout: 120), "never reached the library")
        keepScreenshot(app, "ar-3-library")
    }

    /// "Sound only" lands in the library, is renamed there, and plays in the Audio tab.
    func testAudioFromASoundOnlyDownload() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/dash/manifest.mpd")
        waitForChoices(app)
        // The test video's choices: 360p, 240p, Sound only.
        download(app, choice: 2)

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, "manifest").waitForExistence(timeout: 120), "never reached the library")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.more.manifest'")).firstMatch.tap()
        app.buttons["Rename"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "no name field")
        name.tap()
        // Wherever the tap leaves the cursor, the name then starts with the new text.
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "Test song")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(libraryItem(app, "Test song").waitForExistence(timeout: 10), "not renamed")
        keepScreenshot(app, "11-renamed")

        app.tabBars.buttons["Audio"].tap()
        let song = app.buttons.matching(
            NSPredicate(format: "identifier == 'audio.song' AND label BEGINSWITH 'Test song'")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 10), "not in Audio")
        song.tap()
        let now = app.descendants(matching: .any)["audio.now"]
        XCTAssertTrue(now.waitForExistence(timeout: 10), "nothing playing")
        // The test sound lasts 5 seconds, less than XCTest takes to look twice: Repeat one keeps it playing.
        app.buttons["More"].tap()
        let one = app.buttons["Repeat one"]
        // A Picker in a Menu shows its options in place or in a submenu.
        if !one.waitForExistence(timeout: 3) { app.buttons["Repeat"].tap() }
        keepScreenshot(app, "12-audio-menu")
        one.tap()
        if app.buttons["Play"].exists { app.buttons["Play"].tap() }
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: now)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 20), .completed, "it never played")
        keepScreenshot(app, "12-audio")
    }

    /// The Browser opens a page and hands it to the quality picker; the download lands in the library.
    func testBrowseAndDownload() throws {
        let app = XCUIApplication()
        app.launch()
        browse(app, to: "\(base)/browser.html", startShot: "7-browser-start")
        // The first page of a fresh simulator waits for WebKit to start.
        let page = app.webViews.staticTexts.matching(
            NSPredicate(format: "label == 'AnyDrop browser page' OR label BEGINSWITH 'Other site'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 60), "the page didn't open")
        keepScreenshot(app, "8-browser-page")

        app.buttons["browse.download"].tap()
        waitForChoices(app)
        keepScreenshot(app, "9-browser-choices")
        download(app, choice: 0)

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, "AnyDrop browser page").waitForExistence(timeout: 120), "never reached the library")
    }

    /// CI points three names at the test server, so only the ad blocker can stop the two ad servers.
    func testBrowserBlocksAds() throws {
        let app = XCUIApplication()
        app.launch()
        browse(app, to: "\(base)/browser.html")
        let result = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Other site'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "the page never finished its check")
        keepScreenshot(app, "10-browser-ads")
        XCTAssertEqual(result.label, "Other site loaded, ad server stopped, own ad server stopped")
    }

    /// Type a link, pick 240p: it downloads and joins, lands in the library, plays, and goes to Photos.
    func testDownloadPlayAndSaveToPhotos() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/dash/manifest.mpd")
        waitForChoices(app)
        keepScreenshot(app, "1-choices")
        download(app, choice: 1)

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

        let more = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.more.manifest'")).firstMatch
        more.tap()
        app.buttons["Info"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Length"].waitForExistence(timeout: 10), "no Info")
        keepScreenshot(app, "4-info")
        app.buttons["Done"].tap()

        more.tap()
        app.buttons["Save to Photos"].tap()
        // CI allows Photos beforehand (simctl privacy grant), and the notice only stays 3 seconds.
        XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 30), "not saved to Photos")
        keepScreenshot(app, "4-saved-to-photos")

        // Last: the sound comes first in the library after this, under the same name.
        more.tap()
        app.buttons["Save sound"].tap()
        XCTAssertTrue(app.staticTexts["Sound saved. It's in Audio."].waitForExistence(timeout: 30), "sound not saved")

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("zzz")
        XCTAssertTrue(app.staticTexts["Nothing matches “zzz”"].waitForExistence(timeout: 10), "search didn't filter")
    }

    /// A slow download shows how far it has got, and Cancel stops it.
    func testProgressAndCancel() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/slow/progressive.mp4")
        waitForChoices(app)
        download(app, choice: 0)

        let bar = app.progressIndicators.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 30), "no progress shown")
        keepScreenshot(app, "5-downloading")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 20), "the download didn't stop")
        keepScreenshot(app, "6-cancelled")
    }

    /// Settings has the Android app's options and says which version this is.
    func testSettings() throws {
        let app = XCUIApplication()
        app.launch()
        let tab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30))
        tab.tap()
        XCTAssertTrue(app.switches["Block ads"].waitForExistence(timeout: 10), "no Block ads switch")
        keepScreenshot(app, "13-settings")
        // About is at the bottom, under the tab bar until scrolled to.
        app.swipeUp()
        let version = app.descendants(matching: .any)["settings.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 10), "no version")
        XCTAssertTrue(version.label.hasPrefix("AnyDrop v0."), version.label)
        keepScreenshot(app, "14-about")
    }

    private func type(_ app: XCUIApplication, _ link: String) {
        let field = app.textFields["deck.link"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        field.typeText(link + "\n")
    }

    /// Opens the Browser tab and goes to a page from the address bar.
    private func browse(_ app: XCUIApplication, to link: String, startShot: String? = nil) {
        let tab = app.tabBars.buttons["Browser"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30))
        tab.tap()
        let address = app.textFields["browse.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        if let startShot { keepScreenshot(app, startShot) }
        address.tap()
        address.typeText(link + "\n")
    }

    /// Picks a quality (the first one is picked already) and taps Download.
    private func download(_ app: XCUIApplication, choice: Int) {
        app.buttons["choice.\(choice)"].tap()
        app.buttons["deck.download"].tap()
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
