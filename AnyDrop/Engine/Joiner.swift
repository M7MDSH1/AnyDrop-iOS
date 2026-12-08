import AVFoundation

enum JoinError: LocalizedError {
    case missingTrack(String)
    case cannotWrite

    var errorDescription: String? {
        switch self {
        case .missingTrack(let kind): return "No \(kind) to join"
        case .cannotWrite: return "Couldn't write the joined video"
        }
    }
}

/// Puts a video-only file and an audio-only file into one MP4 without re-encoding.
/// Apple's own tools do it: iOS apps can't run ffmpeg.
enum Joiner {
    static func join(video: URL, audio: URL, into output: URL) async throws {
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
            throw JoinError.missingTrack("video")
        }
        guard let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
            throw JoinError.missingTrack("audio")
        }
        let length = try await videoAsset.load(.duration)
        let audioLength = try await audioAsset.load(.duration)

        let mix = AVMutableComposition()
        guard let videoOut = mix.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioOut = mix.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw JoinError.cannotWrite }
        try videoOut.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: videoTrack, at: .zero)
        videoOut.preferredTransform = try await videoTrack.load(.preferredTransform)
        try audioOut.insertTimeRange(
            CMTimeRange(start: .zero, duration: CMTimeMinimum(length, audioLength)), of: audioTrack, at: .zero)

        try? FileManager.default.removeItem(at: output)
        guard let export = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough) else {
            throw JoinError.cannotWrite
        }
        try await export.export(to: output, as: .mp4)
    }
}
