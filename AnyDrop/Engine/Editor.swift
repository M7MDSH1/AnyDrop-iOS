import AVFoundation

/// What to change in a video, as in the Android app's Edit video and Compress. All of it can be combined.
struct VideoEdit: Equatable {
    /// The part kept, in seconds; a nil end keeps it to the end.
    var start = 0.0
    var end: Double?
    /// Quarter turns clockwise.
    var turns = 0
    var sound = true
    /// Width ÷ height of the part kept from the middle of the picture; nil keeps the whole picture.
    var aspect: Double?
    /// Compress: the picture's short side when it is longer than that, and bits per second for picture and
    /// sound. A nil bitrate keeps about the original's.
    var shortSide: Int?
    var videoBitrate: Int?
    var audioBitrate = Editor.audioBitrate
}

/// Cuts, turns, crops, mutes and shrinks videos with iPhone's own encoder. The result is always a new MP4
/// (H.264 + AAC), the kind every app takes; the original stays as it is.
enum Editor {
    static let audioBitrate = 128_000
    /// The Compress sizes offered, in MB (millions of bytes, so a file is under them in any count).
    static let sizes = [10, 16, 25, 50, 100]
    /// The smallest picture bitrate each size still looks fine at (H.264), biggest first.
    private static let ladder = [(1080, 2_500_000), (720, 1_200_000), (480, 600_000), (360, 300_000), (240, 0)]
    private static let leastVideoBitrate = 150_000
    /// Room for the file's own bookkeeping and the encoder going over what it was asked for.
    private static let margin = 0.92

    struct Plan: Equatable {
        var videoBitrate: Int
        var audioBitrate: Int
        var shortSide: Int
    }

    private enum Failure: Error { case noPicture, cannotRead, cannotWrite }

    /// The part of a [width]×[height] picture kept when it is cut to [aspect] from its middle.
    static func cropSize(width: Double, height: Double, aspect: Double?) -> CGSize {
        guard let aspect, width > 0, height > 0 else { return CGSize(width: width, height: height) }
        if width / height > aspect { return CGSize(width: height * aspect, height: height) }
        return CGSize(width: width, height: width / aspect)
    }

    /// The finished picture's size (even numbers) for a [width]×[height] video, as it shows, with [edit]'s
    /// turn, crop and size.
    static func outputSize(width: Double, height: Double, edit: VideoEdit) -> CGSize {
        let turned = edit.turns % 2 != 0
        var size = cropSize(width: turned ? height : width, height: turned ? width : height, aspect: edit.aspect)
        let short = min(size.width, size.height)
        if let target = edit.shortSide.map(Double.init), target < short {
            size = CGSize(width: size.width * target / short, height: size.height * target / short)
        }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    private static func even(_ x: Double) -> Double { max(2, (x / 2).rounded() * 2) }

    /// Bitrates and picture size that keep a video of [seconds] under [targetBytes]; nil when it is too long
    /// for that. The Android app's sums (VideoEdits.compressPlan).
    static func plan(targetBytes: Int64, seconds: Double, shortSide: Int, hasSound: Bool) -> Plan? {
        guard seconds > 0 else { return nil }
        let total = Double(targetBytes) * 8 * margin / seconds
        let audio = !hasSound ? 0 : total >= 1_000_000 ? audioBitrate : 64_000
        let video = Int(total - Double(audio))
        guard video >= leastVideoBitrate else { return nil }
        // The video's own size (576p stays 576p when there's room), else the ladder's sizes below it.
        var sides = [min(shortSide, ladder[0].0)]
        for (side, _) in ladder where side < shortSide && !sides.contains(side) { sides.append(side) }
        let side = sides.first { least(for: $0) <= video } ?? sides[sides.count - 1]
        return Plan(videoBitrate: video, audioBitrate: audio, shortSide: side)
    }

    /// The least picture bitrate [side]p still looks fine at: that of the ladder's next size up.
    private static func least(for side: Int) -> Int {
        ladder.last { $0.0 >= side }?.1 ?? ladder[0].1
    }

    /// [plan] again after a try came out at [gotBytes] instead of under [targetBytes]: less data a second and
    /// one size smaller, since an encoder that went over once rarely gets lower at the same size.
    static func lowered(_ plan: Plan, targetBytes: Int64, gotBytes: Int64) -> Plan {
        var lower = plan
        lower.videoBitrate = Int(Double(plan.videoBitrate) * Double(targetBytes) / Double(max(gotBytes, 1)) * margin)
        lower.shortSide = ladder.first { $0.0 < plan.shortSide }?.0 ?? plan.shortSide
        return lower
    }

    /// [track]'s picture turned and cropped as [edit] says, drawn at [size] (outputSize's), or at the size
    /// it is for the preview.
    static func composition(of asset: AVAsset, track: AVAssetTrack, edit: VideoEdit, size: CGSize? = nil)
        async throws -> AVMutableVideoComposition
    {
        let natural = try await track.load(.naturalSize)
        let own = try await track.load(.preferredTransform)
        let rate = try await track.load(.nominalFrameRate)
        let duration = try await asset.load(.duration)
        // The picture as it shows: the track's own turn, moved back into view.
        let shown = CGRect(origin: .zero, size: natural).applying(own)
        var transform = own.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
        var picture = shown.size
        for _ in 0..<(edit.turns % 4) {
            // A quarter turn clockwise as it shows (y points down), moved back into view.
            transform = transform.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: picture.height, ty: 0))
            picture = CGSize(width: picture.height, height: picture.width)
        }
        let kept = cropSize(width: picture.width, height: picture.height, aspect: edit.aspect)
        transform = transform.concatenating(CGAffineTransform(
            translationX: -(picture.width - kept.width) / 2, y: -(picture.height - kept.height) / 2))
        let render = size ?? CGSize(width: even(kept.width), height: even(kept.height))
        transform = transform.concatenating(CGAffineTransform(scaleX: render.width / kept.width, y: render.height / kept.height))

