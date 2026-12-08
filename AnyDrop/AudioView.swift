import AVFoundation
import MediaPlayer
import SwiftUI

/// The library's sounds as a song list, played by the Jukebox, like the Android app's Audio tab.
struct AudioView: View {
    @Environment(Store.self) private var store
    @Environment(Jukebox.self) private var jukebox
    @State private var query = ""

    private var songs: [URL] {
        store.library.filter { !isVideo($0) && (query.isEmpty || title(of: $0).localizedStandardContains(query)) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(songs.enumerated()), id: \.element) { index, song in
                    Button {
                        jukebox.play(songs, from: index)
                    } label: {
                        SongRow(file: song, current: song == jukebox.current)
                    }
                    .accessibilityLabel(title(of: song))
                    .accessibilityIdentifier("audio.song")
                    .listRowBackground(Color.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(.page)
            .overlay {
                if songs.isEmpty {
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
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search songs…"))
            .navigationTitle("Audio")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if jukebox.current != nil { NowPlayingBar() }
            }
        }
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

    var body: some View {
        @Bindable var jukebox = jukebox
        VStack(spacing: 10) {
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
            }
        }
        .padding(14)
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
