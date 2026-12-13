import Foundation

/// AnyDrop for iPhone's releases on GitHub, checked the Android app's way (UpdateRepository.kt). An iPhone
/// can't install a release from inside the app, so a newer one opens its page.
enum Releases {
    struct Release: Codable, Equatable {
        let version: String
        let page: URL
    }

    private static let list = URL(string: "https://api.github.com/repos/M7MDSH1/AnyDrop-iOS/releases?per_page=5")!

    /// The newest release, pre-releases included: every iPhone release is one so far.
    static func latest(version: String) async throws -> Release? {
        var request = URLRequest(url: list, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AnyDrop/\(version) (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try release(from: data)
    }

    static func isReleasePage(_ url: URL) -> Bool {
        guard let valid = WebLink.parse(url.absoluteString), valid.scheme == "https",
              valid.host?.lowercased() == "github.com", valid.port == nil, valid.query == nil,
              valid.fragment == nil else { return false }
        let path = valid.pathComponents
        return path.count == 6 && Array(path.prefix(5)) == ["/", "M7MDSH1", "AnyDrop-iOS", "releases", "tag"]
    }

    /// The first release in GitHub's list that isn't a draft.
    static func release(from data: Data) throws -> Release? {
        struct Item: Decodable {
            let tagName: String
            let htmlUrl: URL
            let draft: Bool
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let item = try decoder.decode([Item].self, from: data).first(where: { !$0.draft }), isReleasePage(item.htmlUrl) else { return nil }
        return Release(version: item.tagName.hasPrefix("v") ? String(item.tagName.dropFirst()) : item.tagName,
                       page: item.htmlUrl)
    }

    /// Whether [latest] is a later version than [current]: a "v" and anything after "-" don't count, and the
    /// parts compare as numbers (0.10 is after 0.9).
    static func isNewer(_ latest: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int] {
            var version = Substring(version)
            if version.hasPrefix("v") { version = version.dropFirst() }
            if let dash = version.firstIndex(of: "-") { version = version[..<dash] }
            return version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        }
        let new = parts(latest), old = parts(current)
        for index in 0..<max(new.count, old.count) {
            let one = index < new.count ? new[index] : 0, other = index < old.count ? old[index] : 0
            if one != other { return one > other }
        }
        return false
    }
}

/// Settings › Updates, and the offer of a newer version when AnyDrop starts.
@MainActor @Observable
final class Updates {
    enum Status: Equatable {
        case idle, checking, upToDate, failed
        case available(Releases.Release)
    }

    private(set) var status = Status.idle
    /// A newer version to offer, when AnyDrop starts.
    var offer: Releases.Release?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// Check for updates, in Settings.
    func check() async {
        status = .checking
        do {
            let release = try await Releases.latest(version: version)
            keep(release)
            if let release, Releases.isNewer(release.version, than: version) {
                status = .available(release)
            } else {
                status = .upToDate
            }
        } catch {
            status = .failed
        }
    }

    /// When AnyDrop starts: GitHub is asked at most every 6 hours, and a newer version is offered unless it
    /// was skipped, or put off within the last day.
    func checkAtStart() async {
        let defaults = UserDefaults.standard
        var release = (defaults.data(forKey: "updateRelease")).flatMap { try? JSONDecoder().decode(Releases.Release.self, from: $0) }
        if Date.now.timeIntervalSince1970 - defaults.double(forKey: "updateChecked") > 6 * 3600,
           let latest = try? await Releases.latest(version: version) {
            release = latest
            keep(latest)
        }
        guard let release, Releases.isReleasePage(release.page), Releases.isNewer(release.version, than: version) else { return }
        status = .available(release)
        let putOff = defaults.string(forKey: "updateLater") == release.version
            && defaults.double(forKey: "updateLaterUntil") > Date.now.timeIntervalSince1970
        if defaults.string(forKey: "updateSkipped") != release.version, !putOff { offer = release }
    }

    /// Later: not offered again for a day.
    func later(_ release: Releases.Release) {
        UserDefaults.standard.set(release.version, forKey: "updateLater")
        UserDefaults.standard.set(Date.now.timeIntervalSince1970 + 24 * 3600, forKey: "updateLaterUntil")
    }

    /// Skip: this version isn't offered again when AnyDrop starts.
    func skip(_ release: Releases.Release) {
        UserDefaults.standard.set(release.version, forKey: "updateSkipped")
    }

    private func keep(_ release: Releases.Release?) {
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "updateChecked")
        UserDefaults.standard.set(release.flatMap { try? JSONEncoder().encode($0) }, forKey: "updateRelease")
    }
}
