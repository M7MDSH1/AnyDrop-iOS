import AVFoundation
import MediaPlayer
import SwiftUI

/// The library's sounds as a song list and in playlists, played by the Jukebox, like the Android app's
/// Audio tab.
struct AudioView: View {
    enum Shelf: Hashable { case songs, playlists }

    /// A playlist being named: a new one (with the songs to put in it), or one being renamed.
    enum Naming: Equatable {
        case new([URL])
        case rename(Playlist.ID)
    }

    @Environment(Store.self) private var store
    @Environment(Jukebox.self) private var jukebox
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var query = ""
    @State private var shelf = Shelf.songs
    /// The playlist open in the Playlists view.
    @State private var open: Playlist.ID?
    /// Songs waiting for a playlist to go in.
    @State private var adding: [URL] = []
    @State private var choosing = false
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deletingPlaylist: Playlist?
    @State private var deletingSong: URL?
    @State private var notice: String?

    private var allSongs: [URL] { store.library.filter { !isVideo($0) && !isFileOnlyDownload($0) } }

    private var songs: [URL] { allSongs.filter(matches) }

    private var openPlaylist: Playlist? { store.playlists.first { $0.id == open } }

    /// Playlists whose name matches, or that have songs that do.
    private var shownPlaylists: [Playlist] {
        store.playlists.filter { query.isEmpty || $0.name.localizedStandardContains(query) || store.songs(in: $0).contains(where: matches) }
    }

    private var namingTitle: LocalizedStringKey {
        if case .rename? = naming { return "Rename" }
        return "New playlist"
    }

