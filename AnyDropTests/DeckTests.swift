import XCTest
@testable import AnyDrop

final class DeckTests: XCTestCase {
    /// The Android app's rule (its PlaylistsTest): names search YouTube; links, addresses and host names are looked up.
    func testNamesSearchYouTube() {
        for words in ["  big buck bunny ", "عمرو دياب", "Mr. Brightside", "despacito", "Batman: The Dark Knight trailer"] {
            XCTAssertTrue(Store.isSearch(words), words)
        }
        for link in ["look at this https://youtu.be/x", "content://media/1", "www.example.org", "youtube.com/watch?v=x",
                     "magnet:?xt=urn:btih:x", "v1.2", "   "] {
            XCTAssertFalse(Store.isSearch(link), link)
        }
    }

    /// A YouTube video's link that names a playlist offers the playlist; other links don't.
    func testAVideoInAPlaylistOffersThePlaylist() {
        func offers(_ link: String) -> Bool { Found(link: link, title: "", thumbnail: nil, choices: []).inPlaylist }
        XCTAssertTrue(offers("https://www.youtube.com/watch?v=abc&list=PL123"))
        XCTAssertTrue(offers("https://m.youtube.com/watch?list=PL123&v=abc"))
        XCTAssertTrue(offers("https://youtu.be/abc?list=PL123"))
        XCTAssertFalse(offers("https://www.youtube.com/watch?v=abc"))
        XCTAssertFalse(offers("https://www.youtube.com/playlist?list=PL123"))
        XCTAssertFalse(offers("https://example.com/watch?v=abc&list=PL123"))
    }

    /// A list's video lengths read like YouTube's.
    func testVideoLengths() {
        func length(_ seconds: Double?) -> String? {
            Entry(title: "", url: nil, item: 1, duration: seconds, uploader: nil, thumbnail: nil).length
        }
        XCTAssertEqual(length(205), "3:25")
        XCTAssertEqual(length(3723), "1:02:03")
        XCTAssertNil(length(nil))
        XCTAssertNil(length(0))
    }
}
