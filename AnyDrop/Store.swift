import AVFoundation
import SwiftUI
import UIKit

/// A download that is waiting, running, or failed. Finished downloads are files in the library.
@Observable
final class Job: Identifiable {
    enum State: Equatable {
        case waiting, downloading, joining
        case failed(String)
    }

    let id = UUID().uuidString
    let link: String
    let title: String
    let choice: Choice
    var state = State.waiting
    var bytes: Int64 = 0
    var total: Int64?

    init(link: String, title: String, choice: Choice) {
        self.link = link
        self.title = title
        self.choice = choice
    }
}

/// The app's state: the Deck's link and what it offers, the downloads, and the library.
@MainActor @Observable
final class Store {
    enum Screen: Hashable { case deck, browser, library, audio, settings }

    enum Lookup {
        case none
        case looking(String)
        case found(Found)
        case failed(link: String, message: String)
    }

    /// Finished files go in Documents, so they also show in the Files app (On My iPhone › AnyDrop).
    static let folder = URL.documentsDirectory

    var screen = Screen.deck
    var link = ""
    var lookup = Lookup.none
    var jobs: [Job] = []
    var library: [URL] = []
    @ObservationIgnored private var running: (job: Job, task: Task<Void, Never>)?

    /// Looks up a pasted, typed or shared link.
    func look(_ text: String) {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        self.link = link
        lookup = .looking(link)
        Task {
            let result: Lookup
            do {
                result = .found(try await Downloader.lookup(link))
            } catch {
                result = .failed(link: link, message: error.localizedDescription)
            }
            // Unless another link was asked for meanwhile.
            if case .looking(link) = self.lookup { self.lookup = result }
        }
    }

    /// anydrop://add?url=<link>, from another app or a Shortcut.
    func open(_ url: URL) {
        guard let link = Handoff.link(from: url) else { return }
        screen = .deck
        look(link)
    }

    func download(_ choice: Choice, of found: Found) {
        jobs.append(Job(link: found.link, title: found.title, choice: choice))
        lookup = .none
        link = ""
        runNext()
    }

    func cancel(_ job: Job) {
        if running?.job === job {
            running?.task.cancel()
            Task { await Downloader.cancel(job.id) }
        } else {
            jobs.removeAll { $0 === job }
        }
    }

    func retry(_ job: Job) {
        job.state = .waiting
        runNext()
    }

    private func runNext() {
        if running == nil, let job = jobs.first(where: { $0.state == .waiting }) {
            running = (job, Task { await run(job) })
        }
        // iOS pauses apps soon after they leave the screen, so the screen stays on while downloading.
        UIApplication.shared.isIdleTimerDisabled = running != nil
    }

    private func run(_ job: Job) async {
        job.state = .downloading
        let watcher = Task {
            while !Task.isCancelled {
                let (bytes, total) = await Downloader.progress(of: job.id)
                job.bytes = bytes
                job.total = total
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        do {
            _ = try await Downloader.download(job.link, job.choice, title: job.title, into: Self.folder, id: job.id) {
                job.state = .joining
            }
            jobs.removeAll { $0 === job }
            reloadLibrary()
        } catch {
            if Task.isCancelled || (error as? DownloadError)?.cancelled == true {
                jobs.removeAll { $0 === job }
            } else {
                job.state = .failed(error.localizedDescription)
            }
        }
        watcher.cancel()
        running = nil
        runNext()
    }

    /// Reads the library from Documents again: files can also come and go in the Files app.
    func reloadLibrary() {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        let dated = files.compactMap { file -> (URL, Date)? in
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            return (file, values.creationDate ?? .distantPast)
        }
        library = dated.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    func delete(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
        reloadLibrary()
    }

    /// Gives a file a name the person typed; it keeps its type and stays in the folder.
    func rename(_ file: URL, to text: String) throws {
        let name = Downloader.fileName(from: text)
        guard !name.isEmpty else { throw DownloadError(message: String(localized: "Type a name for the file.")) }
        let renamed = file.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(file.pathExtension)
        guard renamed != file else { return }
        guard !FileManager.default.fileExists(atPath: renamed.path) else {
            throw DownloadError(message: String(localized: "A file with that name already exists."))
        }
        do {
            try FileManager.default.moveItem(at: file, to: renamed)
        } catch {
            throw DownloadError(message: String(localized: "Couldn't rename this file."))
        }
        reloadLibrary()
    }

    /// Saves a video's sound next to it as "Title.m4a", for the Audio tab. False when that sound is there already.
    func saveSound(of video: URL) async throws -> Bool {
        let sound = video.deletingPathExtension().appendingPathExtension("m4a")
        guard !FileManager.default.fileExists(atPath: sound.path) else { return false }
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: video), presetName: AVAssetExportPresetAppleM4A) else {
            throw DownloadError(message: String(localized: "Couldn't save the sound."))
        }
        // Made elsewhere first, so a half-made file never shows in the library.
        let temporary = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        do {
            try await export.export(to: temporary, as: .m4a)
            try FileManager.default.moveItem(at: temporary, to: sound)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw DownloadError(message: String(localized: "Couldn't save the sound."))
        }
        reloadLibrary()
        return true
    }
}
