import Foundation

/// Runs AnyDrop's Python side (yt-dlp; see app/anydrop_engine.py) off the main thread. Downloads run
/// one at a time and lookups one at a time beside them; progress and cancel never wait behind either.
enum PythonEngine {
    static let downloads = DispatchQueue(label: "com.anydrop.python.downloads")
    static let lookups = DispatchQueue(label: "com.anydrop.python.lookups")
    static let quick = DispatchQueue(label: "com.anydrop.python.quick", attributes: .concurrent)

    /// Calls `anydrop_engine.<function>` with [argument] as JSON on [queue] and returns its JSON reply.
    static func call(_ function: String, _ argument: [String: Any] = [:], on queue: DispatchQueue = PythonEngine.quick)
        async throws -> Data
    {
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
    var log: [String] = []
    var cancelled = false
    var errorDescription: String? { message }
}

/// One way to download a link: a picture height (with its sound), sound only, or the best there is.
struct Choice: Codable, Hashable {
    /// For yt-dlp; "a,b" downloads a and b separately and the app joins them.
    let format: String
    let height: Int?
    let audio: Bool?
    /// Bytes, when the site says; 0 when it doesn't.
    let size: Int64?

    var isAudio: Bool { audio == true }

    /// For a video picked from a list, without its own lookup: the best there is up to [maxHeight]
    /// (Settings › Maximum quality; 0 is no limit), else the smallest.
    static func best(upTo maxHeight: Int) -> Choice {
        Choice(format: "", height: maxHeight > 0 ? maxHeight : nil, audio: nil, size: nil)
    }

    /// For a video picked from a list: its sound as M4A. The engine's SOUND (app/anydrop_engine.py).
    static let sound = Choice(format: "ba[ext=m4a]/ba[ext=mp4]/b[ext=mp4]", height: nil, audio: true, size: nil)
}

/// One video of a playlist, a post with several, or a search.
struct Entry: Codable, Hashable, Identifiable {
    let title: String
    /// Its own link (search results, YouTube playlists); nil when it is [item] of the link looked up.
    let url: String?
    let item: Int
    let duration: Double?
    let uploader: String?
    let thumbnail: String?

    var id: Int { item }
}

/// What a link offers: qualities to pick from, or for a playlist, a post with several videos or a
/// search, the videos to pick from.
struct Found {
    let link: String
    let title: String
    let thumbnail: URL?
    var uploader: String? = nil
    let choices: [Choice]
    var entries: [Entry] = []
    /// YouTube's results for the words in [link].
    var isSearch = false
    /// The languages its sound comes in, when there are several (dubbed or translated voices), the original
    /// first; and of its own subtitles.
    var voices: [String] = []
    var subtitles: [String] = []

    /// A YouTube video's link that also names its playlist (watch?v=…&list=…): the Deck offers the playlist.
    var inPlaylist: Bool {
        guard let parts = URLComponents(string: link), let host = parts.host?.lowercased(),
              parts.queryItems?.contains(where: { $0.name == "list" && $0.value?.isEmpty == false }) == true
        else { return false }
        return host == "youtu.be" || (host.hasSuffix("youtube.com") && parts.queryItems?.contains { $0.name == "v" } == true)
    }
}

extension Entry {
    /// "3:25", or "1:02:03" from an hour on.
    var length: String? {
        guard let duration, duration > 0 else { return nil }
        let pattern: Duration.TimeFormatStyle.Pattern = duration >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(duration).formatted(.time(pattern: pattern))
    }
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
        let code: String?
        let cancelled: Bool?
        let title: String?
        let thumbnail: String?
        let uploader: String?
        let page: String?
        let choices: [Choice]?
        let entries: [Entry]?
        let voices: [String]?
        let subtitles: [String]?
        let files: [File]?
        let subtitle: String?
        let log: [String]?
    }

    private static func decode(_ data: Data) throws -> Reply {
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard reply.ok else {
            let message: String
            switch reply.code {
            case "media":
                message = String(localized: "Check the link, connection and site sign-in. If the publisher offers a download link, paste it here.")
            case "storage":
                message = String(localized: "This download exceeds the available storage or the 8 GiB limit.")
            case "cancelled": message = String(localized: "Download cancelled.")
            default: message = reply.error ?? "Failed"
            }
            throw DownloadError(message: message, log: reply.log ?? [], cancelled: reply.cancelled ?? false)
        }
        return reply
    }

