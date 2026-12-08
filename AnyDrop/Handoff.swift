import Foundation

/// How a link reaches the app from outside (Shortcuts, a web page, another app):
/// anydrop://add?url=<the link, percent-encoded>.
enum Handoff {
    static func url(for link: String) -> URL? {
        // Everything else is encoded, so the link's own ?, & and = survive the trip.
        link.addingPercentEncoding(withAllowedCharacters: .urlUnreserved).flatMap { URL(string: "anydrop://add?url=\($0)") }
    }

    static func link(from url: URL) -> String? {
        guard url.scheme == "anydrop" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
    }
}

extension CharacterSet {
    /// Letters, digits and -._~ in ASCII: the only characters a URL never needs encoded.
    static let urlUnreserved = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
}
