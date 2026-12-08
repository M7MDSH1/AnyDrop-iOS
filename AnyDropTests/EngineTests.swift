import AVFoundation
import XCTest
@testable import AnyDrop

/// The go/no-go for the iOS port: Python and yt-dlp run inside the app, and what they download plays.
/// The test video is made up (scripts/make-fixtures.sh); CI serves it at FIXTURE_HTTP_BASE.
final class EngineTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    func testPythonAndYtDlpStart() async throws {
        let versions = try await Downloader.versions()
        print("versions:", versions)
        XCTAssertEqual(versions["python"]?.hasPrefix("3."), true)
        XCTAssertNotNil(versions["yt_dlp"])
    }

    func testSeparateVideoAndAudioAreDownloadedAndJoined() async throws {
        try await checkDash(base: env["FIXTURE_HTTP_BASE"] ?? "http://127.0.0.1:8765")
    }

    /// The same over HTTPS (this repo's own test files on GitHub): certificates work inside Python.
    func testHttpsWorks() async throws {
        guard let base = env["FIXTURE_HTTPS_BASE"] else { throw XCTSkip("FIXTURE_HTTPS_BASE is not set") }
        try await checkDash(base: base)
    }

    private func checkDash(base: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let download: Download
        do {
            download = try await Downloader.download("\(base)/dash/manifest.mpd", into: folder)
        } catch let error as DownloadError {
            print(error.log.joined(separator: "\n"))
            throw error
        }
        print(download.log.joined(separator: "\n"))
        XCTAssertTrue(download.joined, "video and audio should have come separately and been joined")

        let asset = AVURLAsset(url: download.file)
        let videos = try await asset.loadTracks(withMediaType: .video).count
        let audios = try await asset.loadTracks(withMediaType: .audio).count
        let seconds = try await asset.load(.duration).seconds
        XCTAssertEqual(videos, 1)
        XCTAssertEqual(audios, 1)
        XCTAssertEqual(seconds, 5, accuracy: 0.5)
    }
}
