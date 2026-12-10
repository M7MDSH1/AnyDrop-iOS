import AVKit
import SwiftUI

/// Edit video (cut, turn, crop, sound) or Compress, saved as a new video in the library; the original stays.
/// The preview loops the part kept, turned and cropped as it will be.
struct EditView: View {
    let file: URL
    let compress: Bool
    /// Tells the Library what happened, for its notice.
    let done: (String) -> Void

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var wide = false
    @State private var player = AVPlayer()
    @State private var track: AVAssetTrack?
    @State private var length = 0.0
    @State private var shortSide = 0
    @State private var hasSound = false
    @State private var bytes: Int64 = 0
    @State private var edit = VideoEdit()
    @State private var megabytes = 16
    /// How far saving has got (0…1) while it saves.
    @State private var saving: Double?
    @State private var tryingAgain = false
    @State private var work: Task<Void, Never>?
    @State private var failure: String?

    init(file: URL, compress: Bool, done: @escaping (String) -> Void = { _ in }) {
        self.file = file
        self.compress = compress
        self.done = done
    }

    private var screenTitle: LocalizedStringKey { compress ? "Compress video" : "Edit video" }

    /// The sizes offered: under 95% of the file, and only those a plan fits.
    private var offered: [Int] {
        Editor.sizes.filter { Double($0) * 1_000_000 < 0.95 * Double(bytes) && plan(for: $0) != nil }
    }

    private var tooSmall: Bool { bytes > 0 && bytes < 10_500_000 }

