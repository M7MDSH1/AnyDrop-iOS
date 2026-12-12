import AVFoundation
import SwiftUI
import UIKit

/// A download that is waiting, running, paused or failed.
@Observable
final class Job: Identifiable {
    enum State: Equatable {
        case waiting, downloading, joining, paused
        case failed(String)
    }

    /// What AnyDrop keeps of a download that hasn't finished, so it can go on after AnyDrop was closed.
    struct Saved: Codable {
        let id: String
        let link: String
        let title: String
        let choice: Choice
        let item: Int?
        let voice: String?
        let subtitles: String?
        let destination: DownloadDestination?
    }

    let id: String
    let link: String
    let title: String
    let choice: Choice
    /// Which video of [link]'s playlist or post, when it has several.
    let item: Int?
    /// The language of its sound, and of the subtitles kept with it (Settings › Media).
    let voice: String?
    let subtitles: String?
    let destination: DownloadDestination
    var state = State.waiting
    var bytes: Int64 = 0
    var total: Int64?

    init(link: String, title: String, choice: Choice, item: Int? = nil, voice: String? = nil, subtitles: String? = nil,
         id: String = UUID().uuidString, destination: DownloadDestination = .current) {
        self.id = id
        self.link = link
        self.title = title
        self.choice = choice
        self.item = item
        self.voice = voice
        self.subtitles = subtitles
        self.destination = destination
    }

    /// One kept from before AnyDrop was closed: paused, to go on from where it stopped.
    convenience init(_ saved: Saved) {
        self.init(link: saved.link, title: saved.title, choice: saved.choice, item: saved.item, voice: saved.voice,
                  subtitles: saved.subtitles, id: saved.id, destination: saved.destination ?? .anyDrop)
        state = .paused
    }

    var saved: Saved {
        Saved(id: id, link: link, title: title, choice: choice, item: item, voice: voice, subtitles: subtitles,
              destination: destination)
    }
}

/// The app's state: the Deck's link and what it offers, the downloads, and the library.
@MainActor @Observable
final class Store {
    static let shared = Store(backgroundDownloads: BackgroundDownloader())

    enum Screen: Hashable { case deck, browser, library, audio, settings }

    enum Lookup {
        case none
        /// A link being looked up, or words being searched for on YouTube.
        case looking(String)
        case found(Found)
        case failed(link: String, message: String)
    }

    /// A video that is in the library already, waiting for Replace, Download anyway or Cancel.
    struct Duplicate {
        let choice: Choice
        let found: Found
        /// Its copies in the library, oldest first.
        let copies: [URL]
    }

    /// Finished files go in Documents, so they also show in the Files app (On My iPhone › AnyDrop).
    static let folder = URL.documentsDirectory

    var screen = Screen.deck
    var link = ""
    var lookup = Lookup.none
    var jobs: [Job] = []
    var duplicate: Duplicate?
    /// The voice and subtitles picked for the link looked up (Settings › Media); nil is its usual voice, and
    /// no subtitles.
    var voice: String?
    var subtitleLanguage: String?
    var library: [URL] = []
    let photos = PhotoExports()
    /// The Audio tab's playlists, in the order they were made.
    private(set) var playlists: [Playlist] = []
    @ObservationIgnored private var running: (job: Job, task: Task<Void, Never>)?
    @ObservationIgnored private let backgroundDownloads: BackgroundDownloader?
    @ObservationIgnored private var native: (job: Job, task: URLSessionDownloadTask, pausing: Bool)?
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private var active = false

    init(backgroundDownloads: BackgroundDownloader? = nil) {
        self.backgroundDownloads = backgroundDownloads
        // Restore the queue first, so callbacks from an earlier process have jobs to match.
        playlists = UserDefaults.standard.data(forKey: "playlists")
            .flatMap { try? JSONDecoder().decode([Playlist].self, from: $0) } ?? []
        photos.libraryChanged = { [weak self] in self?.reloadLibrary() }
        restoreQueue()
    }