    /// Looks [link] up: its title and what can be downloaded from it. [cookies] is the Browser's sign-ins;
    /// [playlist] lists the playlist a video's link names instead of the video.
    static func lookup(_ link: String, cookies: [[String: Any]] = [], playlist: Bool = false) async throws -> Found {
        var argument: [String: Any] = ["url": link]
        argument["cookies"] = cookies
        if playlist { argument["playlist"] = true }
        let reply = try decode(try await PythonEngine.call("lookup", argument, on: PythonEngine.lookups))
        return Found(
            link: link, title: reply.title ?? "", thumbnail: reply.thumbnail.flatMap(WebLink.parse),
            uploader: reply.uploader, choices: reply.choices ?? [], entries: reply.entries ?? [],
            voices: reply.voices ?? [], subtitles: reply.subtitles ?? [])
    }

    /// YouTube's first videos for [query].
    static func search(_ query: String) async throws -> Found {
        let reply = try decode(try await PythonEngine.call("search", ["query": query], on: PythonEngine.lookups))
        return Found(link: query, title: reply.title ?? query, thumbnail: nil, choices: [], entries: reply.entries ?? [],
                     isSearch: true)
    }

    /// Downloads [choice] of [link] (its video [item], when it has several) into [folder] as one file named
    /// after [title], and returns that file, tagged with where it came from (FileTags). [voice] is the language
    /// of its sound, of Found.voices; [subtitles] a language of Found.subtitles to keep with it. Picture and sound that
    /// come separately are joined into one MP4; [joining] says when that starts. [id] lets cancel(_:) stop it,
    /// even before it starts. A stopped or failed download leaves nothing, unless [keepPartial]: then the same
    /// call with the same [id] goes on from where it stopped, and discard(_:) deletes what it kept.
    static func download(
        _ link: String, _ choice: Choice, title: String, into folder: URL, id: String = UUID().uuidString,
        item: Int? = nil, cookies: [[String: Any]] = [], voice: String? = nil, subtitles: String? = nil, keepPartial: Bool = false,
        location: DownloadDestination? = nil,
        joining: @escaping @MainActor () -> Void = {}
    ) async throws -> URL {
        guard UUID(uuidString: id) != nil else { throw URLError(.badURL) }
        let work = workFolder(id)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            guard try work.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw URLError(.noPermissionsToReadFile)
            }
            let output = try await download(link, choice, title: title, into: folder, id: id, item: item,
                                            cookies: cookies, voice: voice, subtitles: subtitles, location: location, in: work,
                                            joining: joining)
            try? FileManager.default.removeItem(at: work)
            return output
        } catch {
            if !keepPartial { try? FileManager.default.removeItem(at: work) }
            throw error
        }
    }

    /// Where download [id] keeps its parts until it's done.
    private static func workFolder(_ id: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("download-\(id)")
    }

    static func hasWork(_ id: String) -> Bool {
        UUID(uuidString: id) != nil && FileManager.default.fileExists(atPath: workFolder(id).path)
    }

    /// Deletes what download [id] kept, when it won't go on.
    static func discard(_ id: String) {
        guard UUID(uuidString: id) != nil else { return }
        try? FileManager.default.removeItem(at: workFolder(id))
    }

    /// Deletes what downloads kept, except those that will go on ([ids]).
    static func discardAll(but ids: Set<String>) {
        let temporary = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        where name.hasPrefix("download-") || name.hasPrefix("cookies-") {
            if name.hasPrefix("cookies-"), name.hasSuffix(".txt"),
               UUID(uuidString: String(name.dropFirst(8).dropLast(4))) != nil {
                try? FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
                continue
            }
            let id = String(name.dropFirst("download-".count))
            guard name.hasPrefix("download-"), UUID(uuidString: id) != nil, !ids.contains(id) else { continue }
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
        }
    }

    private static func download(
        _ link: String, _ choice: Choice, title: String, into folder: URL, id: String, item: Int?, cookies: [[String: Any]],
        voice: String?, subtitles: String?, location: DownloadDestination?, in work: URL, joining: @escaping @MainActor () -> Void
    ) async throws -> URL {
        var argument: [String: Any] = ["id": id, "url": link, "outdir": work.path, "format": choice.format]
        if let size = choice.size { argument["size"] = size }
        // A choice with no format of its own is the best up to its height (Choice.best(upTo:)).
        if choice.format.isEmpty, let height = choice.height { argument["maxheight"] = height }
        if let item { argument["item"] = item }
        argument["cookies"] = cookies
        if let voice {
            argument["voice"] = voice
            argument["audio"] = choice.isAudio
        }
        if let subtitles, !choice.isAudio { argument["subtitles"] = subtitles }
        let data = try await PythonEngine.call("download", argument, on: PythonEngine.downloads)
        let reply = try decode(data)
        try Task.checkCancellation()

        let subtitle = try reply.subtitle.map { try outputFile($0, in: work) }
        let files = try (reply.files ?? []).map { (url: try outputFile($0.path, in: work), vcodec: $0.vcodec, acodec: $0.acodec) }
        for file in files {
            guard ["mp4", "m4v", "mov", "webm", "mkv", "flv", "avi", "mpeg", "mpg", "ts", "3gp",
                   "m4a", "mp3", "aac", "flac", "wav", "ogg", "opus", "weba", "m4s", "f4v"]
                .contains(file.url.pathExtension.lowercased()) else { throw URLError(.cannotDecodeContentData) }
            try refuseMpegTS(file.url)
        }
        let picture = files.first { $0.acodec == "none" && $0.vcodec != "none" }
        let sound = files.first { $0.vcodec == "none" && $0.acodec != "none" }
        var result: URL
        if let picture, let sound {
            await joining()
            result = work.appendingPathComponent("joined.mp4")
            try await Joiner.join(video: picture.url, audio: sound.url, into: result)
        } else if let only = files.first {
            result = only.url
        } else {
            throw DownloadError(message: "Nothing was downloaded.", log: reply.log ?? [])
        }
        // Sound only, from a video with no sound of its own to download: its sound is taken out of it.
        if choice.isAudio, result.pathExtension.lowercased() != "m4a" {
            let only = work.appendingPathComponent("sound.m4a")
            try await Joiner.sound(of: result, into: only)
            result = only
        }
        let output = destination(for: title.isEmpty ? reply.title ?? "" : title, ext: result.pathExtension, in: folder)
        if let location, !choice.isAudio, isVideo(output) {
            FileTags.completedVideo(result, id: id, destination: location)
        }
        try FileManager.default.moveItem(at: result, to: output)
        FileTags.set(FileTags.source, link, on: output)
        FileTags.set(FileTags.item, item.map(String.init), on: output)
        FileTags.set(FileTags.page, reply.page, on: output)
        FileTags.set(FileTags.creator, reply.uploader, on: output)
        if let subtitle { Subtitles.keep(subtitle, for: output) }
        return output
    }

    static func outputFile(_ path: String, in folder: URL) throws -> URL {
        let file = URL(fileURLWithPath: path)
        guard path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
              file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                == folder.resolvingSymlinksInPath().standardizedFileURL.path,
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { throw URLError(.badServerResponse) }
        return file
    }

    /// How far download [id] has got: bytes so far, and the expected total when known.
    static func progress(of id: String) async -> (bytes: Int64, total: Int64?) {
        struct Numbers: Decodable {
            let bytes: Int64
            let total: Int64?
        }
        guard let data = try? await PythonEngine.call("progress", ["id": id]),
              let numbers = try? JSONDecoder().decode(Numbers.self, from: data)
        else { return (0, nil) }
        return (numbers.bytes, numbers.total)
    }

    /// Stops download [id] soon, even if it hasn't started yet.
    static func cancel(_ id: String) async {
        _ = try? await PythonEngine.call("cancel", ["id": id])
    }

    /// Python's and yt-dlp's versions; also shows that Python starts.
    static func versions() async throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: try await PythonEngine.call("versions"))
    }

    /// A file in [folder] named after [title] that doesn't exist yet: "Title.mp4", else "Title 2.mp4", …
    static func destination(for title: String, ext: String, in folder: URL) -> URL {
        var name = fileName(from: title)
        if name.isEmpty { name = "AnyDrop" }
        let ext = ext.isEmpty ? "mp4" : ext
        var url = folder.appendingPathComponent(name).appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return url
    }

    /// A title as a file name that stays in its folder: no "/" or ":", no dots or spaces at the ends, 80 at most.
    static func fileName(from title: String) -> String {
        let unsafe = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        let cleaned = title.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var name = ""
        for character in cleaned.prefix(80) {
            guard name.utf8.count + String(character).utf8.count <= 220 else { break }
            name.append(character)
        }
        return name
    }

    /// HLS often comes as MPEG-TS, which can't become an iPhone video without ffmpeg.
    private static func refuseMpegTS(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 189) ?? Data()
        if head.count == 189, head.first == 0x47, head.last == 0x47 {
            throw DownloadError(
                message: String(localized: "This video comes as MPEG-TS, which AnyDrop can't convert on iPhone yet."))
        }
    }
}
