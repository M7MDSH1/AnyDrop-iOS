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

    /// A publisher-provided download link must deliver the original MP4 bytes.
    func testPublisherDownloadLinkMatchesOriginal() async throws {
        let found = try await Downloader.lookup("\(base)/publisher.html")
        let choice = try XCTUnwrap(found.choices.first)
        let folder = try temporaryFolder()
        let file = try await Downloader.download(found.link, choice, title: "publisher", into: folder)
        let bytes = try Data(contentsOf: file)
        let originalURL = try XCTUnwrap(URL(string: "\(base)/progressive.mp4"))
        let (original, _) = try await URLSession.shared.data(from: originalURL)
        XCTAssertEqual(bytes, original)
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

    /// A page with two videos offers both; each downloads by its number, as a video or as its sound.
    func testAPostWithTwoVideos() async throws {
        let found = try await Downloader.lookup("\(base)/two.html")
        XCTAssertEqual(found.entries.map(\.item), [1, 2])
        let folder = try temporaryFolder()
        // The second is DASH: picture and sound, joined, and the file knows where it came from.
        let video = try await Downloader.download(found.link, .best(upTo: 0), title: "two", into: folder, item: 2)
        try await check(video, videos: 1, audios: 1, seconds: 5, height: 360)
        XCTAssertEqual(FileTags.get(FileTags.source, of: video), FileTags.fingerprint(found.link))
        XCTAssertEqual(FileTags.get(FileTags.item, of: video), "2")
        // Settings › Maximum quality reaches videos picked from a list.
        let small = try await Downloader.download(found.link, .best(upTo: 240), title: "two small", into: folder, item: 2)
        try await check(small, videos: 1, audios: 1, seconds: 5, height: 240)
        // The first is one MP4 with no sound of its own to download: the sound is taken out of it.
        let sound = try await Downloader.download(found.link, .sound, title: "two sound", into: folder, item: 1)
        XCTAssertEqual(sound.pathExtension, "m4a")
        try await check(sound, videos: 0, audios: 1, seconds: 3)
    }

    /// A paused download keeps what it has, and the same download goes on from there.
    func testAPausedDownloadGoesOn() async throws {
        let link = "\(base)/slow/progressive.mp4"
        let found = try await Downloader.lookup(link)
        let folder = try temporaryFolder()
        let id = UUID().uuidString
        let first = Task {
            try await Downloader.download(link, found.choices[0], title: "paused", into: folder, id: id, keepPartial: true)
        }
        var bytes: Int64 = 0
        var waited = 0
        while bytes < 16_000, waited < 150 {
            try await Task.sleep(for: .milliseconds(200))
            bytes = await Downloader.progress(of: id).bytes
            waited += 1
        }
        XCTAssertGreaterThan(bytes, 0, "it never started")
        await Downloader.cancel(id)
        do {
            _ = try await first.value
            XCTFail("it should have stopped")
        } catch let error as DownloadError {
            XCTAssertTrue(error.cancelled, error.message)
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("download-\(id)")
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []
        XCTAssertTrue(kept.contains { $0.hasSuffix(".part") }, "nothing was kept: \(kept)")

        let file = try await Downloader.download(link, found.choices[0], title: "paused", into: folder, id: id)
        try await check(file, videos: 1, audios: 1, seconds: 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path), "what it kept was left behind")
    }

    /// A site that only shows a video to signed-in people gives it to AnyDrop with a sign-in's cookies. The UI
    /// test signs in through the Browser: WebKit's cookie store can take minutes to answer a test like this one.
    func testSignInCookiesReachTheDownload() async throws {
        let link = "\(base)/private/members.html"
        do {
            _ = try await Downloader.lookup(link)
            XCTFail("it should need the sign-in")
        } catch {}

        let host = URL(string: base)?.host ?? "127.0.0.1"
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.domain: host, .path: "/", .name: "anydrop_login", .value: "yes"]))
        let url = try XCTUnwrap(URL(string: link))
        let cookies = SignIns.scoped([cookie], for: url)
        XCTAssertEqual(cookies.count, 1)
        XCTAssertTrue(SignIns.scoped([cookie], for: try XCTUnwrap(URL(string: "https://example.org"))).isEmpty)
        let found = try await Downloader.lookup(link, cookies: cookies)
        XCTAssertTrue(found.title.hasPrefix("AnyDrop members page"), found.title)
        let video = try await Downloader.download(found.link, found.choices[0], title: found.title,
                                                  into: try temporaryFolder(), cookies: cookies)
        try await check(video, videos: 1, audios: 1, seconds: 3)
    }

    /// Settings › Media: a video's other voices, and its subtitles, kept with it and gone with it.
    func testVoicesAndSubtitles() async throws {
        let folder = try temporaryFolder()
        let voices = try await Downloader.lookup("\(base)/dash/voices.mpd")
        XCTAssertEqual(voices.voices, ["en", "ar"])
        let dubbed = try await Downloader.download(voices.link, voices.choices[1], title: "dubbed", into: folder, voice: "ar")
        try await check(dubbed, videos: 1, audios: 1, seconds: 5, height: 240)

        let page = try await Downloader.lookup("\(base)/subs.html")
        XCTAssertEqual(page.subtitles, ["ar", "en"])
        XCTAssertEqual(page.voices, [])
        let video = try await Downloader.download(page.link, page.choices[0], title: "subtitled", into: folder, subtitles: "en")
        let cues = Subtitles.cues(of: video)
        XCTAssertEqual(cues.first?.text, "Hello from AnyDrop")
        XCTAssertEqual(cues.last?.text, "Second line & more")
        let kept = try XCTUnwrap(Subtitles.file(of: video))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        Subtitles.forget(video)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }

    /// WebVTT and SRT read the same, without their styling.
    func testSubtitleCues() {
        let vtt = "WEBVTT\n\nNOTE made up\n\n00:01.000 --> 00:02.500 align:start\n<c.colorE5E5E5>Hello</c> <i>there</i>\n\n"
            + "01:00:00.000 --> 01:00:01.000\nA &amp; B\nline two\n"
        XCTAssertEqual(Subtitles.cues(in: vtt), [
            Subtitles.Cue(start: 1, end: 2.5, text: "Hello there"),
            Subtitles.Cue(start: 3600, end: 3601, text: "A & B\nline two"),
        ])
        let srt = "1\r\n00:00:01,000 --> 00:00:02,000\r\nOne\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\nTwo\r\n"
        XCTAssertEqual(Subtitles.cues(in: srt).map(\.text), ["One", "Two"])
        XCTAssertEqual(Subtitles.cues(in: srt).first?.start, 1)
    }

    /// Edit video: cut, turned and muted; cropped square and smaller. Each is a new MP4 that plays.
    func testEditAVideo() async throws {
        let found = try await Downloader.lookup("\(base)/dash/manifest.mpd")
        let source = try await download(found, found.choices[0])
        let folder = try temporaryFolder()

        let turned = folder.appendingPathComponent("turned.mp4")
        let progress = Reached()
        try await Editor.export(source, VideoEdit(start: 1, end: 3, turns: 1, sound: false), to: turned) { progress.value = $0 }
        try await check(turned, videos: 1, audios: 0, seconds: 2, height: 640)
        let turnedWidth = try await AVURLAsset(url: turned).loadTracks(withMediaType: .video).first?.load(.naturalSize).width
        XCTAssertEqual(turnedWidth, 360)
        XCTAssertGreaterThan(progress.value, 0, "it never said how far it got")

        let square = folder.appendingPathComponent("square.mp4")
        try await Editor.export(source, VideoEdit(aspect: 1, shortSide: 240), to: square)
        try await check(square, videos: 1, audios: 1, seconds: 5, height: 240)
        let squareWidth = try await AVURLAsset(url: square).loadTracks(withMediaType: .video).first?.load(.naturalSize).width
        XCTAssertEqual(squareWidth, 240)

        // Compress: a size it can't reach fails and leaves nothing.
        let plan = Editor.Plan(videoBitrate: 150_000, audioBitrate: 64_000, shortSide: 240)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
        do {
            _ = try await Editor.compress(source, to: 0, plan: plan, named: "never", in: folder, again: {}, progress: { _ in })
            XCTFail("nothing fits in 0 MB")
        } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, before)
        let small = try await Editor.compress(source, to: 1, plan: plan, named: "small", in: folder, again: {}, progress: { _ in })
        try await check(small, videos: 1, audios: 1, seconds: 5, height: 240)
        XCTAssertEqual(small.lastPathComponent, "small.mp4")
    }

    /// Compress: the Android app's sums for size and picture.
    func testCompressPlans() {
        XCTAssertEqual(Editor.plan(targetBytes: 16_000_000, seconds: 60, shortSide: 1080, hasSound: true),
                       Editor.Plan(videoBitrate: 1_834_666, audioBitrate: 128_000, shortSide: 720))
        // Too long for 10 MB.
        XCTAssertNil(Editor.plan(targetBytes: 10_000_000, seconds: 600, shortSide: 1080, hasSound: true))
        // 576p stays 576p when there's room; no sound, no sound bitrate.
        let roomy = Editor.plan(targetBytes: 100_000_000, seconds: 60, shortSide: 576, hasSound: false)
        XCTAssertEqual(roomy?.shortSide, 576)
        XCTAssertEqual(roomy?.audioBitrate, 0)
        // After going over: less data a second, and one size smaller.
        XCTAssertEqual(
            Editor.lowered(Editor.Plan(videoBitrate: 1_000_000, audioBitrate: 128_000, shortSide: 720),
                           targetBytes: 16_000_000, gotBytes: 20_000_000),
            Editor.Plan(videoBitrate: 736_000, audioBitrate: 128_000, shortSide: 480))
        // Even sizes, turned, cut from the middle, smaller.
        XCTAssertEqual(Editor.outputSize(width: 1920, height: 1080, edit: VideoEdit(turns: 1, aspect: 1)),
                       CGSize(width: 1080, height: 1080))
        XCTAssertEqual(Editor.outputSize(width: 1920, height: 1080, edit: VideoEdit(aspect: 1, shortSide: 720)),
                       CGSize(width: 720, height: 720))
        XCTAssertEqual(Editor.outputSize(width: 1280, height: 720, edit: VideoEdit(aspect: 9.0 / 16)),
                       CGSize(width: 406, height: 720))
        XCTAssertEqual(Editor.outputSize(width: 640, height: 360, edit: VideoEdit(turns: 3)), CGSize(width: 360, height: 640))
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

/// How far an export said it got.
private final class Reached: @unchecked Sendable {
    var value = 0.0
}
