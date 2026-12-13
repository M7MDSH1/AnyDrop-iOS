import AVFoundation
import Photos
import SwiftUI

enum DownloadDestination: String, CaseIterable, Codable {
    static let setting = "downloadDestination"

    case anyDrop, photos, both

    var title: LocalizedStringKey {
        switch self {
        case .anyDrop: "AnyDrop Library Only"
        case .photos: "Photos Library Only"
        case .both: "AnyDrop and Photos"
        }
    }

    static var current: Self {
        UserDefaults.standard.string(forKey: setting).flatMap(Self.init(rawValue:)) ?? .anyDrop
    }
}

/// Saves one file at a time with add-only access. The journal survives suspension and process restarts.
@MainActor @Observable
final class PhotoExports {
    enum Status: String, Codable, Error {
        case ready, queued, submitted, saved, permission, restricted, unsupported, noSpace, interrupted, failed

        /// Nothing left to do: the video is in AnyDrop, or its copy is in Photos.
        var isFinished: Bool { self == .ready || self == .saved }

        var title: LocalizedStringKey {
            switch self {
            case .ready: "Download complete"
            case .queued: "Waiting to save to Photos"
            case .submitted: "Check Photos before retrying"
            case .saved: "Saved to Photos"
            case .permission: "Photo Library permission required"
            case .restricted: "Photo Library access is restricted or unavailable"
            case .unsupported: "Unsupported video format or codec"
            case .noSpace: "Insufficient storage to save the video"
            case .interrupted, .failed: "Unable to save video"
            }
        }
    }

    struct Record: Codable, Identifiable {
        let id: String
        let filename: String
        let completed: Date
        let destination: DownloadDestination?
        var status: Status
        var convert = false
    }

    private(set) var records: [String: Record] = [:]
    private(set) var saving: String?
    var journalError = false
    @ObservationIgnored var libraryChanged: (() -> Void)?
    @ObservationIgnored private let journal: URL
    @ObservationIgnored private var active = false
    @ObservationIgnored private var journalReadable = true
    /// Finished downloads from before this launch leave the Deck, and so do those cleared from it.
    @ObservationIgnored private let launched = Date.now
    private var cleared: Set<String> = []
    /// When an undecodable journal was set aside; videos from before then are not saved to Photos again.
    @ObservationIgnored private var resetAt: Date?
    private var files: [String: URL] = [:]

