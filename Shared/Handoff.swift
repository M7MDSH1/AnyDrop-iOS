import Foundation

/// How a link reaches the app from outside (AnyDrop in the share sheet, Shortcuts, a web page):
/// anydrop://add?url=<the link, percent-encoded>.
enum Handoff {
    private static let plain = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    static func url(for link: String) -> URL? {
        // Everything else is encoded, so the link's own ?, & and = survive the trip.
        link.addingPercentEncoding(withAllowedCharacters: plain).flatMap { URL(string: "anydrop://add?url=\($0)") }
    }

    static func link(from url: URL) -> String? {
        guard url.scheme == "anydrop" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
    }
}
