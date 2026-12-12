import Foundation

/// How a link reaches the app from outside (Shortcuts, a web page, another app):
/// anydrop://add?url=<the link, percent-encoded>.
enum Handoff {
    static func url(for link: String) -> URL? {
        // Everything else is encoded, so the link's own ?, & and = survive the trip.
        guard WebLink.parse(link) != nil else { return nil }
        return link.addingPercentEncoding(withAllowedCharacters: .urlUnreserved).flatMap { URL(string: "anydrop://add?url=\($0)") }
    }

    static func link(from url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "anydrop", parts.host?.lowercased() == "add",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.path.isEmpty,
              parts.fragment == nil, let items = parts.queryItems, items.count == 1,
              items[0].name == "url", let value = items[0].value, WebLink.parse(value) != nil else { return nil }
        return value
    }
}

extension CharacterSet {
    /// Letters, digits and -._~ in ASCII: the only characters a URL never needs encoded.
    static let urlUnreserved = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
}