    init(journal: URL = URL.applicationSupportDirectory.appendingPathComponent("PhotoExports.json")) {
        self.journal = journal
        do {
            let data = try Data(contentsOf: journal)
            records = try JSONDecoder().decode([String: Record].self, from: data)
        } catch is DecodingError {
            // A damaged journal, or one from another version, would block Photos for good: keep it aside, start over.
            let aside = journal.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            if (try? FileManager.default.moveItem(at: journal, to: aside)) != nil {
                resetAt = .now
            } else {
                journalReadable = false
            }
            journalError = true
        } catch {
            let underlying = error as NSError
            if underlying.domain != NSCocoaErrorDomain ||
                ![NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(underlying.code) {
                journalReadable = false
                journalError = true
            }
        }
    }

    var completedDownloads: [Record] {
        records.values.filter { record in
            record.destination != nil && (file(for: record) != nil || record.status == .saved)
        }.sorted { $0.completed > $1.completed }
    }

    /// What the Deck shows: saves still under way or needing a tap, and what finished since launch until cleared.
    var deckDownloads: [Record] {
        completedDownloads.filter { !cleared.contains($0.id) && (!$0.status.isFinished || $0.completed >= launched) }
    }

    func clearFinished() {
        cleared.formUnion(deckDownloads.filter(\.status.isFinished).map(\.id))
        // A receipt whose file is gone is no longer shown, so the journal can forget it.
        let kept = records.filter { files[$0.key] != nil }
        if kept.count != records.count { _ = persist(kept) }
    }

    func file(for record: Record) -> URL? { files[record.id] }

    func status(for file: URL) -> Status? { id(of: file).flatMap { records[$0]?.status } }

    func isSaving(_ file: URL) -> Bool { saving != nil && id(of: file) == saving }

    /// Reconcile by file tags so a rename preserves the receipt, and a launch can recover a finished download.
    func sync(with library: [URL]) {
        var updated = records
        var currentFiles: [String: URL] = [:]
        for file in library where isVideo(file) {
            guard let id = id(of: file) else { continue }
            currentFiles[id] = file
            guard updated[id] == nil,
                  let value = FileTags.get(FileTags.downloadDestination, of: file),
                  let destination = DownloadDestination(rawValue: value) else { continue }
            let date = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            // After a reset nothing says whether an older video already went to Photos, so it waits for a tap.
            let unknown = resetAt.map { date < $0 } ?? false
            updated[id] = Record(id: id, filename: file.lastPathComponent, completed: date, destination: destination,
                                 status: destination == .anyDrop || unknown ? .ready : .queued)
        }
        files = currentFiles
        // Forget receipts whose file is gone, unless the Deck still shows one (a Photos-only save).
        let shown = Set(deckDownloads.map(\.id))
        updated = updated.filter { currentFiles[$0.key] != nil || shown.contains($0.key) }
        if Set(updated.keys) != Set(records.keys) { _ = persist(updated) }
        startNext()
    }

    func setActive(_ active: Bool) {
        self.active = active
        guard active else { return }
        let authorized = Self.hasPermission(PHPhotoLibrary.authorizationStatus(for: .addOnly))
        var updated = records
        var changed = false
        for record in records.values where file(for: record) != nil {
            if record.status == .interrupted || (record.status == .permission && authorized) {
                updated[record.id]?.status = .queued
                changed = true
            }
        }
        if changed { _ = persist(updated) }
        for record in records.values where record.status == .saved { removeExportedOriginal(record) }
        startNext()
    }

    func request(_ file: URL, convert: Bool = false, retrySubmission: Bool = false) {
        guard canSaveToPhotos(file) else { return }
        let identifier = id(of: file) ?? UUID().uuidString
        if id(of: file) == nil { FileTags.set(FileTags.photoExportID, identifier, on: file) }
        guard id(of: file) == identifier else {
            journalError = true
            return
        }
        var record = records[identifier] ?? Record(id: identifier, filename: file.lastPathComponent, completed: .now,
                                                   destination: nil, status: .ready)
        guard saving != identifier, record.status != .saved, record.status != .queued,
              record.status != .submitted || retrySubmission else { return }
        record.convert = convert || record.convert
        guard change(record, to: .queued) else { return }
        files[identifier] = file
        startNext()
    }

    private func id(of file: URL) -> String? { FileTags.get(FileTags.photoExportID, of: file) }

    private func persist(_ updated: [String: Record]) -> Bool {
        guard journalReadable else {
            journalError = true
            return false
        }
        do {
            try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: journal, options: .atomic)
            records = updated
            return true
        } catch {
            journalError = true
            return false
        }
    }

    private func change(_ record: Record, to status: Status) -> Bool {
        var updated = records
        var record = record
        record.status = status
        updated[record.id] = record
        return persist(updated)
    }

    private func startNext() {
        guard active, saving == nil,
              let record = records.values.filter({ $0.status == .queued && file(for: $0) != nil })
                .min(by: { $0.completed < $1.completed }), let file = file(for: record) else { return }
        saving = record.id
        Task {
            let advance = await export(record, file: file)
            saving = nil
            if advance { startNext() }
        }
    }

