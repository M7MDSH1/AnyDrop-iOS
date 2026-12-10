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

    private func makeFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