    private func matches(_ song: URL) -> Bool {
        query.isEmpty || title(of: song).localizedStandardContains(query)
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Show", selection: $shelf) {
                    Text("Songs").tag(Shelf.songs)
                    Text("Playlists").tag(Shelf.playlists)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if shelf == .songs {
                    rows(songs, in: nil)
                } else if let playlist = openPlaylist {
                    playlistRows(playlist)
                } else {
                    playlistsRows
                }
            }
            .scrollContentBackground(.hidden)
            .mediaExportPresentation()
            .background(.page)
            .overlay {
                if shelf == .songs, songs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "headphones")
                            .font(.largeTitle)
                            .foregroundStyle(.faint)
                            .accessibilityHidden(true)
                        Group {
                            if query.isEmpty {
                                Text("No sound yet.\nPick “Sound only” on the Deck, or Save sound from a video in the Library.")
                            } else {
                                Text("Nothing matches “\(query)”")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                        .multilineTextAlignment(.center)
                    }
                    .padding(32)
                }
            }
            .overlay(alignment: .bottom) {
                if let notice {
                    Text(notice)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: .capsule)
                        .padding(.bottom, 12)
                }
            }
            .task(id: notice) {
                guard notice != nil else { return }
                try? await Task.sleep(for: .seconds(3))
                notice = nil
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search songs…"))
            .navigationTitle("Audio")
            .navigationBarTitleDisplayMode(verticalSizeClass == .compact ? .inline : .automatic)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if jukebox.current != nil { NowPlayingBar() }
            }
            .confirmationDialog("Add to playlist", isPresented: $choosing, titleVisibility: .visible) {
                ForEach(store.playlists) { playlist in
                    Button(playlist.name) {
                        store.add(adding, to: playlist.id)
                        notice = String(localized: "Added to \(playlist.name)")
                    }
                }
                Button("New playlist") { ask(.new(adding)) }
                Button("Cancel", role: .cancel) {}
            }
            .alert(Text(namingTitle), isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("Name, e.g. Road trip", text: $name)
                Button("Cancel", role: .cancel) {}
                if case .rename(let id)? = naming {
                    Button("Save") { store.renamePlaylist(id, to: name) }
                } else if case .new(let songs)? = naming {
                    Button("Create") {
                        if let playlist = store.newPlaylist(name, with: songs), !songs.isEmpty {
                            notice = String(localized: "Added to \(playlist.name)")
                        }
                    }
                }
            }
            .alert("Delete playlist", isPresented: Binding(
                get: { deletingPlaylist != nil }, set: { if !$0 { deletingPlaylist = nil } }), presenting: deletingPlaylist) { playlist in
                Button("Delete playlist", role: .destructive) { store.deletePlaylist(playlist.id) }
                Button("Cancel", role: .cancel) {}
            } message: { playlist in
                Text("Delete “\(playlist.name)”? Its songs stay in Audio.")
            }
            .alert("Are you sure you want to delete this content?", isPresented: Binding(
                get: { deletingSong != nil }, set: { if !$0 { deletingSong = nil } }), presenting: deletingSong) { song in
                Button("Delete", role: .destructive) { store.delete(song) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    /// Songs to play, each with its ⋯ menu; [playlist] is the one open, if any.
    private func rows(_ list: [URL], in playlist: Playlist?) -> some View {
        ForEach(Array(list.enumerated()), id: \.element) { index, song in
            HStack(spacing: 4) {
                Button {
                    jukebox.play(list, from: index)
                } label: {
                    SongRow(file: song, current: song == jukebox.current)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(of: song))
                .accessibilityIdentifier("audio.song")
                Menu {
                    actions(for: song, in: playlist)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.muted)
                        .frame(width: 36, height: 40)
                        .contentShape(.rect)
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("audio.more.\(title(of: song))")
            }
            .contextMenu { actions(for: song, in: playlist) }
            .listRowBackground(Color.surface)
        }
    }

    @ViewBuilder private func actions(for song: URL, in playlist: Playlist?) -> some View {
        Button("Add to playlist", systemImage: "text.badge.plus") {
            adding = [song]
            choosing = true
        }
        if let playlist {
            Button("Remove from playlist", systemImage: "minus.circle") { store.remove(song, from: playlist.id) }
        }
        SaveToFilesActions(file: song)
        ShareLink(item: song)
        Button("Delete", systemImage: "trash", role: .destructive) { deletingSong = song }
    }

    /// The Playlists view: New playlist, then each playlist with how many songs it has.
    @ViewBuilder private var playlistsRows: some View {
        Button {
            ask(.new([]))
        } label: {
            Label("New playlist", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.tangerineText)
        }
        .accessibilityIdentifier("audio.newPlaylist")
        .listRowBackground(Color.surface)
        if store.playlists.isEmpty {
            Text("No playlists yet. Make one here, or add songs to one from a song's ⋯ menu.")
                .font(.subheadline)
                .foregroundStyle(.muted)
                .listRowBackground(Color.clear)
        }
        ForEach(shownPlaylists) { playlist in
            Button {
                open = playlist.id
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "music.note.list")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.tangerineText)
                        .frame(width: 40, height: 40)
                        .background(Color.tangerineSoft, in: .rect(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Label {
                            Text(store.songs(in: playlist).count, format: .number)
                        } icon: {
                            Image(systemName: "music.note")
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.faint)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("audio.playlist")
            .contextMenu { playlistActions(playlist) }
            // Not role: .destructive here: that hides the row before Delete is confirmed.
            .swipeActions {
                Button("Delete playlist", systemImage: "trash") { deletingPlaylist = playlist }
                    .tint(.red)
                Button("Rename", systemImage: "pencil") { rename(playlist) }
            }
            .listRowBackground(Color.surface)
        }
    }

    @ViewBuilder private func playlistActions(_ playlist: Playlist) -> some View {
        Button("Delete playlist", systemImage: "trash", role: .destructive) { deletingPlaylist = playlist }
        Button("Rename", systemImage: "pencil") { rename(playlist) }
    }

    private func rename(_ playlist: Playlist) {
        name = playlist.name
        naming = .rename(playlist.id)
    }

    /// An open playlist: back to Playlists, its name, Play all, and its songs in the order they were added.
    @ViewBuilder private func playlistRows(_ playlist: Playlist) -> some View {
        let list = store.songs(in: playlist).filter(matches)
        VStack(alignment: .leading, spacing: 10) {
            Button("Playlists", systemImage: "chevron.backward") { open = nil }
                .buttonStyle(.borderless)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("audio.playlists.back")
            Text(playlist.name)
                .font(.title2.weight(.bold))
                .accessibilityIdentifier("audio.playlist.name")
            HStack {
                Label {
                    Text(list.count, format: .number)
                } icon: {
                    Image(systemName: "music.note")
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.muted)
                Spacer()
                Button("Play all", systemImage: "play.fill") { jukebox.play(list, from: 0) }
                    .buttonStyle(.pill(.tonal, small: true))
                    .disabled(list.isEmpty)
            }
        }
        .listRowBackground(Color.clear)
        if list.isEmpty {
            Text("Nothing in this playlist yet. Add songs from a song's ⋯ menu.")
                .font(.subheadline)
                .foregroundStyle(.muted)
                .listRowBackground(Color.clear)
        }
        rows(list, in: playlist)
    }

    private func ask(_ question: Naming) {
        name = ""
        naming = question
    }
}

func title(of file: URL) -> String {
    file.deletingPathExtension().lastPathComponent
}

/// One song: a note (tangerine when it's the one playing), its name, length and size.
private struct SongRow: View {
    let file: URL
    let current: Bool
    @State private var info = MediaInfo()

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: current ? "speaker.wave.2.fill" : "music.note")
                .font(.body.weight(.semibold))
                .foregroundStyle(current ? Color.tangerineText : Color.faint)
                .frame(width: 40, height: 40)
                .background(current ? Color.tangerineSoft : Color.field, in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(of: file))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(current ? Color.tangerineText : Color.primary)
                    .lineLimit(1)
                Text([info.length, info.size].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.muted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .task(id: file) { info = await MediaInfo(file) }
    }
}

/// The song playing: its progress, Previous, Play/Pause, Next, and shuffle, repeat and the sleep timer.
private struct NowPlayingBar: View {
    @Environment(Jukebox.self) private var jukebox
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showsQueue = false

    var body: some View {
        @Bindable var jukebox = jukebox
        VStack(spacing: verticalSizeClass == .compact ? 4 : 10) {
            ProgressView(value: min(jukebox.elapsed, jukebox.duration), total: max(jukebox.duration, 0.01))
                .tint(Color.tangerine)
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(jukebox.current.map(title(of:)) ?? "")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        // VoiceOver (and the UI test) can tell whether it really plays.
                        .accessibilityValue(jukebox.playing && jukebox.elapsed > 0.5 ? String(localized: "Playing") : "")
                        .accessibilityIdentifier("audio.now")
                    status
                        .font(.caption)
                        .foregroundStyle(.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                control("Previous", "backward.fill") { jukebox.previous() }
                if jukebox.playing {
                    control("Pause", "pause.fill") { jukebox.pause() }
                } else {
                    control("Play", "play.fill") { jukebox.resume() }
                }
                control("Next", "forward.fill") { jukebox.next() }
                Menu {
                    if jukebox.queue.count > 1 {
                        Button("Up next", systemImage: "list.bullet") { showsQueue = true }
                    }
                    Toggle("Shuffle", systemImage: "shuffle", isOn: $jukebox.shuffle)
                    Picker("Repeat", systemImage: "repeat", selection: $jukebox.repeatMode) {
                        Text("Don't repeat").tag(Jukebox.Repeat.off)
                        Text("Repeat all").tag(Jukebox.Repeat.all)
                        Text("Repeat one").tag(Jukebox.Repeat.one)
                    }
                    Menu("Sleep timer", systemImage: "moon.zzz") {
                        ForEach([15, 30, 45, 60], id: \.self) { minutes in
                            Button("In \(minutes) minutes") { jukebox.sleep(in: minutes) }
                        }
                        Button("At the end of this song") { jukebox.sleepAtEndOfSong() }
                        if jukebox.sleepAt != nil || jukebox.sleepAtEnd {
                            Button("Turn off the timer") { jukebox.sleep(in: nil) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .contentShape(.rect)
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("audio.player.more")
            }
        }
        .sheet(isPresented: $showsQueue) { UpNext() }
        .padding(.horizontal, 14)
        .padding(.vertical, verticalSizeClass == .compact ? 4 : 14)
        .background(.surface, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.hairline) }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var status: some View {
        if let at = jukebox.sleepAt {
            Text("Stops in \(Text(at, style: .timer))")
        } else if jukebox.sleepAtEnd {
            Text("Stops at the end of this song")
        } else if jukebox.playing {
            Text("Now playing")
        } else {
            Text("Paused")
        }
    }

    private func control(_ name: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 40, height: 40)
                .contentShape(.rect)
        }
        .accessibilityLabel(Text(name))
    }
}

/// The songs queued to play, the one playing marked; tap one to play it.
private struct UpNext: View {
    @Environment(Jukebox.self) private var jukebox
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(jukebox.queue.enumerated()), id: \.offset) { index, song in
                    Button {
                        jukebox.play(at: index)
                    } label: {
                        SongRow(file: song, current: index == jukebox.index)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(.page)
            .navigationTitle("Up next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Plays sounds one after another, on with the screen off (Info.plist's audio background mode), with the
/// lock screen's controls and picture.
@MainActor @Observable
final class Jukebox {
    enum Repeat: Hashable { case off, all, one }

    private(set) var queue: [URL] = []
    private(set) var index = 0
    private(set) var playing = false
    private(set) var elapsed = 0.0
    private(set) var duration = 0.0
    var shuffle = false
    var repeatMode = Repeat.off
    /// When the sleep timer stops the sound: at a time, or at the end of the song.
    private(set) var sleepAt: Date?
    private(set) var sleepAtEnd = false

    private let player = AVPlayer()
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var nowPlaying: [String: Any] = [:]
    @ObservationIgnored private var observers: [Any] = []

    var current: URL? { queue.indices.contains(index) ? queue[index] : nil }

    init() {
        observers.append(player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.ended(item) }
        })
        let commands = MPRemoteCommandCenter.shared()
        handle(commands.playCommand) { $0.resume() }
        handle(commands.pauseCommand) { $0.pause() }
        handle(commands.togglePlayPauseCommand) { $0.playing ? $0.pause() : $0.resume() }
        handle(commands.nextTrackCommand) { $0.next() }
        handle(commands.previousTrackCommand) { $0.previous() }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }

    /// Plays [songs] in order from [start].
    func play(_ songs: [URL], from start: Int) {
        queue = songs
        load(start)
    }

    /// Plays song [position] of the queue (Up next).
    func play(at position: Int) {
        load(position)
    }

    /// After the library changes: songs renamed or deleted leave the queue, and the one playing stops.
    func keep(_ library: [URL]) {
        guard let current else { return }
        guard library.contains(current) else {
            player.replaceCurrentItem(with: nil)
            queue = []
            playing = false
            elapsed = 0
            duration = 0
            updateNowPlaying()
            return
        }
        queue.removeAll { !library.contains($0) }
        index = queue.firstIndex(of: current) ?? 0
    }

    func resume() {
        guard current != nil else { return }
        player.play()
        playing = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        playing = false
        updateNowPlaying()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if shuffle, queue.count > 1 {
            load((index + Int.random(in: 1..<queue.count)) % queue.count)
        } else {
            load((index + 1) % queue.count)
        }
    }

    /// The start of the song, or the song before when it has only just started.
    func previous() {
        if elapsed > 3 || queue.count < 2 {
            seek(to: 0)
        } else {
            load((index + queue.count - 1) % queue.count)
        }
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        elapsed = seconds
        updateNowPlaying()
    }

    /// Stops the sound in [minutes]; nil turns the timer off.
    func sleep(in minutes: Int?) {
        sleeper?.cancel()
        sleepAtEnd = false
        sleepAt = minutes.map { Date.now.addingTimeInterval(Double($0) * 60) }
        guard let minutes else { return }
        sleeper = Task {
            try? await Task.sleep(for: .seconds(minutes * 60))
            if !Task.isCancelled { fallAsleep() }
        }
    }

    func sleepAtEndOfSong() {
        sleep(in: nil)
        sleepAtEnd = true
    }

    private func fallAsleep() {
        pause()
        sleepAt = nil
        sleepAtEnd = false
    }

    private func load(_ position: Int) {
        guard queue.indices.contains(position) else { return }
        index = position
        elapsed = 0
        duration = 0
        nowPlaying = [MPMediaItemPropertyTitle: title(of: queue[position])]
        player.replaceCurrentItem(with: AVPlayerItem(url: queue[position]))
        player.play()
        playing = true
        updateNowPlaying()
        Task { await describe(queue[position]) }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        elapsed = seconds
        if let length = player.currentItem?.duration.seconds, length.isFinite { duration = length }
    }

    private func ended(_ item: AVPlayerItem?) {
        // Videos playing in the Library end too.
        guard let item, item === player.currentItem else { return }
        if sleepAtEnd { return fallAsleep() }
        switch repeatMode {
        case .one:
            seek(to: 0)
            player.play()
        case .all:
            next()
        case .off:
            if shuffle || index + 1 < queue.count {
                next()
            } else {
                pause()
                seek(to: 0)
            }
        }
    }

    /// The lock screen's title, length and picture (a song's cover, when it has one).
    private func describe(_ file: URL) async {
        let asset = AVURLAsset(url: file)
        var info: [String: Any] = [MPMediaItemPropertyTitle: title(of: file)]
        if let seconds = try? await asset.load(.duration).seconds, seconds.isFinite {
            info[MPMediaItemPropertyPlaybackDuration] = seconds
        }
        if let metadata = try? await asset.load(.commonMetadata),
           let cover = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first,
           let data = try? await cover.load(.dataValue), let image = UIImage(data: data) {
            info[MPMediaItemPropertyArtwork] = Self.artwork(image)
        }
        guard file == current else { return }
        nowPlaying = info
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        var info = nowPlaying
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = current == nil ? nil : info
    }

    private func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Jukebox) -> Void) {
        command.addTarget { [weak self] _ in
            Task { @MainActor in
                if let self { action(self) }
            }
            return .success
        }
    }

    /// Made outside the main actor: the system asks for the picture from another thread.
    nonisolated private static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
