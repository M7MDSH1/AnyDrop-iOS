import AVKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Everything downloaded: play it, save it to Photos, share it or put it in Files, rename it, delete it.
struct LibraryView: View {
    enum Filter: Hashable { case all, videos, sound }

    @Environment(Store.self) private var store
    @Environment(Jukebox.self) private var jukebox
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var playing: Playback?
    @State private var describing: Playback?
    @State private var notice: String?
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var renaming: URL?
    @State private var askingName = false
    @State private var newName = ""
    @State private var editing: Editing?
    @State private var deleting: URL?
    @State private var selecting = false
    @State private var selected: Set<URL> = []
    private let columns = [GridItem(.adaptive(minimum: 134), spacing: 12, alignment: .top)]

    private var files: [URL] {
        store.library.filter { file in
            (filter == .all || (!isFileOnlyDownload(file) && (filter == .videos) == isVideo(file)))
                && (query.isEmpty || title(of: file).localizedStandardContains(query))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Picker("Show", selection: $filter) {
                    Text("All").tag(Filter.all)
                    Text("Videos").tag(Filter.videos)
                    Text("Sound").tag(Filter.sound)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(files, id: \.self) { file in
                        LibraryCard(file: file, selecting: selecting, selected: selected.contains(file)) {
                            if selecting {
                                if selected.contains(file) { selected.remove(file) } else { selected.insert(file) }
                                return
                            }
                            // One sound at a time.
                            jukebox.pause()
                            playing = Playback(file: file)
                        } actions: {
                            actions(for: file)
                        }
                    }
                }
                .padding(16)
            }
            .background(.page)
            .overlay {
                if store.library.isEmpty {
                    VStack(spacing: 12) {
                        AppMark()
                        Text("Your tape collection is empty.\nDownload something to get started!")
                            .font(.subheadline)
                            .foregroundStyle(.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                } else if files.isEmpty {
                    Group {
                        if query.isEmpty {
                            Text("Nothing here yet.")
                        } else {
                            Text("Nothing matches “\(query)”")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                    .padding(32)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search your library…"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if selecting || store.library.contains(where: canSaveToPhotos) {
                        Button(selecting ? "Done" : "Select") {
                            selecting.toggle()
                            selected.removeAll()
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting {
                    Button("Save Selected to Photos", systemImage: "photo.on.rectangle") {
                        for file in store.library where selected.contains(file) { store.photos.request(file) }
                        selected.removeAll()
                        selecting = false
                    }
                    .buttonStyle(.pill(.tonal, small: true))
                    .disabled(selected.isEmpty)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(.page)
                }
            }
            .mediaExportPresentation()
            .alert("Rename", isPresented: $askingName, presenting: renaming) { file in
                TextField("New name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    do {
                        try store.rename(file, to: newName)
                    } catch {
                        notice = error.localizedDescription
                    }
                }
            }
            .sheet(item: $describing) { InfoSheet(file: $0.file) }
            .sheet(item: $editing) { request in
                EditView(file: request.file, compress: request.compress) { notice = $0 }
            }
            .alert("Are you sure you want to delete this content?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { file in
                Button("Delete", role: .destructive) { store.delete(file) }
                Button("Cancel", role: .cancel) {}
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
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(verticalSizeClass == .compact ? .inline : .automatic)
            .fullScreenCover(item: $playing) { playback in
                PlayerView(file: playback.file) {
                    notice = String(localized: "Playing the sound only — you can turn the screen off")
                }
            }
        }
    }

    /// In each card's ⋯ menu, and on a long press.
    @ViewBuilder private func actions(for file: URL) -> some View {
        if isVideo(file) { SaveToPhotosButton(file: file) }
        SaveToFilesActions(file: file)
        if isVideo(file), !isFileOnlyDownload(file) {
            Button("Save sound", systemImage: "music.note") {
                Task { await saveSound(of: file) }
            }
            Button("Edit video", systemImage: "scissors") {
                editing = Editing(file: file, compress: false)
            }
            Button("Compress", systemImage: "arrow.down.right.and.arrow.up.left") {
                editing = Editing(file: file, compress: true)
            }
        }
        ShareLink(item: file)
        Button("Rename", systemImage: "pencil") {
            renaming = file
            newName = title(of: file)
            askingName = true
        }
        Button("Info", systemImage: "info.circle") {
            describing = Playback(file: file)
        }
        Button("Delete", systemImage: "trash", role: .destructive) {
            deleting = file
        }
    }

    private func saveSound(of video: URL) async {
        do {
            let saved = try await store.saveSound(of: video)
            notice = saved ? String(localized: "Sound saved. It's in Audio.") : String(localized: "This sound is already in Audio.")
        } catch {
            notice = error.localizedDescription
        }
    }

}

/// One file in the grid: its picture and length, its name, "240p · 1.2 MB", and a ⋯ menu.
private struct LibraryCard<Actions: View>: View {
    let file: URL
    let selecting: Bool
    let selected: Bool
    let play: () -> Void
    let actions: Actions
    @State private var info = MediaInfo()

    init(file: URL, selecting: Bool, selected: Bool, play: @escaping () -> Void, @ViewBuilder actions: () -> Actions) {
        self.file = file
        self.selecting = selecting
        self.selected = selected
        self.play = play
        self.actions = actions()
    }

    private var name: String { file.deletingPathExtension().lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            mediaButton
            if isVideo(file) {
                PhotoExportStatus(file: file)
                    .font(.caption)
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: file) { info = await MediaInfo(file) }
    }

    private var mediaButton: some View {
        Group {
            if selecting {
                Button(action: play) { card }
                    .disabled(!canSaveToPhotos(file))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            } else if isFileOnlyDownload(file) {
                ShareLink(item: file) { card }
            } else {
                Button(action: play) { card }
            }
        }
        .buttonStyle(.plain)
        // The UI tests find a file by its name at the start of the label.
        .accessibilityLabel(name)
        .accessibilityValue(info.details)
        .accessibilityIdentifier("library.item")
        .overlay(alignment: .bottomTrailing) {
            if selecting, canSaveToPhotos(file) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(Color.tangerineText)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
            } else if !selecting {
                Menu {
                    actions
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.muted)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("library.more.\(name)")
            }
        }
        .contextMenu { if !selecting { actions } }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            Thumbnail(file: file, length: info.length)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(info.details)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.muted)
                    .lineLimit(1)
            }
            .padding(.trailing, 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

/// A file's title, length and size, where it is, and for a download who made it and where it came from.
private struct InfoSheet: View {
    let file: URL
    @Environment(\.dismiss) private var dismiss
    @State private var info = MediaInfo()

    /// The video's own page, else the link it was downloaded from.
    private var source: URL? {
        (FileTags.get(FileTags.page, of: file) ?? FileTags.get(FileTags.source, of: file)).flatMap(URL.init(string:))
    }

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("Title", value: title(of: file))
                LabeledContent("Length", value: info.length ?? String(localized: "Unknown"))
                LabeledContent("Size", value: info.size ?? "")
                LabeledContent("Saved to", value: String(localized: "Files app › AnyDrop"))
                if let creator = FileTags.get(FileTags.creator, of: file) {
                    LabeledContent("Creator", value: creator)
                }
                if let source {
                    LabeledContent("Source") {
                        Link("Open original ↗", destination: source)
                    }
                }
                Section {
                    if isVideo(file) {
                        SaveToPhotosButton(file: file)
                        PhotoExportStatus(file: file)
                            .foregroundStyle(.muted)
                    }
                    SaveToFilesActions(file: file)
                }
            }
            .mediaExportPresentation()
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { info = await MediaInfo(file) }
    }
}

/// What the Library says about a file: its length, and its picture height and size.
struct MediaInfo {
    var length: String?
    var size: String?
    var details = ""

    init() {}

    init(_ file: URL) async {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        size = Int64(bytes).formatted(.byteCount(style: .file))
        if isFileOnlyDownload(file) {
            details = "\(file.pathExtension.uppercased()) · \(size ?? "")"
            return
        }
        let asset = AVURLAsset(url: file)
        var parts: [String] = []
        if let size = try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize) {
            parts.append("\(Int(min(size.width, size.height)))p")
        } else if !isVideo(file) {
            parts.append(String(localized: "Sound only"))
        }
        parts.append(size ?? "")
        details = parts.joined(separator: " · ")
        if let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0 {
            let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond(padMinuteToLength: 2)
            length = Duration.seconds(seconds).formatted(.time(pattern: pattern))
        }
    }
}

func isVideo(_ file: URL) -> Bool {
    let ext = file.pathExtension.lowercased()
    return ["mkv", "webm"].contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .movie) == true
}

func isFileOnlyDownload(_ file: URL) -> Bool {
    let ext = file.pathExtension.lowercased()
    return Subtitles.isFile(file) || (ext == "mkv" && FileTags.get(BackgroundDownloader.jobTag, of: file) != nil)
}

/// Photos only takes what AVFoundation reads, and it can't read or convert Matroska or WebM.
func canSaveToPhotos(_ file: URL) -> Bool {
    isVideo(file) && !["mkv", "webm"].contains(file.pathExtension.lowercased())
}

/// The file being played (fullScreenCover needs something Identifiable).
struct Playback: Identifiable {
    let file: URL
    var id: URL { file }
}

/// A video being edited or compressed.
private struct Editing: Identifiable {
    let file: URL
    let compress: Bool
    var id: String { file.path + (compress ? "#compress" : "#edit") }
}

/// A still from the video (or a song's cover), made by the system, with the length on it.
struct Thumbnail: View {
    let file: URL
    var length: String?
    @State private var image: UIImage?

