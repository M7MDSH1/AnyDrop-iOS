import CryptoKit
import Foundation
import WebKit

/// What AnyDrop remembers about a downloaded file: the link it came from, its page and who made it.
/// Kept on the file itself (extended attributes), so it follows the file through renames, also in the
/// Files app, and goes when the file goes.
enum FileTags {
    /// The link the download started from: how "already downloaded" is found.
    static let source = "source"
    /// Which video of that link's playlist or post, when it had several.
    static let item = "item"
    /// The video's own page, for "Open original".
    static let page = "page"
    static let creator = "creator"
    /// The name of the video's subtitles in Subtitles.folder.
    static let subtitles = "subtitles"
    static let photoExportID = "photo-export-id"
    static let downloadDestination = "download-destination"

    static func fingerprint(_ link: String) -> String {
        "sha256-" + SHA256.hash(data: Data(link.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Keep common public playback identifiers. Query signatures and fragments stay off exported files.
    static func publicPage(_ value: String) -> String? {
        guard WebLink.parse(value) != nil, var parts = URLComponents(string: value) else { return nil }
        let publicItems = parts.queryItems?.filter { ["v", "list", "id", "t"].contains($0.name) }
        parts.queryItems = publicItems?.isEmpty == false ? publicItems : nil
        parts.fragment = nil
        return parts.url?.absoluteString
    }

    /// Upgrade older download tags in place when the user's library is opened.
    static func protectLinks(on file: URL) {
        if let link = get(page, of: file), publicPage(link) != link { set(page, link, on: file) }
        if let link = get(source, of: file), link.wholeMatch(of: #/sha256-[0-9a-f]{64}/#) == nil {
            if get(page, of: file) == nil { set(page, link, on: file) }
            set(source, link, on: file)
        }
    }

    static func completedVideo(_ temporary: URL, id: String, destination: DownloadDestination) {
        set(photoExportID, id, on: temporary)
        set(downloadDestination, destination.rawValue, on: temporary)
    }

    static func set(_ name: String, _ value: String?, on file: URL) {
        guard let value, !value.isEmpty else { return }
        let stored: String
        switch name {
        case source: stored = fingerprint(value)
        case page:
            guard let safe = publicPage(value) else {
                _ = file.withUnsafeFileSystemRepresentation { removexattr($0, "com.anydrop." + name, 0) }
                return
            }
            stored = safe
        default: stored = value
        }
        let bytes = Array(stored.utf8)
        _ = file.withUnsafeFileSystemRepresentation { path in
            setxattr(path, "com.anydrop." + name, bytes, bytes.count, 0, 0)
        }
    }

    static func get(_ name: String, of file: URL) -> String? {
        file.withUnsafeFileSystemRepresentation { path -> String? in
            guard let path else { return nil }
            let key = "com.anydrop." + name
            let size = getxattr(path, key, nil, 0, 0, 0)
            guard size > 0, size <= 65536 else { return nil }
            var bytes = [UInt8](repeating: 0, count: size)
            guard getxattr(path, key, &bytes, size, 0, 0) == size else { return nil }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

/// Subtitles saved with a video (Settings › Subtitles): a WebVTT or SRT file kept out of sight in
/// Application Support, which the video's tag names, so the Library and the Files app show only the video.
enum Subtitles {
    struct Cue: Equatable {
        let start: Double
        let end: Double
        let text: String
    }

    static let folder = URL.applicationSupportDirectory.appendingPathComponent("Subtitles", isDirectory: true)

    static let maxBytes = 4 * 1024 * 1024

    static func isFile(_ file: URL) -> Bool { ["srt", "vtt"].contains(file.pathExtension.lowercased()) }

    /// Keeps [file], from a download, as [video]'s subtitles.
    static func keep(_ file: URL, for video: URL) {
        guard isFile(file), let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maxBytes else { return }
        let name = UUID().uuidString + "." + file.pathExtension
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent(name))
            FileTags.set(FileTags.subtitles, name, on: video)
        } catch {
            // The video is there all the same, without its subtitles.
        }
    }

    static func file(of video: URL) -> URL? {
        guard let name = FileTags.get(FileTags.subtitles, of: video),
              !name.contains("/"), !name.contains("\\"), let dot = name.lastIndex(of: "."),
              UUID(uuidString: String(name[..<dot])) != nil else { return nil }
        let file = folder.appendingPathComponent(name)
        guard isFile(file) else { return nil }
        return try? Downloader.outputFile(file.path, in: folder)
    }

    /// Deletes [video]'s subtitles, before the video goes.
    static func forget(_ video: URL) {
        if let file = file(of: video) { try? FileManager.default.removeItem(at: file) }
    }

    /// [video]'s subtitles, in order; none when it has none.
    static func cues(of video: URL) -> [Cue] {
        guard let file = file(of: video), let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: maxBytes + 1), bytes.count <= maxBytes,
              let text = String(data: bytes, encoding: .utf8) else { return [] }
        return cues(in: text)
    }

    /// The cues of WebVTT or SRT text, without their styling (<i>, <c>, timestamps inside lines).
    static func cues(in text: String) -> [Cue] {
        var cues: [Cue] = []
        for block in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n").map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let ends = lines[timing].components(separatedBy: "-->")
            let last = ends.count == 2 ? ends[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first : nil
            guard let start = seconds(ends[0]), let last, let end = seconds(String(last)) else { continue }
            let words = lines[(timing + 1)...].joined(separator: "\n")
                .replacing(#/<[^>]*>/#, with: "")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty, start >= 0, end >= start, end.isFinite {
                cues.append(Cue(start: start, end: end, text: words))
                if cues.count == 50000 { break }
            }
        }
        return cues
    }

    /// "01:02:03.500", "02:03.500" or SRT's "01:02:03,500" in seconds.
    private static func seconds(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }
}

/// The Browser's sign-ins, for downloads: a site that only shows a video to signed-in people gives it to
/// yt-dlp too.
enum SignIns {
    /// WebKit's cookies as it gave them last. Its cookie store can take many seconds to answer, or not answer
    /// at all (seen in CI), so the Browser asks after each page it loads, and what can't wait uses this.
    @MainActor private static var known: [HTTPCookie]?
    @MainActor private static var asked = 0
    @MainActor private static var heard = 0

    /// Asks WebKit for the cookies now, so a download soon after has them at hand: after each Browser page.
    @MainActor static func refresh() {
        Task { _ = await read(waiting: 60) }
    }

    /// All the Browser's cookies, for the engine's cookie jar, which sends each only to its own site: a
    /// youtu.be link needs youtube.com's.
    @MainActor static func cookies() async -> [[String: Any]] {
        fields(await read() ?? [])
    }

    @MainActor static func hasKnownCookies(for url: URL) -> Bool {
        known?.contains { matches($0, url) } == true
    }

    private static func matches(_ cookie: HTTPCookie, _ url: URL) -> Bool {
        guard let host = url.host?.lowercased(),
              !cookie.isSecure || url.scheme?.lowercased() == "https",
              cookie.expiresDate.map({ $0 > Date() }) ?? true else { return false }
        let domain = domain(of: cookie).lowercased()
        return host == domain || (cookie.domain.hasPrefix(".") && host.hasSuffix("." + domain))
    }

    static func fields(_ cookies: [HTTPCookie]) -> [[String: Any]] {
        cookies.map { cookie in
            var fields: [String: Any] = ["name": cookie.name, "value": cookie.value, "domain": cookie.domain,
                                          "path": cookie.path, "secure": cookie.isSecure, "httpOnly": cookie.isHTTPOnly]
            if let expiry = cookie.expiresDate { fields["expires"] = Int(expiry.timeIntervalSince1970) }
            return fields
        }
    }

    /// The sites that keep the Browser signed in (have cookies), A to Z, by their main domain when WebKit
    /// knows it ("google.com" for accounts.google.com), else by the cookies' own domain. WebKit lists no
    /// record for some cookies (a site by its IP address), so the cookies themselves count too.
    @MainActor static func sites() async -> [String] {
        let store = WKWebsiteDataStore.default()
        let records = (await answer(within: 10, { await store.dataRecords(ofTypes: [WKWebsiteDataTypeCookies]) }) ?? [])
            .map(\.displayName)
        var sites = Set(records)
        for cookie in await read() ?? [] {
            let host = domain(of: cookie)
            if !records.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { sites.insert(host) }
        }
        return sites.sorted()
    }

    /// Signs the Browser out of [site], one of sites(): its cookies and everything else it stored.
    @MainActor static func signOut(of site: String) async {
        let store = WKWebsiteDataStore.default()
        func belongs(_ cookie: HTTPCookie) -> Bool {
            let host = domain(of: cookie)
            return host == site || host.hasSuffix("." + site)
        }
        for cookie in (await read() ?? []).filter(belongs) {
            _ = await answer(within: 10, { await store.httpCookieStore.deleteCookie(cookie) })
        }
        known = known?.filter { !belongs($0) }
        // Questions asked before the sign-out can't bring its cookies back.
        heard = asked
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = (await answer(within: 10, { await store.dataRecords(ofTypes: types) }) ?? []).filter { $0.displayName == site }
        // Nothing to remove when WebKit keeps no record for the site (one known by its IP address).
        if !records.isEmpty { _ = await answer(within: 10, { await store.removeData(ofTypes: types, for: records) }) }
    }

    private static func domain(of cookie: HTTPCookie) -> String {
        cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
    }

    /// WebKit's cookies, or the ones it gave last when it doesn't answer within [seconds]: by default a few
    /// seconds once the Browser has them at hand, longer before.
    @MainActor private static func read(waiting seconds: Double? = nil) async -> [HTTPCookie]? {
        asked += 1
        let question = asked
        let patience = seconds ?? (known == nil ? 10 : 3)
        guard let fresh = await answer(within: patience, { await WKWebsiteDataStore.default().httpCookieStore.allCookies() })
        else { return known }
        // An older question answered late doesn't undo a newer answer.
        if question > heard {
            heard = question
            known = fresh
        }
        return known
    }

    /// What [ask] gives, or nil when WebKit hasn't answered within [seconds]: its cookie store sometimes never
    /// does (seen in CI), and a lookup must not wait for ever. An unanswered ask stays suspended.
    @MainActor private static func answer<T>(within seconds: Double, _ ask: @escaping @MainActor () async -> T) async -> T? {
        await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
            let first = First()
            Task { @MainActor in
                let value = await ask()
                if first.claim() { done.resume(returning: value) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                if first.claim() { done.resume(returning: nil) }
            }
        }
    }
}

/// The first of two answers wins. Both come on the main actor, so it needs no lock.
private final class First: @unchecked Sendable {
    private var taken = false

    func claim() -> Bool {
        defer { taken = true }
        return !taken
    }
}
