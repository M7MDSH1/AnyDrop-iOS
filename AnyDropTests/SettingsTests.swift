import XCTest
@testable import AnyDrop

final class SettingsTests: XCTestCase {
    /// Settings › Maximum quality picks the first choice: the tallest video that fits, else the smallest.
    func testMaximumQualityPicksTheChoice() {
        let choices = [1080, 720, 360].map { Choice(format: "\($0)", height: $0, audio: nil, size: nil) }
            + [Choice(format: "sound", height: nil, audio: true, size: nil)]
        XCTAssertEqual(Choice.preferred(in: choices, upTo: 0), 0)
        XCTAssertEqual(Choice.preferred(in: choices, upTo: 2160), 0)
        XCTAssertEqual(Choice.preferred(in: choices, upTo: 720), 1)
        XCTAssertEqual(Choice.preferred(in: choices, upTo: 480), 2)
        XCTAssertEqual(Choice.preferred(in: Array(choices[0...1]), upTo: 480), 1)
        XCTAssertEqual(Choice.preferred(in: [choices[3]], upTo: 720), 0)
    }

    /// A typed name can't take a file out of the library's folder.
    func testRenamedFilesStayInTheirFolder() {
        XCTAssertEqual(Downloader.fileName(from: "../../secret"), "-..-secret")
        XCTAssertEqual(Downloader.fileName(from: "  My song: live. "), "My song- live")
        XCTAssertEqual(Downloader.fileName(from: " .. "), "")
    }
}