    var body: some View {
        Color.field
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: isFileOnlyDownload(file) ? "doc" : isVideo(file) ? "film" : "music.note")
                        .font(.title2)
                        .foregroundStyle(.faint)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let length {
                    Text(length)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.7), in: .rect(cornerRadius: 6))
                        .padding(6)
                }
            }
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
            .accessibilityHidden(true)
            .task(id: file) {
                let request = QLThumbnailGenerator.Request(
                    fileAt: file, size: CGSize(width: 180, height: 101), scale: 2, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
                // Quick Look gives no picture for some videos AnyDrop joins; AVFoundation, which plays them, can.
                if image == nil, isVideo(file) {
                    let asset = AVURLAsset(url: file)
                    let seconds = (try? await asset.load(.duration).seconds) ?? 0
                    let generator = AVAssetImageGenerator(asset: asset)
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 360, height: 360)
                    let time = CMTime(seconds: seconds.isFinite ? min(1, seconds / 2) : 0, preferredTimescale: 600)
                    if let frame = try? await generator.image(at: time) {
                        image = UIImage(cgImage: frame.image)
                    }
                }
            }
    }
}

/// Plays a file full screen, with the subtitles saved with it, from where a video was left; Listen goes on
/// with its sound in the Audio player.
struct PlayerView: View {
    let file: URL
    /// After Listen (sound only), for the Library's notice.
    var listening: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(Jukebox.self) private var jukebox
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var failed = false
    @State private var cues: [Subtitles.Cue] = []
    @State private var cue: String?
    @State private var showsSubtitles = true
    @State private var isFullScreen = false

