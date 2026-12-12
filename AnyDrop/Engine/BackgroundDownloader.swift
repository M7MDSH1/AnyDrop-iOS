import Foundation

/// A single URLSession shared by the Deck and the app delegate. Its identifier is stable across launches.
@MainActor
final class BackgroundDownloader: NSObject, URLSessionDownloadDelegate {
    static let identifier = (Bundle.main.bundleIdentifier ?? "com.anydrop.app") + ".background-downloads"
    nonisolated static let jobTag = "background-job"

    enum Event {
        case progress(bytes: Int64, total: Int64?)
        case file(URL)
        case failure(Error)
    }

    let configuration: URLSessionConfiguration
    private let resumeFolder: URL
    // The completion event is synchronous because URLSession deletes its temporary file on delegate return.
    var receive: ((URLSessionTask, Event) -> Void)?
    private var systemCompletions: [() -> Void] = []
    private lazy var session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)

    override convenience init() {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        self.init(configuration: configuration, resumeFolder: URL.applicationSupportDirectory
            .appendingPathComponent("DownloadResume", isDirectory: true))
    }

    init(configuration: URLSessionConfiguration, resumeFolder: URL) {
        self.configuration = configuration
        self.resumeFolder = resumeFolder
        super.init()
        if FileManager.default.fileExists(atPath: resumeFolder.path) {
            try? excludeResumeFolderFromBackup()
        }
    }

    private func excludeResumeFolderFromBackup() throws {
        var folder = resumeFolder
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
    }

    static func directURL(_ link: String) -> URL? {
        guard let url = WebLink.parse(link), url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil,
              ["mp4", "mkv"].contains(url.pathExtension.lowercased()) || Subtitles.isFile(url) else { return nil }
        return url
    }

    func makeTask(for url: URL, id: String) -> URLSessionDownloadTask {
        let task: URLSessionDownloadTask
        if let resumeFile = resumeFile(for: id), let data = try? Data(contentsOf: resumeFile), !data.isEmpty {
            task = session.downloadTask(withResumeData: data)
            discard(id)
        } else {
            task = session.downloadTask(with: url)
        }
        task.taskDescription = id
        return task
    }

    func pendingTasks() async -> [URLSessionDownloadTask] {
        await session.allTasks.compactMap { $0 as? URLSessionDownloadTask }
    }

    func invalidate() {
        session.invalidateAndCancel()
    }

    func keepResumeData(_ data: Data?, for id: String) {
        guard let data, let url = resumeFile(for: id) else { return }
        do {
            try FileManager.default.createDirectory(at: resumeFolder, withIntermediateDirectories: true)
            try excludeResumeFolderFromBackup()
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: url, options: .atomic)
            #endif
        } catch {
            // Without resume data, retry starts a fresh request.
        }
    }

    func discard(_ id: String) {
        if let url = resumeFile(for: id) { try? FileManager.default.removeItem(at: url) }
    }

    private func resumeFile(for id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return resumeFolder.appendingPathComponent(id)
    }

    func handleEvents(completion: @escaping () -> Void) {
        systemCompletions.append(completion)
        _ = session
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        if max(totalBytesWritten, totalBytesExpectedToWrite) > 8 * 1024 * 1024 * 1024 {
            downloadTask.cancel()
            return
        }
        MainActor.assumeIsolated {
            receive?(downloadTask, .progress(bytes: totalBytesWritten,
                                             total: totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil))
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            do {
                if downloadTask.originalRequest?.url?.scheme == "https", downloadTask.response?.url?.scheme != "https" {
                    throw URLError(.secureConnectionFailed)
                }
                try Self.validate(downloadTask.response, file: location)
                receive?(downloadTask, .file(location))
            } catch {
                receive?(downloadTask, .failure(error))
            }
        }
    }

    nonisolated static func validate(_ response: URLResponse?, file: URL) throws {
        guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode),
              let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0, bytes <= 8 * 1024 * 1024 * 1024 else {
            throw URLError(.badServerResponse)
        }
        let mime = http.mimeType?.lowercased() ?? ""
        guard !["text/html", "application/xhtml+xml", "application/json",
                "application/dash+xml", "application/vnd.apple.mpegurl", "application/x-mpegurl"].contains(mime)
        else { throw URLError(.cannotDecodeContentData) }
        if http.statusCode == 200 {
            if http.value(forHTTPHeaderField: "Content-Encoding") == nil, http.expectedContentLength >= 0,
               http.expectedContentLength != Int64(bytes) { throw URLError(.badServerResponse) }
            return
        }
        if http.statusCode == 206,
           let range = http.value(forHTTPHeaderField: "Content-Range"),
           let total = range.split(separator: "/").last.flatMap({ Int($0) }), total == bytes { return }
        throw URLError(.badServerResponse)
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated { receive?(task, .failure(error)) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            let completions = systemCompletions
            systemCompletions.removeAll()
            for completion in completions { completion() }
        }
    }
}
