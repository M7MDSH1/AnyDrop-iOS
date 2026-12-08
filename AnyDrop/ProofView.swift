import AVKit
import SwiftUI

/// Step 1 (the proof): paste a link, download it with yt-dlp, join video and audio, play the result.
/// Launched with `-autorun <link>` it starts right away (the UI test does that).
struct ProofView: View {
    @State private var link = UserDefaults.standard.string(forKey: "autorun") ?? ""
    @State private var status = "Ready"
    @State private var log: [String] = []
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Link") {
                    TextField("https://…", text: $link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(working ? "Working…" : "Download") {
                        Task { await run() }
                    }
                    .disabled(working || link.isEmpty)
                }
                Section("Status") {
                    Text(status).accessibilityIdentifier("proof.status")
                    if playing {
                        Text("Playing").accessibilityIdentifier("proof.playing")
                    }
                }
                if let player {
                    Section("Result") {
                        VideoPlayer(player: player).frame(height: 220)
                    }
                }
                if !log.isEmpty {
                    Section("yt-dlp") {
                        ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced())
                        }
                    }
                }
            }
            .navigationTitle("AnyDrop proof")
        }
        .task {
            if UserDefaults.standard.string(forKey: "autorun") != nil { await run() }
        }
    }

    private func run() async {
        working = true
        defer { working = false }
        status = "Working…"
        log = []
        player = nil
        playing = false
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("proof-\(UUID().uuidString)")
            let download = try await Downloader.download(link, into: folder)
            log = download.log
            let asset = AVURLAsset(url: download.file)
            let videos = try await asset.loadTracks(withMediaType: .video).count
            let audios = try await asset.loadTracks(withMediaType: .audio).count
            let seconds = try await asset.load(.duration).seconds
            status = "Done: \(download.joined ? "joined" : "one file"), \(videos) video + \(audios) audio, "
                + String(format: "%.1f s", seconds)

            let player = AVPlayer(url: download.file)
            player.isMuted = true
            self.player = player
            player.play()
            // Say "Playing" only once the picture has really moved on.
            for _ in 0..<60 {
                try await Task.sleep(for: .milliseconds(250))
                if player.currentTime().seconds > 1 {
                    playing = true
                    break
                }
            }
        } catch {
            status = "Failed: \(error.localizedDescription)"
            if let error = error as? DownloadError { log = error.log }
        }
    }
}
