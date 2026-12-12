import Foundation

enum WebLink {
    static func parse(_ text: String) -> URL? {
        guard text.utf8.count <= 8192, !text.contains("\\"),
              text.rangeOfCharacter(from: .controlCharacters) == nil,
              let parts = URLComponents(string: text),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return parts.url
    }
}
