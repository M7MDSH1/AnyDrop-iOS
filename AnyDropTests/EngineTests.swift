import AVFoundation
import XCTest
@testable import AnyDrop

/// The download engine inside the app, on the made-up test media from scripts/make-fixtures.sh,
/// which CI serves at FIXTURE_HTTP_BASE (scripts/serve-fixtures.py).
final class EngineTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var base: String { env["FIXTURE_HTTP_BASE"] ?? "http://127.0.0.1:8765" }

    func testPythonAndYtDlpStart() async throws {
        let versions = try await Downloader.versions()
        print("versions:", versions)
        XCTAssertEqual(versions["python"]?.hasPrefix("3."), true)
        XCTAssertNotNil(versions["yt_dlp"])
    }

    /// DASH, like YouTube: picture (360p or 240p) and sound come separately, and the one picked is joined.
    func testDashOffersEachHeightAndJoinsThePickedOne() async throws {
        let found = try await Downloader.lookup("\(base)/dash/manifest.mpd")
        XCTAssertEqual(found.choices.map(\.height), [360, 240, nil])
        XCTAssertEqual(found.choices.last?.isAudio, true)

        let small = try await download(found, found.choices[1])
        try await check(small, videos: 1, audios: 1, seconds: 5, height: 240)
        XCTAssertEqual(small.lastPathComponent, "manifest.mp4")

        let sound = try await download(found, found.choices[2])
        try await check(sound, videos: 0, audios: 1, seconds: 5)
        XCTAssertEqual(sound.pathExtension, "m4a")
    }

    /// The same over HTTPS (this repo's own test files on GitHub): certificates work inside Python.
    func testHttpsWorks() async throws {
        guard let https = env["FIXTURE_HTTPS_BASE"] else { throw XCTSkip("FIXTURE_HTTPS_BASE is not set") }
        let found = try await Downloader.lookup("\(https)/dash/manifest.mpd")
        let file = try await download(found, found.choices[0])
        try await check(file, videos: 1, audios: 1, seconds: 5, height: 360)
    }

    /// A web page with one MP4 in it: nothing to join.
    func testPageWithAVideo() async throws {
        let found = try await Downloader.lookup("\(base)/page.html")
        // yt-dlp numbers videos found in a page: "AnyDrop test page (1)".
        XCTAssertTrue(found.title.hasPrefix("AnyDrop test page"), found.title)
        let file = try await download(found, found.choices[0])
        try await check(file, videos: 1, audios: 1, seconds: 3)
        XCTAssertEqual(file.lastPathComponent, "\(found.title).mp4")
    }

    /// HLS as MPEG-TS can't become an iPhone video without ffmpeg: a clear message, and no broken file.
    func testMpegTsIsRefused() async throws {
        let found = try await Downloader.lookup("\(base)/hls/index.m3u8")
        let folder = try temporaryFolder()
        do {
            _ = try await Downloader.download(found.link, found.choices[0], title: found.title, into: folder)
            XCTFail("MPEG-TS should have been refused")
        } catch let error as DownloadError {
            XCTAssertTrue(error.message.contains("MPEG-TS"), error.message)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// Cancel stops a download at yt-dlp's first progress report, even when it comes before the download
    /// starts, and leaves nothing behind.
    func testCancelStopsTheDownloadAndLeavesNothing() async throws {
        let found = try await Downloader.lookup("\(base)/page.html")
        let folder = try temporaryFolder()
        let id = UUID().uuidString
        await Downloader.cancel(id)
        do {
            _ = try await Downloader.download(found.link, found.choices[0], title: found.title, into: folder, id: id)
            XCTFail("the download should have been cancelled")
        } catch let error as DownloadError {
            XCTAssertTrue(error.cancelled, "\(error.message)\n\(error.log.joined(separator: "\n"))")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        let temporary = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
        XCTAssertFalse(temporary.contains("download-\(id)"), "the download's work folder was left behind")
    }

    func testFileNamesAreSafeAndNew() throws {
        let folder = try temporaryFolder()
        let first = Downloader.destination(for: " a/b: c. ", ext: "mp4", in: folder)
        XCTAssertEqual(first.lastPathComponent, "a-b- c.mp4")
        FileManager.default.createFile(atPath: first.path, contents: Data())
        XCTAssertEqual(Downloader.destination(for: "a/b: c", ext: "mp4", in: folder).lastPathComponent, "a-b- c 2.mp4")
        XCTAssertEqual(Downloader.destination(for: "", ext: "", in: folder).lastPathComponent, "AnyDrop.mp4")
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func download(_ found: Found, _ choice: Choice) async throws -> URL {
        let folder = try temporaryFolder()
        do {
            return try await Downloader.download(found.link, choice, title: found.title, into: folder)
        } catch let error as DownloadError {
            print(error.log.joined(separator: "\n"))
            throw error
        }
    }

    private func check(_ file: URL, videos: Int, audios: Int, seconds: Double, height: CGFloat? = nil) async throws {
        let asset = AVURLAsset(url: file)
        let pictures = try await asset.loadTracks(withMediaType: .video)
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        let length = try await asset.load(.duration).seconds
        XCTAssertEqual(pictures.count, videos)
        XCTAssertEqual(sounds.count, audios)
        XCTAssertEqual(length, seconds, accuracy: 0.5)
        if let height, let picture = pictures.first {
            let size = try await picture.load(.naturalSize)
            XCTAssertEqual(size.height, height)
        }
    }
}