    var body: some View {
        NavigationStack {
            Group {
                if failed {
                    ContentUnavailableView("This file can't be played on iPhone.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(isFullScreen ? Color.white : Color.primary)
                } else {
                    VideoPlayer(player: player)
                        // Above the playback controls, which hide while it plays; taps go through.
                        .overlay(alignment: .bottom) {
                            if showsSubtitles, let cue {
                                Text(cue)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.black.opacity(0.65), in: .rect(cornerRadius: 8))
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, verticalSizeClass == .compact ? 52 : 72)
                                    .allowsHitTesting(false)
                                    .accessibilityIdentifier("player.subtitle")
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isFullScreen { Color.black.ignoresSafeArea() }
            }
            .overlay(alignment: .topTrailing) {
                if isFullScreen {
                    fullScreenButton
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .padding(8)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isFullScreen ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(file.deletingPathExtension().lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        // VoiceOver (and the UI test) can tell whether it really plays.
                        .accessibilityValue(playing ? String(localized: "Playing") : "")
                        .accessibilityIdentifier("player.title")
                }
                ToolbarItemGroup(placement: .topBarLeading) {
                    if !cues.isEmpty {
                        Button {
                            showsSubtitles.toggle()
                        } label: {
                            Image(systemName: showsSubtitles ? "captions.bubble.fill" : "captions.bubble")
                        }
                        .accessibilityLabel(Text("Subtitles"))
                    }
                    if isVideo(file) {
                        Button("Listen (sound only)", systemImage: "headphones") { listen() }
                            .labelStyle(.iconOnly)
                    }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if isVideo(file), !failed { fullScreenButton }
                    Button("Done") { dismiss() }
                }
            }
        }
        .statusBarHidden(isFullScreen)
        .task {
            cues = Subtitles.cues(of: file)
            let player = AVPlayer(url: file)
            self.player = player
            if let at = Self.position(of: file) {
                _ = await player.seek(to: CMTime(seconds: at, preferredTimescale: 600))
            }
            player.play()
            var ticks = 0
            while !Task.isCancelled {
                let now = player.currentTime().seconds
                playing = player.timeControlStatus == .playing && now > 0.5
                failed = player.currentItem?.status == .failed
                cue = cues.first { $0.start <= now && now < $0.end }?.text
                ticks += 1
                // Where it is, every 5 seconds while it plays.
                if ticks % 25 == 0, player.timeControlStatus == .playing { remember(player) }
                try? await Task.sleep(for: .milliseconds(200))
            }
            player.pause()
            remember(player)
        }
    }

    private var fullScreenButton: some View {
        Button {
            isFullScreen.toggle()
        } label: {
            Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(width: isFullScreen ? 44 : nil, height: isFullScreen ? 44 : nil)
                .background {
                    if isFullScreen { Circle().fill(.black.opacity(0.65)) }
                }
        }
        .accessibilityLabel(isFullScreen ? Text("Exit Full Screen") : Text("Full Screen"))
        .accessibilityIdentifier(isFullScreen ? "player.exitFullScreen" : "player.fullScreen")
    }

    /// Listen (sound only): the Audio player goes on from here, also with the screen off.
    private func listen() {
        let at = player?.currentTime().seconds ?? 0
        player?.pause()
        jukebox.play([file], from: 0)
        if at.isFinite, at > 0 { jukebox.seek(to: at) }
        listening()
        dismiss()
    }

    /// Like the Android app, for videos: not before 10 seconds, and forgotten in the last 3.
    private func remember(_ player: AVPlayer) {
        guard isVideo(file), let length = player.currentItem?.duration.seconds, length.isFinite else { return }
        let now = player.currentTime().seconds
        var positions = UserDefaults.standard.dictionary(forKey: "positions") as? [String: Double] ?? [:]
        positions[file.lastPathComponent] = now >= 10 && now < length - 3 ? now : nil
        UserDefaults.standard.set(positions, forKey: "positions")
    }

    private static func position(of file: URL) -> Double? {
        guard isVideo(file) else { return nil }
        return (UserDefaults.standard.dictionary(forKey: "positions") as? [String: Double])?[file.lastPathComponent]
    }
}
