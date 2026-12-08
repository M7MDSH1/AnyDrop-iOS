import Foundation

/// Runs AnyDrop's Python side (yt-dlp; see app/anydrop_engine.py) one call at a time, off the main thread.
enum PythonEngine {
    private static let queue = DispatchQueue(label: "com.anydrop.python")

    /// Calls `anydrop_engine.<function>` with [argument] as JSON and returns its JSON reply.
    static func call(_ function: String, _ argument: [String: String] = [:]) async throws -> Data {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: argument), as: UTF8.self)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let reply = try PythonRuntime.callModule("anydrop_engine", function: function, argument: json)
                    continuation.resume(returning: Data(reply.utf8))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

struct DownloadError: LocalizedError {
    let message: String
    let log: [String]
    var errorDescription: String? { message }
}

/// What a link turned into: one playable file.
struct Download {
    let file: URL
    /// Whether video and audio came separately and were joined here.
    let joined: Bool
    let title: String
    let log: [String]
}

enum Downloader {
    private struct Reply: Decodable {
        struct File: Decodable {
            let path: String
            let vcodec: String?
            let acodec: String?
        }
        let ok: Bool
        let error: String?
        let title: String?
        let files: [File]?
        let log: [String]?
    }

    /// Downloads [link] with yt-dlp into [folder]. Video and audio that come separately are joined into one MP4.
    static func download(_ link: String, into folder: URL) async throws -> Download {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try await PythonEngine.call("download", ["url": link, "outdir": folder.path])
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        let log = reply.log ?? []
        guard reply.ok, let files = reply.files, let first = files.first else {
            throw DownloadError(message: reply.error ?? "Nothing was downloaded", log: log)
        }

        let video = files.first { $0.acodec == "none" && $0.vcodec != "none" }
        let audio = files.first { $0.vcodec == "none" && $0.acodec != "none" }
        guard let video, let audio else {
            return Download(file: URL(fileURLWithPath: first.path), joined: false, title: reply.title ?? "", log: log)
        }
        let joined = folder.appendingPathComponent("joined.mp4")
        try await Joiner.join(
            video: URL(fileURLWithPath: video.path), audio: URL(fileURLWithPath: audio.path), into: joined)
        return Download(file: joined, joined: true, title: reply.title ?? "", log: log)
    }

    /// Python's and yt-dlp's versions; also shows that Python starts.
    static func versions() async throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: try await PythonEngine.call("versions"))
    }
}
