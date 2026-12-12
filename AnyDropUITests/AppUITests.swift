import XCTest
import UIKit

/// AnyDrop the way a person uses it, on the test media CI serves at FIXTURE_HTTP_BASE.
/// Screenshots are kept for the CI artifacts.
final class AppUITests: XCTestCase {
    private let base = ProcessInfo.processInfo.environment["FIXTURE_HTTP_BASE"] ?? "http://127.0.0.1:8765"

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testLandscapeKeepsDeckResultsAndBrowserAddress() {
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "1"]
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait }

        let link = "\(base)/dash/manifest.mpd"
        type(app, link)
        waitForChoices(app)
        let choice = app.buttons["choice.1"]
        choice.tap()
        keepScreenshot(app, "portrait-deck")
        let orientations: [UIDeviceOrientation] = [.landscapeLeft, .landscapeRight, .portrait]
        for orientation in orientations {
            rotate(app, to: orientation)
            XCTAssertEqual(app.textFields["deck.link"].value as? String, link)
            XCTAssertTrue(choice.isSelected)
            if orientation != .portrait { keepScreenshot(app, "deck-\(orientation.rawValue)") }
        }

        app.tabBars.buttons["Browser"].tap()
        let address = app.textFields["browse.address"]
        address.tap()
        if app.buttons["Clear"].exists { app.buttons["Clear"].tap() }
        address.typeText("example.org/draft")
        rotate(app, to: .landscapeRight)
        XCTAssertEqual(address.value as? String, "example.org/draft")
    }

    func testPhotoDestinations() {
        let app = XCUIApplication()
        for destination in ["anyDrop", "both", "photos"] {
            app.launchArguments = ["-downloadDestination", destination]
            app.launch()
            let name = "photo-\(destination.lowercased())-\(UUID().uuidString.lowercased())"
            type(app, "\(base)/photos-test/\(name).mp4")
            waitForChoices(app)
            download(app, choice: 0)

            let completed = app.descendants(matching: .any)["deck.download.\(name)"]
            XCTAssertTrue(completed.waitForExistence(timeout: 90))
            if destination == "anyDrop" {
                XCTAssertTrue(completed.buttons["Save to Photos"].isHittable)
            } else {
                XCTAssertTrue(completed.staticTexts["Saved to Photos"].waitForExistence(timeout: 30))
                keepScreenshot(app, "photos-\(destination)")
            }

            app.tabBars.buttons["Library"].tap()
            let item = libraryItem(app, name)
            if destination == "photos" {
                XCTAssertFalse(item.exists, "the Photos-only export kept its internal video")
            } else {
                XCTAssertTrue(item.waitForExistence(timeout: 10), "the local video is missing")
            }
            app.terminate()
        }
    }

    func testDeniedPhotosKeepsVideoForFilesExport() throws {
        guard ProcessInfo.processInfo.environment["AUDIT_DENIED_PHOTOS"] == "1" else {
            throw XCTSkip("Requires the simulator's add-only Photos permission to be denied")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-downloadDestination", "photos", "-AppleLanguages", "(en)"]
        app.launch()
        let name = "audit-files-\(UUID().uuidString.lowercased())"
        type(app, "\(base)/photos-test/\(name).mp4")
        waitForChoices(app)
        download(app, choice: 0)
        let receipt = app.descendants(matching: .any)["deck.download.\(name)"]
        XCTAssertTrue(receipt.staticTexts["Photo Library permission required"].waitForExistence(timeout: 90))

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, name).waitForExistence(timeout: 20))
        app.buttons["library.more.\(name)"].tap()
        app.buttons["Save to Files"].tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        let localBar = app.navigationBars["On My iPhone"].firstMatch
        let localLocation = app.cells.containing(.staticText, identifier: "On My iPhone").firstMatch

        // The system may open the picker inside AnyDrop's own folder. Move to the local provider.
        for _ in 0..<3 where !localBar.exists {
            if localLocation.exists && localLocation.isHittable {
                localLocation.tap()
            } else {
                let pickerBar = app.navigationBars.containing(.button, identifier: "Save").firstMatch
                let back = pickerBar.buttons.firstMatch
                if back.exists && back.isHittable && back.label != "Save" {
                    back.tap()
                } else {
                    let window = app.windows.firstMatch
                    XCTAssertTrue(window.exists && !save.frame.isEmpty)
                    window.coordinate(withNormalizedOffset: .zero).withOffset(
                        CGVector(dx: window.frame.width * 0.095, dy: save.frame.midY - window.frame.minY)
                    ).tap()
                }
            }
            _ = localBar.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(localBar.exists, "the picker did not leave AnyDrop's folder")
        if !save.isEnabled {
            let options = localBar.buttons["More"].firstMatch
            if options.exists && options.isHittable {
                options.tap()
            } else {
                let window = app.windows.firstMatch
                window.coordinate(withNormalizedOffset: .zero).withOffset(
                    CGVector(dx: save.frame.minX - window.frame.minX - 32, dy: save.frame.midY - window.frame.minY)
                ).tap()
            }
            app.buttons["New Folder"].tap()
            let nameField = app.alerts.textFields.firstMatch
            XCTAssertTrue(nameField.waitForExistence(timeout: 10))
            nameField.typeText("AnyDrop Audit Exports")
            app.alerts.buttons["Done"].tap()
            let folder = app.staticTexts["AnyDrop Audit Exports"].firstMatch
            if !app.navigationBars["AnyDrop Audit Exports"].exists && folder.waitForExistence(timeout: 10) {
                folder.tap()
            }
            XCTAssertTrue(app.navigationBars["AnyDrop Audit Exports"].exists)
        }
        XCTAssertTrue(save.isEnabled)
        keepScreenshot(app, "files-export-destination")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 20))
        XCTAssertTrue(libraryItem(app, name).exists)
    }

    func testDirectSubtitleFromDeckReachesLibrary() throws {
        guard let https = ProcessInfo.processInfo.environment["FIXTURE_HTTPS_BASE"] else {
            throw XCTSkip("FIXTURE_HTTPS_BASE is unset")
        }
        let app = XCUIApplication()
        app.launch()
        type(app, "\(https)/background.srt")
        waitForChoices(app)
        download(app, choice: 0)
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, "background").waitForExistence(timeout: 90))
        app.tabBars.buttons["Audio"].tap()
        XCTAssertFalse(app.staticTexts["background"].exists)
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
        defer { XCUIDevice.shared.orientation = .portrait }
        rotate(app, to: .landscapeLeft)
        XCTAssertTrue(libraryItem(app, "AnyDrop test page").isHittable)
        keepScreenshot(app, "ar-4-library-landscape")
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
        app.buttons["audio.player.more"].tap()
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

    /// Add to start page, a new tab with the site on its start page, Remove, History, Close all tabs.
    func testBrowserTabsHistoryAndSites() throws {
        let app = XCUIApplication()
        app.launch()
        browse(app, to: "\(base)/browser.html")
        XCTAssertTrue(app.webViews.staticTexts["AnyDrop browser page"].waitForExistence(timeout: 60), "the page didn't open")

        app.buttons["browse.more"].tap()
        app.buttons["Add to start page"].tap()
        let name = app.textFields["site.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "no site form")
        XCTAssertEqual(name.value as? String, "AnyDrop browser page")
        app.buttons["site.save"].tap()
        XCTAssertTrue(app.staticTexts["Added to the start page"].waitForExistence(timeout: 5), "not added")

        let tabs = app.buttons["browse.tabs"]
        XCTAssertEqual(tabs.label, "Tabs: 1")
        tabs.tap()
        XCTAssertTrue(app.buttons["tabs.new"].waitForExistence(timeout: 10), "no tab list")
        keepScreenshot(app, "23-browser-tabs")
        app.buttons["tabs.new"].tap()
        let site = app.buttons.matching(
            NSPredicate(format: "identifier == 'browse.site' AND label == 'AnyDrop browser page'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 10), "the site isn't on the new tab's start page")
        XCTAssertEqual(tabs.label, "Tabs: 2")
        keepScreenshot(app, "24-browser-start-page")

        site.press(forDuration: 1.2)
        app.buttons["Remove"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(site.waitForNonExistence(timeout: 10), "the site is still on the start page")

        app.buttons["browse.more"].tap()
        app.buttons["History"].tap()
        let visit = app.buttons.matching(
            NSPredicate(format: "identifier == 'history.visit' AND label BEGINSWITH 'AnyDrop browser page'")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 10), "the page isn't in the history")
        keepScreenshot(app, "25-browser-history")
        visit.tap()
        XCTAssertTrue(app.webViews.staticTexts["AnyDrop browser page"].waitForExistence(timeout: 60),
                      "the history didn't open the page")

        tabs.tap()
        app.buttons["tabs.more"].tap()
        app.buttons["Close all tabs"].tap()
        app.alerts.buttons["Close all tabs"].tap()
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Tabs: 1'"), object: tabs)
        XCTAssertEqual(XCTWaiter.wait(for: [one], timeout: 10), .completed, tabs.label)
        XCTAssertTrue(app.buttons["browse.site"].firstMatch.waitForExistence(timeout: 10), "the last tab isn't on the start page")
    }

    /// A page in another language than the phone's is offered a translation; Block ads here lets one site's ads in.
    func testBrowserTranslateOfferAndAdsHere() throws {
        let app = XCUIApplication()
        app.launch()
        browse(app, to: "\(base)/arabic.html")
        XCTAssertTrue(app.staticTexts["Translate this page?"].waitForExistence(timeout: 60), "no translation offered")
        keepScreenshot(app, "26-browser-translate")

        browse(app, to: "\(base)/browser.html")
        let blocked = app.webViews.staticTexts["Other site loaded, ad server stopped, own ad server stopped"]
        XCTAssertTrue(blocked.waitForExistence(timeout: 60), "ads aren't blocked")
        app.buttons["browse.more"].tap()
        app.buttons["Block ads here"].tap()
        let allowed = app.webViews.staticTexts["Other site loaded, ad server loaded, own ad server loaded"]
        XCTAssertTrue(allowed.waitForExistence(timeout: 60), "ads are still blocked on this site")
        app.buttons["browse.more"].tap()
        app.buttons["Block ads here"].tap()
        XCTAssertTrue(blocked.waitForExistence(timeout: 60), "ads aren't blocked again")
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

    /// Edit video turns and crops a video into a new one; Compress says when a video is small already.
    func testEditAndCompressAVideo() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/edit.html")
        waitForChoices(app)
        download(app, choice: 0)
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, "AnyDrop edit page").waitForExistence(timeout: 120), "never reached the library")

        let more = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.more.AnyDrop edit page'")).firstMatch
        more.tap()
        app.buttons["Edit video"].tap()
        let save = app.buttons["edit.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 15), "the editor didn't open")
        app.buttons["Turn"].tap()
        app.buttons["Square"].tap()
        keepScreenshot(app, "19-edit")
        save.tap()
        let copy = app.buttons.matching(NSPredicate(format: "identifier == 'library.item' AND label CONTAINS '(edit)'")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 120), "the edited copy isn't in the library")

        more.tap()
        app.buttons["Compress"].tap()
        XCTAssertTrue(app.staticTexts["This video is already under 10 MB."].waitForExistence(timeout: 15), "Compress didn't open")
        keepScreenshot(app, "20-compress")
        app.buttons["Cancel"].tap()
    }

    /// The same video again asks first: Download anyway adds a copy, Replace swaps the oldest one.
    func testDownloadingAVideoAgainAsksFirst() throws {
        let app = XCUIApplication()
        app.launch()
        let link = "\(base)/again.html"
        let copies = app.buttons.matching(
            NSPredicate(format: "identifier == 'library.item' AND label BEGINSWITH 'AnyDrop again page'"))
        let asking = app.alerts["Already downloaded"]

        type(app, link)
        waitForChoices(app)
        download(app, choice: 0)
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(copies.firstMatch.waitForExistence(timeout: 120), "never reached the library")

        app.tabBars.buttons["Deck"].tap()
        type(app, link)
        waitForChoices(app)
        download(app, choice: 0)
        XCTAssertTrue(asking.waitForExistence(timeout: 10), "it didn't ask")
        keepScreenshot(app, "16-already-downloaded")
        asking.buttons["Download anyway"].tap()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(wait(for: copies, count: 2, timeout: 120), "no second copy")

        app.tabBars.buttons["Deck"].tap()
        type(app, link)
        waitForChoices(app)
        download(app, choice: 0)
        XCTAssertTrue(asking.waitForExistence(timeout: 10), "it didn't ask again")
        XCTAssertTrue(asking.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 times'")).firstMatch.exists,
                      "it didn't count the copies")
        asking.buttons["Replace"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForNonExistence(timeout: 120), "the download didn't finish")
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(wait(for: copies, count: 2, timeout: 10), "Replace didn't swap the oldest copy: \(copies.count)")
    }

    /// A slow download shows how far it has got; Pause keeps it, also when AnyDrop is closed; Resume finishes it.
    func testPauseAndResume() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/slow/progressive.mp4")
        waitForChoices(app)
        download(app, choice: 0)

        let bar = app.progressIndicators.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 30), "no progress shown")
        defer { XCUIDevice.shared.orientation = .portrait }
        rotate(app, to: .landscapeRight)
        XCTAssertTrue(bar.exists)
        keepScreenshot(app, "5-downloading")
        app.buttons["Pause"].tap()
        let resume = app.buttons["Resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 20), "it didn't pause")
        keepScreenshot(app, "6-paused")
        rotate(app, to: .portrait)

        app.terminate()
        app.launch()
        XCTAssertTrue(resume.waitForExistence(timeout: 30), "the paused download was gone after AnyDrop was closed")
        resume.tap()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, "progressive").waitForExistence(timeout: 120), "it never finished")
    }

    /// A page with two videos lists both, picked already; Download gets them both.
    func testPickVideosFromAPost() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/two.html")
        let error = app.staticTexts["deck.error"]
        XCTAssertTrue(app.buttons["entry.2"].waitForExistence(timeout: 60), error.exists ? error.label : "no list")
        keepScreenshot(app, "15-post-videos")
        app.buttons["deck.download"].tap()
        app.tabBars.buttons["Library"].tap()
        let both = app.buttons.matching(
            NSPredicate(format: "identifier == 'library.item' AND label BEGINSWITH 'AnyDrop two videos'"))
        XCTAssertTrue(wait(for: both, count: 2, timeout: 120), "not both in the library")
    }

    /// A song goes into a new playlist from its ⋯ menu; the playlist plays, and goes without its songs.
    func testPlaylists() throws {
        let app = XCUIApplication()
        app.launch()
        type(app, "\(base)/dash/song.mpd")
        waitForChoices(app)
        download(app, choice: 2)
        app.tabBars.buttons["Audio"].tap()
        let song = app.buttons.matching(NSPredicate(format: "identifier == 'audio.song' AND label BEGINSWITH 'song'")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 120), "the song never reached Audio")

        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'audio.more.song'")).firstMatch.tap()
        app.buttons["Add to playlist"].tap()
        app.buttons["New playlist"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "no name field")
        name.tap()
        name.typeText("Road trip")
        app.alerts.buttons["Create"].tap()

        app.buttons["Playlists"].tap()
        let playlist = app.buttons.matching(
            NSPredicate(format: "identifier == 'audio.playlist' AND label BEGINSWITH 'Road trip'")).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 10), "no playlist")
        playlist.tap()
        XCTAssertTrue(app.staticTexts["audio.playlist.name"].waitForExistence(timeout: 10), "the playlist didn't open")
        XCTAssertTrue(song.waitForExistence(timeout: 10), "the song isn't in the playlist")
        app.buttons["Play all"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["audio.now"].waitForExistence(timeout: 10), "nothing playing")
        keepScreenshot(app, "18-playlist")

        app.buttons["audio.playlists.back"].tap()
        XCTAssertTrue(playlist.waitForExistence(timeout: 10), "not back at the playlists")
        playlist.swipeLeft()
        app.buttons["Delete playlist"].tap()
        app.alerts.buttons["Delete playlist"].tap()
        XCTAssertTrue(playlist.waitForNonExistence(timeout: 10), "the playlist is still there")
        app.buttons["Songs"].tap()
        XCTAssertTrue(song.waitForExistence(timeout: 10), "deleting the playlist deleted its song")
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
        // Updates and About are at the bottom, under the tab bar until scrolled to.
        let version = app.descendants(matching: .any)["settings.version"]
        for _ in 0..<3 where !(version.exists && version.isHittable) { app.swipeUp() }
        XCTAssertTrue(version.waitForExistence(timeout: 10), "no version")
        XCTAssertTrue(version.label.hasPrefix("AnyDrop v0."), version.label)
        keepScreenshot(app, "14-about")

        // GitHub answers, or says it couldn't be reached: either way the check ends.
        app.buttons["Check for updates"].tap()
        let status = app.descendants(matching: .any)["settings.update"]
        let checked = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label BEGINSWITH 'You have the latest' OR label BEGINSWITH 'Version ' OR label BEGINSWITH 'Couldn'"),
            object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [checked], timeout: 30), .completed, status.label)
        keepScreenshot(app, "15-updates")
    }

    /// Signed in to a site in the Browser, its members-only videos download; Settings signs out of it.
    func testSignInThenDownloadAMembersOnlyVideo() throws {
        let app = XCUIApplication()
        app.launch()
        browse(app, to: "\(base)/login")
        XCTAssertTrue(app.webViews.staticTexts["Signed in"].waitForExistence(timeout: 60), "the sign-in page didn't open")

        app.tabBars.buttons["Deck"].tap()
        type(app, "\(base)/private/members.html")
        waitForChoices(app)
        download(app, choice: 0)
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, "AnyDrop members page").waitForExistence(timeout: 120), "never reached the library")

        app.tabBars.buttons["Settings"].tap()
        app.buttons["Signed-in sites"].tap()
        // A to Z, so the test server's 127.0.0.1 comes first. WebKit's cookie store takes many seconds to
        // answer in CI.
        let signOut = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'signin.out.'"))
        XCTAssertTrue(signOut.firstMatch.waitForExistence(timeout: 60), "no signed-in sites")
        keepScreenshot(app, "17-signed-in-sites")
        let sites = signOut.count
        signOut.firstMatch.tap()
        app.alerts.buttons["Sign out"].tap()
        XCTAssertTrue(wait(for: signOut, count: sites - 1, timeout: 90), "still signed in")

        app.tabBars.buttons["Deck"].tap()
        type(app, "\(base)/private/members.html")
        XCTAssertTrue(app.staticTexts["deck.error"].waitForExistence(timeout: 60), "the video still downloads")
    }

    /// Settings › Media on: a video's other voice is picked on the Deck, its subtitles show in the player,
    /// and Listen goes on with its sound in Audio.
    func testSubtitlesAndVoices() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-audioLanguages", "YES", "-subtitles", "YES"]
        app.launch()
        type(app, "\(base)/dash/voices.mpd")
        waitForChoices(app)
        let voice = app.buttons["deck.voice"]
        XCTAssertTrue(voice.waitForExistence(timeout: 10), "no Voice picker")
        voice.tap()
        app.buttons["Arabic"].tap()
        keepScreenshot(app, "21-voice")
        download(app, choice: 1)
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(libraryItem(app, "voices").waitForExistence(timeout: 120), "never reached the library")

        app.tabBars.buttons["Deck"].tap()
        type(app, "\(base)/subs.html")
        waitForChoices(app)
        let subtitles = app.buttons["deck.subtitles"]
        XCTAssertTrue(subtitles.waitForExistence(timeout: 10), "no Subtitles picker")
        subtitles.tap()
        app.buttons["English"].tap()
        download(app, choice: 0)
        app.tabBars.buttons["Library"].tap()
        let video = libraryItem(app, "AnyDrop subtitles page")
        XCTAssertTrue(video.waitForExistence(timeout: 120), "never reached the library")
        video.tap()
        let line = app.staticTexts.matching(
            NSPredicate(format: "identifier == 'player.subtitle' AND label == 'Second line & more'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 30), "no subtitles in the player")
        keepScreenshot(app, "22-subtitles")

        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["player.fullScreen"].tap()
        let exitFullScreen = app.buttons["player.exitFullScreen"]
        XCTAssertTrue(exitFullScreen.waitForExistence(timeout: 10))
        rotate(app, to: .landscapeLeft)
        XCTAssertTrue(line.exists)
        XCTAssertTrue(exitFullScreen.isHittable)
        keepScreenshot(app, "fullscreen-landscape-subtitles")
        exitFullScreen.tap()
        XCTAssertTrue(app.buttons["player.fullScreen"].waitForExistence(timeout: 10))
        XCTAssertTrue(line.exists)
        rotate(app, to: .portrait)

        app.buttons["Listen (sound only)"].tap()
        app.tabBars.buttons["Audio"].tap()
        let now = app.descendants(matching: .any)["audio.now"]
        XCTAssertTrue(now.waitForExistence(timeout: 10), "Listen didn't go on in Audio")
        XCTAssertTrue(now.label.hasPrefix("AnyDrop subtitles page"), now.label)
    }

    private func rotate(_ app: XCUIApplication, to orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let shape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return !frame.isEmpty && (orientation.isLandscape ? frame.width > frame.height : frame.height > frame.width)
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [shape], timeout: 10), .completed, "interface did not rotate to \(orientation)")
    }

    /// Waits until [query] finds [count] elements.
    private func wait(for query: XCUIElementQuery, count: Int, timeout: TimeInterval) -> Bool {
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == \(count)"), object: query)
        return XCTWaiter.wait(for: [counted], timeout: timeout) == .completed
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
        // The tab kept from the last launch shows its address: clear it first.
        let clear = app.buttons["Clear"]
        if clear.waitForExistence(timeout: 2) {
            clear.tap()
            address.tap()
        }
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
        // The screen capture uses display bounds after rotation on the simulator.
        let screenshot = XCUIDevice.shared.orientation.isLandscape ? XCUIScreen.main.screenshot() : app.screenshot()
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