        let composition = AVMutableVideoComposition()
        composition.renderSize = render
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(rate > 0 ? min(rate.rounded(), 60) : 30))
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform, at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]
        return composition
    }

    /// Writes [file] with [edit] to [output], a new MP4, saying how far it has got (0…1). Stops when its task
    /// is cancelled.
    static func export(_ file: URL, _ edit: VideoEdit, to output: URL,
                       progress: @escaping @MainActor (Double) -> Void = { _ in }) async throws {
        try? FileManager.default.removeItem(at: output)
        do {
            try await write(file, edit, to: output, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: output)
            if error is CancellationError { throw error }
            throw DownloadError(message: String(localized: "Couldn't save the video."), log: [String(describing: error)])
        }
    }

    /// Edit video: [file] with [edit] as a new video in [folder] named after [name], which it returns.
    static func saveCopy(of file: URL, _ edit: VideoEdit, named name: String, in folder: URL,
                         progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let temporary = URL.temporaryDirectory.appendingPathComponent("edit-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await export(file, edit, to: temporary, progress: progress)
        let output = Downloader.destination(for: name, ext: "mp4", in: folder)
        try FileManager.default.moveItem(at: temporary, to: output)
        return output
    }

    /// Compress: [file] as a new video under [megabytes] MB, by [plan]. When the encoder went over, once more
    /// a little smaller ([again] says when it starts); still too big, it throws.
    static func compress(_ file: URL, to megabytes: Int, plan: Plan, named name: String, in folder: URL,
                         again: @escaping @MainActor () -> Void,
                         progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let target = Int64(megabytes) * 1_000_000
        let temporary = URL.temporaryDirectory.appendingPathComponent("compress-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        var plan = plan
        for attempt in 0..<2 {
            if attempt > 0 { await again() }
            let edit = VideoEdit(sound: plan.audioBitrate > 0, shortSide: plan.shortSide,
                                 videoBitrate: plan.videoBitrate, audioBitrate: plan.audioBitrate)
            try await export(file, edit, to: temporary, progress: progress)
            let got = Int64((try? temporary.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if got <= target {
                let output = Downloader.destination(for: name, ext: "mp4", in: folder)
                try FileManager.default.moveItem(at: temporary, to: output)
                return output
            }
            plan = lowered(plan, targetBytes: target, gotBytes: got)
        }
        throw DownloadError(message: String(localized: "Couldn't get it under \(megabytes) MB."))
    }

    private static func write(_ file: URL, _ edit: VideoEdit, to output: URL,
                              progress: @escaping @MainActor (Double) -> Void) async throws {
        let asset = AVURLAsset(url: file)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noPicture }
        var audio: AVAssetTrack?
        if edit.sound { audio = try await asset.loadTracks(withMediaType: .audio).first }
        let length = try await asset.load(.duration).seconds
        let start = min(max(0, edit.start), length)
        let end = max(start, min(edit.end ?? length, length))
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                end: CMTime(seconds: end, preferredTimescale: 600))
        let natural = try await video.load(.naturalSize)
        let own = try await video.load(.preferredTransform)
        let shown = CGRect(origin: .zero, size: natural).applying(own)
        let size = outputSize(width: shown.width, height: shown.height, edit: edit)
        let drawing = try await Self.composition(of: asset, track: video, edit: edit, size: size)
        let dataRate = try await video.load(.estimatedDataRate)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let pictures = AVAssetReaderVideoCompositionOutput(videoTracks: [video], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        pictures.videoComposition = drawing
        guard reader.canAdd(pictures) else { throw Failure.cannotRead }
        reader.add(pictures)

        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        var compression: [String: Any] = [AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
        // Edit keeps about the original's quality; Compress says how much.
        if let bitrate = edit.videoBitrate ?? (dataRate > 0 ? Int(dataRate) : nil) {
            compression[AVVideoAverageBitRateKey] = max(bitrate, 64_000)
        }
        let pictureInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: compression,
        ])
        pictureInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(pictureInput) else { throw Failure.cannotWrite }
        writer.add(pictureInput)

        var sound: (output: AVAssetReaderOutput, input: AVAssetWriterInput)?
        if let audio {
            let output = AVAssetReaderAudioMixOutput(audioTracks: [audio], audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 44_100,
                AVEncoderBitRateKey: edit.audioBitrate > 0 ? edit.audioBitrate : audioBitrate,
            ])
            input.expectsMediaDataInRealTime = false
            if reader.canAdd(output), writer.canAdd(input) {
                reader.add(output)
                writer.add(input)
                sound = (output: output as AVAssetReaderOutput, input: input)
            }
        }

        guard reader.startReading() else { throw reader.error ?? Failure.cannotRead }
        guard writer.startWriting() else { throw writer.error ?? Failure.cannotWrite }
        writer.startSession(atSourceTime: range.start)
        let seconds = max(range.duration.seconds, 0.01)
        let shownPercent = Counter()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let group = DispatchGroup()
                pump(pictureInput, from: pictures, reader: reader, group: group) { time in
                    let part = min(1, max(0, (time - range.start).seconds / seconds))
                    // A few updates, not one a frame.
                    guard Int(part * 100) != shownPercent.value else { return }
                    shownPercent.value = Int(part * 100)
                    Task { @MainActor in progress(part) }
                }
                if let sound { pump(sound.input, from: sound.output, reader: reader, group: group) }
                group.notify(queue: .global()) { done.resume() }
            }
        } onCancel: {
            reader.cancelReading()
        }
        if Task.isCancelled || reader.status == .cancelled {
            if writer.status == .writing { writer.cancelWriting() }
            throw CancellationError()
        }
        if reader.status == .failed || writer.status != .writing {
            if writer.status == .writing { writer.cancelWriting() }
            throw reader.error ?? writer.error ?? Failure.cannotWrite
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.cannotWrite }
        await progress(1)
    }

    /// Feeds [input] from [output] on a queue of its own until the reader runs out; [group] says when.
    private static func pump(_ input: AVAssetWriterInput, from output: AVAssetReaderOutput, reader: AVAssetReader,
                             group: DispatchGroup, reached: ((CMTime) -> Void)? = nil) {
        group.enter()
        let finished = Counter()
        input.requestMediaDataWhenReady(on: DispatchQueue(label: "com.anydrop.editor")) {
            while finished.value < 1, input.isReadyForMoreMediaData {
                if reader.status == .reading, let buffer = output.copyNextSampleBuffer() {
                    reached?(CMSampleBufferGetPresentationTimeStamp(buffer))
                    if !input.append(buffer) { finished.value = 1 }
                } else {
                    finished.value = 1
                }
                if finished.value == 1 {
                    input.markAsFinished()
                    group.leave()
                }
            }
        }
    }

    /// A number the export's queues share; each is only touched from one queue at a time.
    private final class Counter: @unchecked Sendable {
        var value = -1
    }
}
