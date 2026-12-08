import AVKit
import Photos
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Everything downloaded: play it, save it to Photos, share it or put it in Files, delete it.
struct LibraryView: View {
    @Environment(Store.self) private var store
    @State private var playing: Playback?
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.library, id: \.self) { file in
                    row(file)
                }
                .onDelete { offsets in
                    offsets.map { store.library[$0] }.forEach { store.delete($0) }
                }
            }
            .overlay {
                if store.library.isEmpty {
                    ContentUnavailableView {
                        VStack(spacing: 12) {
                            AppMark()
                            Text("Your tape collection is empty.\nDownload something to get started!")
                        }
                    }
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
            .navigationTitle("Library")
            .fullScreenCover(item: $playing) { PlayerView(file: $0.file) }
        }
    }

    private func row(_ file: URL) -> some View {
        HStack(spacing: 12) {
            Button {
                playing = Playback(file: file)
            } label: {
                HStack(spacing: 12) {
                    Thumbnail(file: file)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.deletingPathExtension().lastPathComponent).lineLimit(2)
                        Text(size(of: file)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library.item")
            Menu {
                if isVideo(file) {
                    Button("Save to Photos", systemImage: "photo.on.rectangle") {
                        Task { await saveToPhotos(file) }
                    }
                }
                ShareLink(item: file)
                Button("Delete", systemImage: "trash", role: .destructive) {
                    store.delete(file)
                }
            } label: {
                Image(systemName: "ellipsis.circle").imageScale(.large)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("More")
            .accessibilityIdentifier("library.more")
        }
    }

    private func size(of file: URL) -> String {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return Int64(bytes).formatted(.byteCount(style: .file))
    }

    /// AnyDrop may only add to Photos; it never sees what else is there.
    private func saveToPhotos(_ file: URL) async {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            notice = String(localized: "Allow AnyDrop to add to Photos in Settings.")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file)
            }
            notice = String(localized: "Saved to Photos")
        } catch {
            notice = String(localized: "Couldn't save to Photos")
        }
    }
}

private func isVideo(_ file: URL) -> Bool {
    UTType(filenameExtension: file.pathExtension)?.conforms(to: .movie) == true
}

/// The file being played (fullScreenCover needs something Identifiable).
struct Playback: Identifiable {
    let file: URL
    var id: URL { file }
}

/// A still from the video (or a song's cover), made by the system.
struct Thumbnail: View {
    let file: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.15)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: isVideo(file) ? "film" : "music.note").foregroundStyle(.secondary)
            }
        }
        .frame(width: 80, height: 45)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityHidden(true)
        .task(id: file) {
            let request = QLThumbnailGenerator.Request(
                fileAt: file, size: CGSize(width: 160, height: 90), scale: 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
        }
    }
}

/// Plays a file full screen.
struct PlayerView: View {
    let file: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if failed {
                    ContentUnavailableView("This file can't be played on iPhone.", systemImage: "exclamationmark.triangle")
                } else {
                    VideoPlayer(player: player)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(file.deletingPathExtension().lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        // VoiceOver (and the UI test) can tell whether it really plays.
                        .accessibilityValue(playing ? String(localized: "Playing") : "")
                        .accessibilityIdentifier("player.title")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            let player = AVPlayer(url: file)
            self.player = player
            player.play()
            while !Task.isCancelled {
                playing = player.timeControlStatus == .playing && player.currentTime().seconds > 0.5
                failed = player.currentItem?.status == .failed
                try? await Task.sleep(for: .milliseconds(250))
            }
            player.pause()
        }
    }
}
