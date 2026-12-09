import Foundation

/// A page in the Browser's history.
struct Visit: Codable, Hashable {
    var url: String
    var title: String
    var at: Date
}

/// The Browser history's rules, from the Android app (BrowserHistoryRepository.kt's HistoryList).
enum History {
    static let most = 300

    /// [list] with a visit to [url] on top, newest first. Visiting the page already on top only updates its
    /// title (a page renames itself while it loads); an empty title keeps the one it had before.
    static func record(_ list: [Visit], url: String, title: String, at time: Date) -> [Visit] {
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return list }
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if looksLikeAddress(name, url) { name = "" }
        if let top = list.first, same(top.url, url) {
            guard !name.isEmpty, name != top.title else { return list }
            var list = list
            list[0].title = name
            return list
        }
        let before = list.first { same($0.url, url) }
        let visit = Visit(url: url, title: name.isEmpty ? before?.title ?? "" : name, at: time)
        return Array(([visit] + list.filter { !same($0.url, url) }).prefix(most))
    }

    /// The visits whose title or address has [query] in it, newest first; all of them for no query.
    static func search(_ list: [Visit], _ query: String) -> [Visit] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.url.localizedCaseInsensitiveContains(query) }
    }

    /// The same page, a trailing slash or not.
    static func same(_ one: String, _ other: String) -> Bool { bare(one) == bare(other) }

    private static func bare(_ url: String) -> Substring {
        var url = Substring(url)
        while url.hasSuffix("/") { url = url.dropLast() }
        return url
    }

    // WebKit can name a page by its address until the page names itself; that isn't kept as its title.
    private static func looksLikeAddress(_ title: String, _ url: String) -> Bool {
        func plain(_ text: String) -> Substring {
            bare(text.replacingOccurrences(of: "^https?://", with: "", options: .regularExpression))
        }
        return plain(title) == plain(url) || title.hasPrefix("http://") || title.hasPrefix("https://")
    }
}

/// A site on the Browser's start page.
struct Site: Codable, Hashable {
    var name: String
    var url: String
}

/// The start page's sites, which stand in for bookmarks, from the Android app (BrowserSitesRepository.kt).
enum Sites {
    static let defaults = [
        Site(name: "Instagram", url: "https://www.instagram.com/"),
        Site(name: "TikTok", url: "https://www.tiktok.com/"),
        Site(name: "YouTube", url: "https://m.youtube.com/"),
        Site(name: "Facebook", url: "https://m.facebook.com/watch/"),
        Site(name: "X", url: "https://x.com/"),
        Site(name: "Reddit", url: "https://www.reddit.com/"),
        Site(name: "Vimeo", url: "https://vimeo.com/"),
        Site(name: "Pinterest", url: "https://www.pinterest.com/"),
        Site(name: "Dailymotion", url: "https://www.dailymotion.com/"),
        Site(name: "Twitch", url: "https://m.twitch.tv/"),
        Site(name: "Threads", url: "https://www.threads.net/"),
        Site(name: "Snapchat", url: "https://www.snapchat.com/spotlight"),
    ]

    /// The site a page belongs to, for what the Browser keeps per site (ads, translation): its host without
    /// "www." and "m.".
    static func key(of url: URL?) -> String {
        var host = url?.host()?.lowercased() ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasPrefix("m.") { host.removeFirst(2) }
        return host
    }

    /// What was typed as a site's address, as a web address: https:// added when missing. Nil when it isn't a
    /// plain http(s) address with a dotted host.
    static func address(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let full = text.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*://", options: .regularExpression) == nil ? "https://" + text : text
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return url
    }

    /// A name for a site the user didn't name: "news.example.com" → "Example".
    static func defaultName(_ url: String) -> String {
        let parts = key(of: URL(string: url)).split(separator: ".")
        let core = parts.count >= 2 ? parts[parts.count - 2] : parts.first ?? ""
        return core.prefix(1).uppercased() + core.dropFirst()
    }

    /// A short name from a page's title, for "Add to start page": the part that is the site's name
    /// ("TikTok - Make Your Day" → "TikTok"), else the first part when it is short, else the site's name.
    static func suggestedName(title: String, url: String) -> String {
        let parts = title.split(separator: #/\s+[-|–—·:]\s+/#)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let site = defaultName(url)
        return parts.first { $0.caseInsensitiveCompare(site) == .orderedSame }
            ?? parts.first.flatMap { $0.count <= 30 ? $0 : nil }
            ?? site
    }
}