    private func restoreQueue() {
        let saved = PrivateState.load([Job.Saved].self, .downloads) ?? []
        guard !PrivateState.unreadable.contains(.downloads) else { return }
        jobs = saved.map { Job($0) } + jobs.filter { job in !saved.contains { $0.id == job.id } }
        Downloader.discardAll(but: Set(jobs.map(\.id)))
        if let backgroundDownloads {
            restoring = true
            reloadLibrary()
            let completed = Set(library.compactMap { FileTags.get(BackgroundDownloader.jobTag, of: $0) })
                .union(photos.completedDownloads.map(\.id))
            jobs.removeAll { completed.contains($0.id) }
            backgroundDownloads.receive = { [weak self] task, event in self?.receive(task, event: event) }
            Task { await restoreBackgroundDownloads(backgroundDownloads) }
        }
    }

    /// The Android app's rule: words search YouTube; a link, a magnet or a host name ("example.org",
    /// "youtube.com/watch?v=…") is looked up.
    nonisolated static func isSearch(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("://"), text.firstMatch(of: #/^[A-Za-z][A-Za-z0-9+.\-]*:/#) == nil else { return false }
        return text.wholeMatch(of: #/[\-\p{L}\p{N}]+(\.[\-\p{L}\p{N}]+)+(/\S*)?/#) == nil
    }

    /// Looks up a pasted, typed or shared link, or searches YouTube for words. [playlist] lists the playlist
    /// a video's link names, instead of the video.
    func look(_ text: String, playlist: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let searching = Self.isSearch(text)
        // A link in other words: "look at this https://…".
        let candidate = searching ? text : text.firstMatch(of: #/https?://\S+/#).map { String($0.output) } ?? text
        let link = !searching && URLComponents(string: candidate)?.scheme == nil ? "https://" + candidate : candidate
        guard searching ? link.utf8.count <= 2048 : WebLink.parse(link) != nil else {
            lookup = .failed(link: candidate, message: URLError(.badURL).localizedDescription)
            return
        }
        self.link = link
        lookup = .looking(link)
        voice = nil
        subtitleLanguage = nil
        Task {
            let result: Lookup
            do {
                if searching {
                    let found = try await Downloader.search(link)
                    result = found.entries.isEmpty
                        ? .failed(link: link, message: String(localized: "No YouTube results for “\(link)”."))
                        : .found(found)
                } else if self.backgroundDownloads != nil, let url = BackgroundDownloader.directURL(link),
                          Subtitles.isFile(url) {
                    // A standalone subtitle is a file, rather than a video with selectable tracks.
                    result = .found(Found(link: link, title: url.deletingPathExtension().lastPathComponent,
                                          thumbnail: nil, choices: [.best(upTo: 0)]))
                } else {
                    // The Browser's sign-ins, for sites that only show a video to signed-in people.
                    let cookies = await SignIns.cookies(for: link)
                    result = .found(try await Downloader.lookup(link, cookies: cookies, playlist: playlist))
                }
            } catch {
                if !searching, self.backgroundDownloads != nil, let url = BackgroundDownloader.directURL(link) {
                    // Some file servers allow a GET even when yt-dlp's probe fails.
                    result = .found(Found(link: link, title: url.deletingPathExtension().lastPathComponent,
                                          thumbnail: nil, choices: [.best(upTo: 0)]))
                } else {
                    result = .failed(link: link, message: error.localizedDescription)
                }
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

    /// Downloads a choice of a looked-up link. A video that is in the library already asks first.
    func download(_ choice: Choice, of found: Found) {
        let existing = choice.isAudio ? [] : copies(of: found.link)
        if existing.isEmpty {
            start(job(choice, of: found))
        } else {
            duplicate = Duplicate(choice: choice, found: found, copies: existing)
        }
    }

    /// Replace: the oldest copy goes, and the video downloads again.
    func replace(_ duplicate: Duplicate) {
        if let oldest = duplicate.copies.first { delete(oldest) }
        downloadAgain(duplicate)
    }

    /// Download anyway: one more copy, under a new name.
    func downloadAgain(_ duplicate: Duplicate) {
        start(job(duplicate.choice, of: duplicate.found))
    }

    /// A download of [choice], in the voice and with the subtitles picked.
    private func job(_ choice: Choice, of found: Found) -> Job {
        Job(link: found.link, title: found.title, choice: choice, voice: voice,
            subtitles: choice.isAudio ? nil : subtitleLanguage)
    }

    /// Downloads videos picked from a playlist, a post or a search, as videos or as their sound.
    func download(_ entries: [Entry], of found: Found, sound: Bool) {
        let choice = sound ? Choice.sound : .best(upTo: UserDefaults.standard.integer(forKey: "maxHeight"))
        for entry in entries {
            // Search results and playlists give each video's own link; a post's videos are its items.
            jobs.append(Job(link: entry.url ?? found.link, title: entry.title, choice: choice,
                            item: entry.url == nil ? entry.item : nil))
        }
        lookup = .none
        link = ""
        runNext()
    }

    private func start(_ job: Job) {
        jobs.append(job)
        lookup = .none
        link = ""
        runNext()
    }

    /// The library's videos from [link] itself (not from one of its items), oldest first.
    private func copies(of link: String) -> [URL] {
        let fingerprint = FileTags.fingerprint(link)
        return library.reversed().filter {
            isVideo($0) && FileTags.get(FileTags.source, of: $0) == fingerprint && FileTags.get(FileTags.item, of: $0) == nil
        }
    }

    /// Stops a download and keeps what it has, to go on later, also after AnyDrop was closed.
    func pause(_ job: Job) {
        job.state = .paused
        if let transfer = native, transfer.job === job, !transfer.pausing {
            native?.pausing = true
            Task {
                let data = await transfer.task.cancelByProducingResumeData()
                guard native?.task.taskIdentifier == transfer.task.taskIdentifier else { return }
                if jobs.contains(where: { $0 === job }) { backgroundDownloads?.keepResumeData(data, for: job.id) }
                native = nil
                runNext()
            }
        } else if running?.job === job {
            running?.task.cancel()
            Task { await Downloader.cancel(job.id) }
        }
        runNext()
    }

    /// Goes on with a paused or failed download from where it stopped.
    func resume(_ job: Job) {
        job.state = .waiting
        runNext()
    }

    func pauseAll() {
        for job in jobs where job.state == .waiting || job.state == .downloading { pause(job) }
    }

    func resumeAll() {
        for job in jobs where job.state == .paused { resume(job) }
    }

    /// Takes a paused or failed download off the list, and what it had with it.
    func remove(_ job: Job) {
        jobs.removeAll { $0 === job }
        Downloader.discard(job.id)
        backgroundDownloads?.discard(job.id)
        runNext()
    }

    private func runNext() {
        // Persist the job before giving it to the system's downloader.
        guard !PrivateState.unreadable.contains(.downloads) else { return }
        PrivateState.save(jobs.map(\.saved), .downloads)
        if running == nil, native == nil, !restoring, active || backgroundDownloads == nil,
           let job = jobs.first(where: { $0.state == .waiting }) {
            if let backgroundDownloads, let url = nativeURL(for: job) {
                let task = backgroundDownloads.makeTask(for: url, id: job.id)
                native = (job, task, false)
                job.state = .downloading
                task.resume()
            } else {
                runLegacy(job)
            }
        }
        // The original engine still needs the app to be running.
        UIApplication.shared.isIdleTimerDisabled = running != nil
    }

    func setActive(_ active: Bool) {
        self.active = active
        if active {
            if PrivateState.unreadable.contains(.downloads) { restoreQueue() }
            reloadLibrary()
            runNext()
        }
        photos.setActive(active)
    }

    func handleBackgroundEvents(completion: @escaping () -> Void) {
        backgroundDownloads?.handleEvents(completion: completion)
    }

    private func nativeURL(for job: Job) -> URL? {
        guard !job.choice.isAudio, job.item == nil, job.voice == nil, job.subtitles == nil,
              !Downloader.hasWork(job.id), let url = BackgroundDownloader.directURL(job.link),
              Subtitles.isFile(url) || !SignIns.hasKnownCookies(for: url) else { return nil }
        return url
    }

    private func restoreBackgroundDownloads(_ backgroundDownloads: BackgroundDownloader) async {
        for task in await backgroundDownloads.pendingTasks() where task.state == .running || task.state == .suspended {
            guard native == nil, let job = jobs.first(where: { $0.id == task.taskDescription }) else {
                task.cancel()
                continue
            }
            native = (job, task, false)
            job.state = .downloading
            job.bytes = task.countOfBytesReceived
            if task.countOfBytesExpectedToReceive > 0 { job.total = task.countOfBytesExpectedToReceive }
            if task.state == .suspended { task.resume() }
        }
        restoring = false
        runNext()
    }

    private func receive(_ task: URLSessionTask, event: BackgroundDownloader.Event) {
        guard let id = task.taskDescription, let job = jobs.first(where: { $0.id == id }) else { return }
        let current = native?.task.taskIdentifier == task.taskIdentifier
        // A completed task can be missing from allTasks while its delegate events are still pending.
        guard current || (native?.job !== job && running?.job !== job && job.state == .paused) else { return }
        switch event {
        case let .progress(bytes, total):
            guard current, native?.pausing != true else { return }
            job.bytes = bytes
            job.total = total
            return
        case let .file(location):
            do {
                let ext = URL(string: job.link)?.pathExtension.lowercased() ?? ""
                FileTags.set(BackgroundDownloader.jobTag, job.id, on: location)
                FileTags.set(FileTags.source, job.link, on: location)
                FileTags.set(FileTags.page, job.link, on: location)
                let output = Downloader.destination(for: job.title, ext: ext, in: Self.folder)
                if isVideo(output) { FileTags.completedVideo(location, id: id, destination: job.destination) }
                try FileManager.default.moveItem(at: location, to: output)
                jobs.removeAll { $0 === job }
                reloadLibrary()
            } catch {
                job.state = .failed(error.localizedDescription)
            }
        case let .failure(error):
            guard !current || native?.pausing != true else { return }
            let code = (error as? URLError)?.code
            if code == .cancelled {
                if current, job.state != .waiting { job.state = .paused }
            } else if current, active, URL(string: job.link).map(Subtitles.isFile) != true,
                      code == .badServerResponse || code == .cannotDecodeContentData || code == .userAuthenticationRequired {
                // Cookies and site-specific requests are still the legacy engine's responsibility.
                native = nil
                runLegacy(job)
                UIApplication.shared.isIdleTimerDisabled = true
                return
            } else {
                job.state = .failed(error.localizedDescription)
            }
        }
        // A cancellation callback can arrive after resume data has been saved.
        if !current, case let .failure(error) = event, (error as? URLError)?.code == .cancelled { return }
        backgroundDownloads?.discard(id)
        if current { native = nil }
        runNext()
    }

    private func runLegacy(_ job: Job) {
        running = (job, Task { await run(job) })
    }

    private func run(_ job: Job) async {
        job.state = .downloading
        let watcher = Task {
            while !Task.isCancelled {
                let (bytes, total) = await Downloader.progress(of: job.id)
                // 0 once it has stopped: a paused one keeps showing how far it got.
                if bytes > 0 {
                    job.bytes = bytes
                    job.total = total
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        let cookies = await SignIns.cookies(for: job.link)
        do {
            _ = try await Downloader.download(job.link, job.choice, title: job.title, into: Self.folder, id: job.id,
                                              item: job.item, cookies: cookies, voice: job.voice,
                                              subtitles: job.subtitles, keepPartial: true, location: job.destination) {
                job.state = .joining
            }
            jobs.removeAll { $0 === job }
            reloadLibrary()
        } catch {
            if Task.isCancelled || (error as? DownloadError)?.cancelled == true {
                // Paused, and maybe resumed already: it keeps what it has.
                if job.state != .waiting { job.state = .paused }
            } else {
                // Retry goes on from what it has too.
                job.state = .failed(error.localizedDescription)
            }
        }
        watcher.cancel()
        running = nil
        runNext()
    }

    /// Reads the library from Documents again: files can also come and go in the Files app.
    func reloadLibrary() {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        let dated = files.compactMap { file -> (URL, Date)? in
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            FileTags.protectLinks(on: file)
            return (file, values.creationDate ?? .distantPast)
        }
        library = dated.sorted { $0.1 > $1.1 }.map { $0.0 }
        photos.sync(with: library)
    }

    func delete(_ file: URL) {
        Subtitles.forget(file)
        try? FileManager.default.removeItem(at: file)
        // Like the Android app: a song that goes leaves its playlists too.
        for index in playlists.indices { playlists[index].songs.removeAll { $0 == file.lastPathComponent } }
        savePlaylists()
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
        // A renamed song stays in its playlists.
        for index in playlists.indices {
            playlists[index].songs = playlists[index].songs.map { $0 == file.lastPathComponent ? renamed.lastPathComponent : $0 }
        }
        savePlaylists()
        reloadLibrary()
    }

    /// Saves a video's sound next to it as "Title.m4a", for the Audio tab. False when that sound is there already.
    func saveSound(of video: URL) async throws -> Bool {
        let sound = video.deletingPathExtension().appendingPathExtension("m4a")
        guard !FileManager.default.fileExists(atPath: sound.path) else { return false }
        // Made elsewhere first, so a half-made file never shows in the library.
        let temporary = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        try await Joiner.sound(of: video, into: temporary)
        do {
            try FileManager.default.moveItem(at: temporary, to: sound)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw DownloadError(message: String(localized: "Couldn't save the sound."))
        }
        reloadLibrary()
        return true
    }

    // MARK: Playlists

    /// The songs of [playlist] that are still in the library, in the order they were added.
    func songs(in playlist: Playlist) -> [URL] {
        playlist.songs.compactMap { name in library.first { $0.lastPathComponent == name } }
    }

    /// A new playlist named [name] (trimmed, 40 characters at most), with [songs] in it; nil without a name.
    @discardableResult
    func newPlaylist(_ name: String, with songs: [URL] = []) -> Playlist? {
        let name = Playlist.name(name)
        guard !name.isEmpty else { return nil }
        playlists.append(Playlist(name: name, songs: []))
        savePlaylists()
        add(songs, to: playlists[playlists.count - 1].id)
        return playlists.last
    }

    func renamePlaylist(_ id: Playlist.ID, to name: String) {
        let name = Playlist.name(name)
        guard !name.isEmpty, let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = name
        savePlaylists()
    }

    /// Deletes a playlist; its songs stay in Audio.
    func deletePlaylist(_ id: Playlist.ID) {
        playlists.removeAll { $0.id == id }
        savePlaylists()
    }

    /// Adds [songs] at the end of a playlist, but not those in it already.
    func add(_ songs: [URL], to id: Playlist.ID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        for song in songs where !playlists[index].songs.contains(song.lastPathComponent) {
            playlists[index].songs.append(song.lastPathComponent)
        }
        savePlaylists()
    }

    func remove(_ song: URL, from id: Playlist.ID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].songs.removeAll { $0 == song.lastPathComponent }
        savePlaylists()
    }

    private func savePlaylists() {
        UserDefaults.standard.set(try? JSONEncoder().encode(playlists), forKey: "playlists")
    }
}

/// A playlist of the Audio tab: songs (files in the library, by name) in the order they were added.
struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var songs: [String]

    /// A name as typed: trimmed, 40 characters at most, as in the Android app.
    static func name(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }
}
