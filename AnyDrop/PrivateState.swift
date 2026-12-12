import Foundation

/// URL-bearing state must resume after first unlock, including when a background transfer finishes.
@MainActor
enum PrivateState {
    enum Key: String { case downloads, browserTabs, browserHistory, browserSites }
    private(set) static var unreadable = Set<Key>()
    private static var directory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("PrivateState", isDirectory: true)
    }

    static func load<T: Codable>(_ type: T.Type, _ key: Key) -> T? {
        do {
            let data: Data
            do {
                data = try Data(contentsOf: directory.appendingPathComponent(key.rawValue))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                guard let legacy = UserDefaults.standard.data(forKey: key.rawValue) else {
                    unreadable.remove(key)
                    return nil
                }
                data = legacy
            }
            let value = try JSONDecoder().decode(type, from: data)
            unreadable.remove(key)
            if UserDefaults.standard.object(forKey: key.rawValue) != nil { try? store(data, key) }
            return value
        } catch {
            unreadable.insert(key)
            return nil
        }
    }

    static func save(_ value: some Encodable, _ key: Key) {
        guard !unreadable.contains(key), let data = try? JSONEncoder().encode(value) else { return }
        try? store(data, key)
    }

    private static func store(_ data: Data, _ key: Key) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try data.write(to: folder.appendingPathComponent(key.rawValue),
                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        UserDefaults.standard.removeObject(forKey: key.rawValue)
    }
}
