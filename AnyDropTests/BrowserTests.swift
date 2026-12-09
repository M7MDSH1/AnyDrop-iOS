import WebKit
import XCTest
@testable import AnyDrop

final class BrowserTests: XCTestCase {
    /// The Android app's rules: a link anywhere in the text, a local address, a host name, else a search.
    func testWhatTheAddressBarOpens() {
        func opens(_ text: String) -> String? { WebAddress.url(for: text)?.absoluteString }
        XCTAssertEqual(opens(" example.com/video "), "https://example.com/video")
        XCTAssertEqual(opens("127.0.0.1:8765/page.html"), "http://127.0.0.1:8765/page.html")
        XCTAssertEqual(opens("watch https://example.com/v?id=1 now"), "https://example.com/v?id=1")
        XCTAssertEqual(opens("c++ & more"), "https://www.google.com/search?q=c%2B%2B%20%26%20more")
        XCTAssertEqual(opens("قطط"), "https://www.google.com/search?q=%D9%82%D8%B7%D8%B7")
        XCTAssertNil(opens("   "))
    }

    /// The Android app's history rules: newest first, no repeats, a page renaming itself keeps its place.
    func testHistoryRules() {
        let start = Date(timeIntervalSince1970: 0)
        var list = History.record([], url: "https://a.com/", title: "A", at: start)
        XCTAssertEqual(list.map(\.url), ["https://a.com/"])
        XCTAssertEqual(History.record(list, url: "about:blank", title: "", at: start), list)
        list = History.record(list, url: "https://a.com", title: "A page", at: start.addingTimeInterval(5))
        XCTAssertEqual(list, [Visit(url: "https://a.com/", title: "A page", at: start)])
        list = History.record(list, url: "https://b.com/x", title: "b.com/x", at: start)
        XCTAssertEqual(list.first?.title, "", "an address isn't a title")
        list = History.record(list, url: "https://a.com/", title: "", at: start.addingTimeInterval(9))
        XCTAssertEqual(list.map(\.url), ["https://a.com/", "https://b.com/x"])
        XCTAssertEqual(list.first?.title, "A page")
        XCTAssertEqual(History.search(list, "PAGE").map(\.url), ["https://a.com/"])
        XCTAssertEqual(History.search(list, "b.com").map(\.url), ["https://b.com/x"])
        XCTAssertEqual(History.search(list, " ").count, 2)
        let many = (0..<310).reduce([Visit]()) { History.record($0, url: "https://s.com/\($1)", title: "", at: start) }
        XCTAssertEqual(many.count, History.most)
        XCTAssertEqual(many.first?.url, "https://s.com/309")
    }

    /// What the Browser keeps per site, and the start page's sites.
    func testSitesAndSiteKeys() {
        XCTAssertEqual(Sites.key(of: URL(string: "https://www.YouTube.com/watch?v=1")), "youtube.com")
        XCTAssertEqual(Sites.key(of: URL(string: "https://m.facebook.com/watch/")), "facebook.com")
        XCTAssertEqual(Sites.key(of: URL(string: "http://127.0.0.1:8765/page.html")), "127.0.0.1")
        XCTAssertEqual(Sites.key(of: nil), "")
        XCTAssertEqual(Sites.address("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(Sites.address(" http://news.example.com/a ")?.absoluteString, "http://news.example.com/a")
        XCTAssertNil(Sites.address("not a site"))
        XCTAssertNil(Sites.address("ftp://example.com"))
        XCTAssertNil(Sites.address("localhost"))
        XCTAssertNil(Sites.address("example."))
        XCTAssertEqual(Sites.defaultName("https://news.example.com/a"), "Example")
        XCTAssertEqual(Sites.suggestedName(title: "TikTok - Make Your Day", url: "https://www.tiktok.com/"), "TikTok")
        XCTAssertEqual(Sites.suggestedName(title: "Watch videos · Vimeo", url: "https://vimeo.com/"), "Vimeo")
        XCTAssertEqual(Sites.suggestedName(title: "AnyDrop browser page", url: "http://127.0.0.1:8765/browser.html"),
                       "AnyDrop browser page")
        XCTAssertEqual(Sites.suggestedName(title: "A very long page title that goes on and on", url: "https://example.com/"),
                       "Example")
        XCTAssertEqual(Sites.defaults.count, 12)
    }

    /// The phone's language as Google's translator names it, and the scripts the Browser runs.
    func testTranslateLanguages() {
        XCTAssertEqual(Translate.language(of: "ar-SA"), "ar")
        XCTAssertEqual(Translate.language(of: "en"), "en")
        XCTAssertEqual(Translate.language(of: "zh-Hans-CN"), "zh-CN")
        XCTAssertEqual(Translate.language(of: "zh-Hant-TW"), "zh-TW")
        XCTAssertEqual(Translate.language(of: "zh-HK"), "zh-TW")
        XCTAssertEqual(Translate.language(of: "he-IL"), "iw")
        XCTAssertEqual(Translate.language(of: "fil"), "tl")
        XCTAssertEqual(Translate.language(of: "nb-NO"), "no")
        XCTAssertTrue(Translate.foreign(["ar-SA", "en"]).hasPrefix("['ar-SA','en'].every("))
        XCTAssertTrue(Translate.script(to: "ar").contains("googtrans=/auto/ar;"))
    }

    /// The update check: GitHub's newest release that isn't a draft, compared the Android app's way.
    func testNewerVersions() throws {
        XCTAssertTrue(Releases.isNewer("0.4.0", than: "0.3.0"))
        XCTAssertTrue(Releases.isNewer("v0.10", than: "0.9.1"))
        XCTAssertTrue(Releases.isNewer("1.0", than: "0.99"))
        XCTAssertFalse(Releases.isNewer("0.3.0", than: "0.3.0"))
        XCTAssertFalse(Releases.isNewer("0.3", than: "0.3.0"))
        XCTAssertFalse(Releases.isNewer("0.4.0-beta", than: "0.4.0"))
        XCTAssertFalse(Releases.isNewer("0.2.9", than: "0.3.0"))
        let list = Data(#"""
            [{"tag_name": "v0.5.0", "html_url": "https://github.com/M7MDSH1/AnyDrop-iOS/releases/tag/v0.5.0", "draft": true},
             {"tag_name": "v0.4.0", "html_url": "https://github.com/M7MDSH1/AnyDrop-iOS/releases/tag/v0.4.0", "draft": false,
              "prerelease": true}]
            """#.utf8)
        let release = try XCTUnwrap(Releases.release(from: list))
        XCTAssertEqual(release.version, "0.4.0")
        XCTAssertEqual(release.page.absoluteString, "https://github.com/M7MDSH1/AnyDrop-iOS/releases/tag/v0.4.0")
        XCTAssertNil(try Releases.release(from: Data("[]".utf8)))
    }

    /// WebKit turns down the whole list over one rule it can't read.
    @MainActor func testAdRulesCompile() async throws {
        let rules = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AnyDropAdsTest", encodedContentRuleList: AdBlock.rules)
        XCTAssertNotNil(rules)
    }
}