    private func export(_ record: Record, file: URL) async -> Bool {
        guard id(of: file) == record.id else { return change(record, to: .failed) }
        let scratch = URL.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        do {
            try await Self.authorize()
            guard active else { return false }
            let media = try await Self.prepare(file, in: scratch, convert: record.convert)
            guard active else { return false }
            // Without read access an asset can't be verified after a process dies during a Photos transaction.
            // Record the submission before handing off the file so that a relaunch never posts it twice.
            guard change(record, to: .submitted) else { return false }
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = media.lastPathComponent
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: media, options: options)
            }
            guard change(record, to: .saved) else { return false }
            var saved = record
            saved.status = .saved
            removeExportedOriginal(saved)
            return true
        } catch {
            return change(record, to: Self.status(for: error))
        }
    }

    private func removeExportedOriginal(_ record: Record) {
        guard record.status == .saved, record.destination == .photos, !record.convert,
              let file = file(for: record), id(of: file) == record.id else { return }
        do {
            try FilesExport.keepSubtitle(of: file)
            let subtitle = Subtitles.file(of: file)
            try FileManager.default.removeItem(at: file)
            if let subtitle { try? FileManager.default.removeItem(at: subtitle) }
            files.removeValue(forKey: record.id)
            libraryChanged?()
        } catch {
            // Leave the original and its subtitles available. Try cleanup on the next activation.
        }
    }

    private static func hasPermission(_ authorization: PHAuthorizationStatus) -> Bool {
        authorization == .authorized || authorization == .limited
    }

    private static func authorize() async throws {
        var authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if authorization == .notDetermined {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        }
        guard hasPermission(authorization) else {
            throw authorization == .denied || authorization == .notDetermined ? Status.permission : Status.restricted
        }
    }

    private static func prepare(_ file: URL, in scratch: URL, convert: Bool) async throws -> URL {
        let asset = AVURLAsset(url: file)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let duration = try await asset.load(.duration).seconds
        guard let track = tracks.first, duration.isFinite, duration > 0, try await asset.load(.isPlayable) else {
            throw Status.unsupported
        }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        if !convert, ["mp4", "mov", "m4v"].contains(file.pathExtension.lowercased()) {
            let original = scratch.appendingPathComponent(file.lastPathComponent)
            // Keep the source readable through a rename or delete while Photos copies it.
            try FileManager.default.linkItem(at: file, to: original)
            return original
        }

        let preset = convert ? AVAssetExportPresetHighestQuality : AVAssetExportPresetPassthrough
        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(.mp4) else { throw Status.unsupported }
        session.metadata = (try? await asset.load(.metadata)) ?? []
        let output = scratch.appendingPathComponent(file.deletingPathExtension().lastPathComponent).appendingPathExtension("mp4")
        try await session.export(to: output, as: .mp4)
        if convert {
            let converted = AVURLAsset(url: output)
            guard let outputTrack = try await converted.loadTracks(withMediaType: .video).first else { throw Status.unsupported }
            let source = try await displaySize(of: track)
            let result = try await displaySize(of: outputTrack)
            guard result.width >= source.width, result.height >= source.height else { throw Status.unsupported }
        }
        return output
    }

    private static func displaySize(of track: AVAssetTrack) async throws -> CGSize {
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let display = CGRect(origin: .zero, size: size).applying(transform).standardized
        return display.size
    }

    private static func status(for error: Error) -> Status {
        if let status = error as? Status { return status }
        if let error = error as? PHPhotosError {
            switch error.code {
            case .accessUserDenied: return .permission
            case .accessRestricted, .libraryVolumeOffline: return .restricted
            case .notEnoughSpace: return .noSpace
            case .invalidResource, .requestNotSupportedForAsset, .changeNotSupported: return .unsupported
            case .operationInterrupted: return .interrupted
            default: return .failed
            }
        }
        if let error = error as? AVError {
            switch error.code {
            case .diskFull: return .noSpace
            case .fileFormatNotRecognized, .decoderNotFound, .operationNotSupportedForAsset: return .unsupported
            default: return .failed
            }
        }
        let cocoa = error as NSError
        if cocoa.domain == NSCocoaErrorDomain, cocoa.code == NSFileWriteOutOfSpaceError { return .noSpace }
        return .failed
    }
}