    private var canSave: Bool {
        guard length > 0, saving == nil else { return false }
        return compress ? !tooSmall && offered.contains(megabytes) : edit != VideoEdit()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                let sideBySide = wide && !dynamicType.isAccessibilitySize
                let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                layout {
                    VideoPlayer(player: player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(width: sideBySide ? 250 : nil)
                        .clipShape(.rect(cornerRadius: 16))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 16) {
                        if compress {
                            compressOptions
                        } else {
                            editOptions
                        }
                        if let failure {
                            Text(failure)
                                .font(.subheadline)
                                .foregroundStyle(.red)
                        }
                        saveButton
                    }
                }
                .padding(16)
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 620 } action: { wide = $0 }
            .background(.page)
            .navigationTitle(Text(screenTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        work?.cancel()
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(saving != nil)
        .task { await load() }
        .task(id: edit) { await preview() }
    }

    @ViewBuilder private var editOptions: some View {
        let end = edit.end ?? length
        let range = "\(clock(edit.start)) – \(clock(end)) · \(clock(end - edit.start))"
        Text("Cut").sectionLabel()
        Text(verbatim: range)
            .font(.subheadline.monospacedDigit())
        Slider(value: startBinding, in: 0...max(length, 1), onEditingChanged: resumeAfterDrag)
            .tint(Color.tangerine)
            .accessibilityLabel(Text("Start"))
            .disabled(length < 2)
        Slider(value: endBinding, in: 0...max(length, 1), onEditingChanged: resumeAfterDrag)
            .tint(Color.tangerine)
            .accessibilityLabel(Text("End"))
            .disabled(length < 2)
        HStack(spacing: 8) {
            Button("Turn", systemImage: "rotate.right") { edit.turns = (edit.turns + 1) % 4 }
                .buttonStyle(.pill(.tonal, small: true))
            Button {
                edit.sound.toggle()
            } label: {
                if edit.sound {
                    Label("Sound on", systemImage: "speaker.wave.2")
                } else {
                    Label("Sound off", systemImage: "speaker.slash")
                }
            }
            .buttonStyle(.pill(.tonal, small: true))
            .disabled(!hasSound)
        }
        Text("Crop").sectionLabel()
        Picker("Crop", selection: $edit.aspect) {
            Text("Original").tag(Double?.none)
            Text("Square").tag(Double?.some(1))
            Text(verbatim: "9:16").tag(Double?.some(9.0 / 16))
            Text(verbatim: "16:9").tag(Double?.some(16.0 / 9))
            Text(verbatim: "4:5").tag(Double?.some(4.0 / 5))
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder private var compressOptions: some View {
        let size = bytes.formatted(.byteCount(style: .file))
        let picture = "\(shortSide)p"
        let now = clock(length)
        Text("Now: \(size) · \(picture) · \(now)")
            .font(.subheadline.monospacedDigit())
        if tooSmall {
            Text("This video is already under 10 MB.")
                .foregroundStyle(.muted)
        } else if offered.isEmpty {
            Text("This video is too long for a smaller size.")
                .foregroundStyle(.muted)
        } else {
            Text("New size").sectionLabel()
            Picker("New size", selection: $megabytes) {
                ForEach(offered, id: \.self) { size in
                    Text(verbatim: "\(size) MB").tag(size)
                }
            }
            .pickerStyle(.segmented)
            if let chosen = plan(for: megabytes) {
                let side = "\(chosen.shortSide)p"
                Text("Picture: \(side)")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
            }
        }
    }

    @ViewBuilder private var saveButton: some View {
        if let saving {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if tryingAgain {
                        Text("Still too big, trying smaller…")
                    } else {
                        Text("Saving…")
                    }
                    Spacer()
                    Text(saving, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
                .font(.subheadline)
                ProgressView(value: saving)
                    .tint(Color.tangerine)
                Button("Cancel") { work?.cancel() }
                    .buttonStyle(.pill(.tonal, small: true))
            }
        } else {
            Button {
                save()
            } label: {
                Label("Save copy", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.pill())
            .disabled(!canSave)
            .accessibilityIdentifier("edit.save")
        }
    }

    /// The start of the part kept; at least a second stays.
    private var startBinding: Binding<Double> {
        Binding(get: { edit.start }, set: { value in
            edit.start = max(0, min(value, (edit.end ?? length) - 1))
            show(edit.start)
        })
    }

    private var endBinding: Binding<Double> {
        Binding(get: { edit.end ?? length }, set: { value in
            let end = min(length, max(value, edit.start + 1))
            edit.end = end >= length ? nil : end
            show(end)
        })
    }

    /// Dragging a handle shows the picture there.
    private func show(_ seconds: Double) {
        player.pause()
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func resumeAfterDrag(_ dragging: Bool) {
        if !dragging { player.play() }
    }

    private func plan(for megabytes: Int) -> Editor.Plan? {
        Editor.plan(targetBytes: Int64(megabytes) * 1_000_000, seconds: length, shortSide: shortSide, hasSound: hasSound)
    }

    private func load() async {
        let asset = AVURLAsset(url: file)
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        length = (try? await asset.load(.duration).seconds) ?? 0
        if let video = try? await asset.loadTracks(withMediaType: .video).first,
           let natural = try? await video.load(.naturalSize),
           let own = try? await video.load(.preferredTransform) {
            let shown = CGRect(origin: .zero, size: natural).applying(own)
            shortSide = Int(min(shown.width, shown.height))
            track = video
        }
        hasSound = (try? await asset.loadTracks(withMediaType: .audio).isEmpty) == false
        bytes = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        // Like the Android app: 16 MB when it's offered, else the largest offered.
        megabytes = offered.contains(16) ? 16 : offered.last ?? 16
        await preview()
        player.play()
        while !Task.isCancelled {
            // The preview loops the part kept.
            let now = player.currentTime().seconds
            if saving == nil, length > 0, now.isFinite, now >= (edit.end ?? length) - 0.05 || now < edit.start - 0.25 {
                _ = await player.seek(to: CMTime(seconds: edit.start, preferredTimescale: 600))
                player.play()
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        player.pause()
    }

    /// The preview with the turn, crop and sound as they will be.
    private func preview() async {
        player.isMuted = !edit.sound
        guard !compress, let track, let item = player.currentItem else { return }
        item.videoComposition = try? await Editor.composition(of: item.asset, track: track, edit: edit)
    }

    private func save() {
        failure = nil
        tryingAgain = false
        saving = 0
        player.pause()
        let name = title(of: file)
        let changes = self.edit
        let target = self.megabytes
        let chosen = plan(for: target)
        work = Task {
            do {
                if compress, let chosen {
                    _ = try await Editor.compress(
                        file, to: target, plan: chosen, named: "\(name) (\(target) MB)", in: Store.folder,
                        again: {
                            tryingAgain = true
                            saving = 0
                        },
                        progress: { saving = $0 })
                } else {
                    _ = try await Editor.saveCopy(of: file, changes, named: "\(name) (edit)", in: Store.folder,
                                                  progress: { saving = $0 })
                }
                store.reloadLibrary()
                done(String(localized: "Saved as a new video in Library."))
                dismiss()
            } catch {
                saving = nil
                if !(error is CancellationError) { failure = error.localizedDescription }
            }
        }
    }

    /// "1:05", or "1:02:03" from an hour on.
    private func clock(_ seconds: Double) -> String {
        let value = seconds.isFinite ? max(0, seconds) : 0
        let pattern: Duration.TimeFormatStyle.Pattern = value >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(value).formatted(.time(pattern: pattern))
    }
}
