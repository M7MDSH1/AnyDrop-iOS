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

    static func set(_ name: String, _ value: String?, on file: URL) {
        guard let value, !value.isEmpty else { return }
        let bytes = Array(value.utf8)
        _ = file.withUnsafeFileSystemRepresentation { path in
            setxattr(path, "com.anydrop." + name, bytes, bytes.count, 0, 0)
        }
    }

    static func get(_ name: String, of file: URL) -> String? {
        file.withUnsafeFileSystemRepresentation { path -> String? in
            guard let path else { return nil }
            let key = "com.anydrop." + name
            let size = getxattr(path, key, nil, 0, 0, 0)
            guard size > 0 else { return nil }
            var bytes = [UInt8](repeating: 0, count: size)
            guard getxattr(path, key, &bytes, size, 0, 0) == size else { return nil }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

/// The Browser's sign-ins, for downloads: a site that only shows a video to signed-in people gives it to
/// yt-dlp too.
enum SignIns {
    /// The Browser's cookies as a cookies.txt for yt-dlp, or nil when there are none. The caller deletes it.
    @MainActor static func cookieFile() async -> URL? {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        guard !cookies.isEmpty else { return nil }
        var lines = ["# Netscape HTTP Cookie File"]
        for cookie in cookies {
            let expires = Int(cookie.expiresDate?.timeIntervalSince1970 ?? 0)
            lines.append([cookie.domain, cookie.domain.hasPrefix(".") ? "TRUE" : "FALSE", cookie.path,
                          cookie.isSecure ? "TRUE" : "FALSE", String(expires), cookie.name, cookie.value]
                .joined(separator: "\t"))
        }
        let file = URL.temporaryDirectory.appendingPathComponent("cookies-\(UUID().uuidString).txt")
        do {
            try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            return file
        } catch {
            return nil
        }
    }

    /// The sites that keep the Browser signed in (have cookies), A to Z, by their main domain: "google.com"
    /// for accounts.google.com.
    @MainActor static func sites() async -> [String] {
        let records = await WKWebsiteDataStore.default().dataRecords(ofTypes: [WKWebsiteDataTypeCookies])
        return Set(records.map(\.displayName)).sorted()
    }

    /// Signs the Browser out of [site], one of sites(): its cookies and everything else it stored.
    @MainActor static func signOut(of site: String) async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        await store.removeData(ofTypes: types, for: records.filter { $0.displayName == site })
    }
}
