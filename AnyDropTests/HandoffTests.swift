import Darwin
import XCTest
@testable import AnyDrop

final class HandoffTests: XCTestCase {
    /// Other apps and Shortcuts hand links over as anydrop://add?url=…: a link's own ?, &, =, # and
    /// non-Latin letters must arrive unchanged.
    func testLinkArrivesUnchanged() throws {
        let link = "https://example.com/watch?v=a1&t=2s#start+more/مرحبا"
        let url = try XCTUnwrap(Handoff.url(for: link))
        XCTAssertEqual(url.scheme, "anydrop")
        XCTAssertEqual(Handoff.link(from: url), link)
    }

    /// Saved state that no longer decodes (an older or damaged file) is no state, and saving goes on.
    @MainActor func testUndecodableStateCountsAsNone() throws {
        let file = URL.applicationSupportDirectory.appendingPathComponent("PrivateState/browserSites")
        let kept = try? Data(contentsOf: file)
        defer {
            if let kept { try? kept.write(to: file) } else { try? FileManager.default.removeItem(at: file) }
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not JSON".utf8).write(to: file)
        XCTAssertNil(PrivateState.load([String].self, .browserSites))
        XCTAssertFalse(PrivateState.unreadable.contains(.browserSites))
    }

    func testExternalRouteRequiresOneWebAddress() throws {
        for text in ["anydrop://other?url=https://example.org", "anydrop://add?url=word",
                     "anydrop://add?url=https://example.org&url=https://example.net"] {
            XCTAssertNil(Handoff.link(from: try XCTUnwrap(URL(string: text))))
        }
        XCTAssertNil(WebLink.parse("mailto:reader@example.org"))
    }

    func testDownloadMetadataAndNames() {
        XCTAssertEqual(FileTags.publicPage("https://example.org/watch?v=abc&preview=yes#start"),
                       "https://example.org/watch?v=abc")
        XCTAssertEqual(Downloader.fileName(from: "a\\b"), "a-b")
        XCTAssertLessThanOrEqual(Downloader.fileName(from: String(repeating: "🎬", count: 90)).utf8.count, 220)
    }

    func testLegacyPrivateTagsAreMigratedOnce() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let contents = Data([1, 2, 3])
        try contents.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let legacy = "local note"
        let bytes = Array(legacy.utf8)
        for key in [FileTags.source, FileTags.page] {
            let result = file.withUnsafeFileSystemRepresentation {
                setxattr($0, "com.anydrop." + key, bytes, bytes.count, 0, 0)
            }
            XCTAssertEqual(result, 0)
        }
        FileTags.protectLinks(on: file)
        FileTags.protectLinks(on: file)
        XCTAssertEqual(FileTags.get(FileTags.source, of: file), FileTags.fingerprint(legacy))
        XCTAssertNil(FileTags.get(FileTags.page, of: file))
        XCTAssertEqual(try Data(contentsOf: file), contents)
    }

    func testEngineOutputMustBeARegularChild() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let media = folder.appendingPathComponent("clip.mp4")
        try Data([1]).write(to: media)
        XCTAssertEqual(try Downloader.outputFile(media.path, in: folder), media)
        XCTAssertThrowsError(try Downloader.outputFile(media.path, in: folder.appendingPathComponent("other")))
        XCTAssertThrowsError(try Downloader.outputFile(folder.path, in: folder))
    }

    func testOtherLinksAreIgnored() throws {
        XCTAssertNil(Handoff.link(from: try XCTUnwrap(URL(string: "https://example.com/?url=x"))))
    }
}
