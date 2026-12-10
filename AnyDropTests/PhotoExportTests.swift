import XCTest
@testable import AnyDrop

final class PhotoExportTests: XCTestCase {
    @MainActor func testCompletedDestinationsSurviveRestartAndRename() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = folder.appendingPathComponent("journal.json")
        var library: [URL] = []
        for destination in DownloadDestination.allCases {
            let file = folder.appendingPathComponent("\(destination.rawValue).mp4")
            try Data([0]).write(to: file)
            FileTags.completedVideo(file, id: destination.rawValue, destination: destination)
            library.append(file)
        }
        let queue = PhotoExports(journal: journal)
        queue.sync(with: library)
        XCTAssertEqual(queue.records["anyDrop"]?.status, .ready)
        XCTAssertEqual(queue.records["both"]?.status, .queued)
        XCTAssertEqual(queue.records["photos"]?.status, .queued)

        let original = folder.appendingPathComponent("photos.mp4")
        let renamed = folder.appendingPathComponent("new name.mp4")
        try FileManager.default.moveItem(at: original, to: renamed)
        let restored = PhotoExports(journal: journal)
        restored.sync(with: library.filter { $0 != original } + [renamed])
        let record = try XCTUnwrap(restored.records["photos"])
        XCTAssertEqual(restored.completedDownloads.count, 3)
        XCTAssertEqual(restored.file(for: record), renamed)
        XCTAssertEqual(record.status, .queued)
        XCTAssertEqual(record.destination, .photos)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
    }

    @MainActor func testRelaunchKeepsUnconfirmedSubmissionOutOfTheQueue() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("video.mp4")
        let journal = folder.appendingPathComponent("journal.json")
        try Data([0]).write(to: file)
        FileTags.completedVideo(file, id: "video", destination: .photos)
        let record = PhotoExports.Record(id: "video", filename: file.lastPathComponent, completed: .now,
                                         destination: .photos, status: .submitted)
        try JSONEncoder().encode([record.id: record]).write(to: journal)

        let restored = PhotoExports(journal: journal)
        restored.sync(with: [file])
        restored.request(file)
        XCTAssertEqual(restored.status(for: file), .submitted)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        restored.request(file, retrySubmission: true)
        XCTAssertEqual(restored.status(for: file), .queued)
    }

    func testSubtitleExportUsesVideoBasenameForBothFormats() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for ext in ["srt", "vtt"] {
            let file = folder.appendingPathComponent("movie-\(ext).mp4")
            try Data([0]).write(to: file)
            let source = folder.appendingPathComponent("raw.\(ext)")
            let text = "Subtitle file"
            try text.write(to: source, atomically: true, encoding: .utf8)
            Subtitles.keep(source, for: file)
            defer { Subtitles.forget(file) }
            let export = try FilesExport(file: file, includeSubtitle: true)
            defer { export.cleanUp() }
            XCTAssertEqual(export.urls.map(\.lastPathComponent), ["movie-\(ext).mp4", "movie-\(ext).\(ext)"])
            XCTAssertEqual(try String(contentsOf: export.urls[1], encoding: .utf8), text)
            try FilesExport.keepSubtitle(of: file)
            try FilesExport.keepSubtitle(of: file)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("movie-\(ext).\(ext)").path))
        }
    }

    func testFilesPickerSnapshotSurvivesRemovalOfSource() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("clip.mp4")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: file)
        let export = try FilesExport(file: file)
        defer { export.cleanUp() }
        try FileManager.default.removeItem(at: file)
        let snapshot = try XCTUnwrap(export.urls.first)
        XCTAssertEqual(snapshot.lastPathComponent, "clip.mp4")
        XCTAssertEqual(try Data(contentsOf: snapshot), bytes)
    }

    @MainActor func testDeckShowsThisLaunchUntilClearedAndJournalForgetsGoneFiles() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = folder.appendingPathComponent("journal.json")
        let queue = PhotoExports(journal: journal)
        // File dates may be coarser than Date.now: keep "before launch" and "after launch" apart.
        Thread.sleep(forTimeInterval: 0.1)
        let kept = folder.appendingPathComponent("kept.mp4")
        let gone = folder.appendingPathComponent("gone.mp4")
        for (file, id) in [(kept, "kept"), (gone, "gone")] {
            try Data([0]).write(to: file)
            FileTags.completedVideo(file, id: id, destination: .anyDrop)
        }
        queue.sync(with: [kept, gone])
        XCTAssertEqual(Set(queue.deckDownloads.map(\.id)), ["kept", "gone"])

        try FileManager.default.removeItem(at: gone)
        queue.sync(with: [kept])
        XCTAssertNil(queue.records["gone"], "the receipt outlived its file")
        queue.clearFinished()
        XCTAssertTrue(queue.deckDownloads.isEmpty, "Clear finished left a card")
        XCTAssertEqual(queue.status(for: kept), .ready, "Clear finished dropped a receipt the Library uses")

        Thread.sleep(forTimeInterval: 0.1)
        let relaunched = PhotoExports(journal: journal)
        relaunched.sync(with: [kept])
        XCTAssertTrue(relaunched.deckDownloads.isEmpty, "a download from an earlier launch came back to the Deck")
        XCTAssertEqual(relaunched.completedDownloads.count, 1)
    }

    @MainActor func testUndecodableJournalIsSetAsideWithoutSavingOlderVideosAgain() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = folder.appendingPathComponent("journal.json")
        try Data("not json".utf8).write(to: journal)
        let file = folder.appendingPathComponent("old.mp4")
        try Data([0]).write(to: file)
        FileTags.completedVideo(file, id: "old", destination: .both)
        Thread.sleep(forTimeInterval: 0.1)

        let queue = PhotoExports(journal: journal)
        XCTAssertTrue(queue.journalError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.appendingPathExtension("unreadable").path))
        queue.sync(with: [file])
        XCTAssertEqual(queue.status(for: file), .ready, "a video from before the reset would go to Photos again")
        XCTAssertNoThrow(try JSONDecoder().decode([String: PhotoExports.Record].self, from: Data(contentsOf: journal)))
        XCTAssertFalse(canSaveToPhotos(folder.appendingPathComponent("clip.mkv")))
        XCTAssertTrue(canSaveToPhotos(file))
    }

    private func makeFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
