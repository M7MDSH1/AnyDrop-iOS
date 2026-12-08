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

    /// WebKit turns down the whole list over one rule it can't read.
    @MainActor func testAdRulesCompile() async throws {
        let rules = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AnyDropAdsTest", encodedContentRuleList: AdBlock.rules)
        XCTAssertNotNil(rules)
    }
}
