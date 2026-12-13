import CryptoKit
import XCTest
@testable import AnyDrop

final class BackgroundDownloadTests: XCTestCase {
    @MainActor func testSavedResumeStateIsExcludedFromBackup() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloader = BackgroundDownloader(configuration: .ephemeral, resumeFolder: folder)
        let id = UUID().uuidString
        let bytes = Data([1, 2, 3])
        downloader.keepResumeData(bytes, for: id)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(id)), bytes)
        downloader.discard(id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(id).path))
    }

    @MainActor func testDirectLinkEligibility() throws {
        let url = try XCTUnwrap(BackgroundDownloader.directURL("https://example.com/test.MP4?signature=a%2Fb"))
        XCTAssertEqual(url.query, "signature=a%2Fb")
        XCTAssertNotNil(BackgroundDownloader.directURL("https://example.com/test.mkv"))
        XCTAssertNotNil(BackgroundDownloader.directURL("https://example.com/test.srt"))
        XCTAssertNotNil(BackgroundDownloader.directURL("https://example.com/test.vtt"))
        XCTAssertNil(BackgroundDownloader.directURL("https://example.com/test.m3u8"))
        XCTAssertNil(BackgroundDownloader.directURL("https://example.com/test.mpd"))
        XCTAssertNil(BackgroundDownloader.directURL("https://example.com/watch"))
        XCTAssertNil(BackgroundDownloader.directURL("https://user:pass@example.com/test.mp4"))
        XCTAssertNil(BackgroundDownloader.directURL("http://example.com/test.mp4"))
    }

    @MainActor func testMP4() async throws {
        try await check("progressive.mp4", sha256: "26aaf5f3b5bb7244ba0694f848baef92c57f5cc981311cf76cfa96dd7cb0bbdf")
    }

    @MainActor func testMKV() async throws {
        try await check("background.mkv", sha256: "3206815e250ea9bce2c705743035c68d2cc12b337b5e4afe3a2456d7f3f2e8af")
    }

    @MainActor func testSRT() async throws {
        try await check("background.srt", sha256: "0ed5c1a046e5e1c40fbfd7e19fb5382500aa68c0b660c85e82b5c1c7cd27e4ed")
    }

    @MainActor func testMissingFile() async throws {
        let url = try fixtureURL("background-file-does-not-exist.mp4")
        do {
            _ = try await transfer(url)
            XCTFail("HTTP error body was accepted as a file")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .badServerResponse)
        }
    }

    @MainActor func testExtractedProgressiveURL() async throws {
        guard let extracted = ProcessInfo.processInfo.environment["EXTRACTED_MP4_URL"],
              let url = URL(string: extracted) else { throw XCTSkip("EXTRACTED_MP4_URL is unset") }
        let output = try await transfer(url)
        XCTAssertEqual(output, "26aaf5f3b5bb7244ba0694f848baef92c57f5cc981311cf76cfa96dd7cb0bbdf")
    }

    @MainActor func testLargeFileIfProvided() async throws {
        guard let urlText = ProcessInfo.processInfo.environment["LARGE_FIXTURE_URL"], let url = URL(string: urlText),
              let checksum = ProcessInfo.processInfo.environment["LARGE_FIXTURE_SHA256"]
        else { throw XCTSkip("LARGE_FIXTURE_URL and LARGE_FIXTURE_SHA256 are unset") }
        let output = try await transfer(url, timeout: 180)
        XCTAssertEqual(output, checksum)
    }

    func testRejectsIncompleteResponseAndHTML() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let url = try XCTUnwrap(URL(string: "https://example.com/file.mp4"))
        let partial = HTTPURLResponse(url: url, statusCode: 206, httpVersion: "HTTP/1.1",
                                      headerFields: ["Content-Range": "bytes 0-2/10"])
        let html = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": "text/html"])
        XCTAssertThrowsError(try BackgroundDownloader.validate(partial, file: file))
        XCTAssertThrowsError(try BackgroundDownloader.validate(html, file: file))
        let short = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                    headerFields: ["Content-Length": "10"])
        XCTAssertThrowsError(try BackgroundDownloader.validate(short, file: file))
    }

    private func fixtureURL(_ name: String) throws -> URL {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["FIXTURE_HTTPS_BASE"] ?? env["FIXTURE_HTTP_BASE"], let url = URL(string: base)
        else { throw XCTSkip("Fixture server URL is unset") }
        return url.appendingPathComponent(name)
    }

    @MainActor private func check(_ name: String, sha256: String) async throws {
        let output = try await transfer(fixtureURL(name))
        XCTAssertEqual(output, sha256)
    }

    @MainActor private func transfer(_ url: URL, timeout: TimeInterval = 45) async throws -> String {
        let id = UUID().uuidString
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.anydrop.background.tests.\(id)")
        let folder = URL.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let downloader = BackgroundDownloader(configuration: configuration, resumeFolder: folder)
        defer {
            downloader.invalidate()
            try? FileManager.default.removeItem(at: folder)
        }
        let finished = expectation(description: "URLSession delivered a terminal event")
        let saved = folder.appendingPathComponent("saved-file")
        var result: Result<URL, Error>?
        downloader.receive = { task, event in
            XCTAssertEqual(task.taskDescription, id)
            guard result == nil else { return }
            switch event {
            case .progress: return
            case let .file(location):
                result = Result {
                    try FileManager.default.moveItem(at: location, to: saved)
                    return saved
                }
            case let .failure(error):
                result = .failure(error)
            }
            finished.fulfill()
        }
        downloader.makeTask(for: url, id: id).resume()
        await fulfillment(of: [finished], timeout: timeout)
        let file = try XCTUnwrap(result).get()
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha256 = SHA256()
        while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            sha256.update(data: bytes)
        }
        return sha256.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
