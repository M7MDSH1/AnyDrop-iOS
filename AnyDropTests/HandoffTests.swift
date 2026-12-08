import XCTest
@testable import AnyDrop

final class HandoffTests: XCTestCase {
    /// AnyDrop in the share sheet hands links over as anydrop://add?url=…: a link's own ?, &, =, # and
    /// non-Latin letters must arrive unchanged.
    func testLinkArrivesUnchanged() throws {
        let link = "https://example.com/watch?v=a1&t=2s#start+more/مرحبا"
        let url = try XCTUnwrap(Handoff.url(for: link))
        XCTAssertEqual(url.scheme, "anydrop")
        XCTAssertEqual(Handoff.link(from: url), link)
    }

    func testOtherLinksAreIgnored() throws {
        XCTAssertNil(Handoff.link(from: try XCTUnwrap(URL(string: "https://example.com/?url=x"))))
    }
}
