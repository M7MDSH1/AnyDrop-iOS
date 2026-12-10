import SwiftUI
import UIKit

struct FilesExport: Identifiable {
    let id = UUID()
    let urls: [URL]
    let scratch: URL

    init(file: URL, includeVideo: Bool = true, includeSubtitle: Bool = false) throws {
        let folder = URL.temporaryDirectory.appendingPathComponent("files-\(id.uuidString)", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        do {
            if includeVideo {
                let snapshot = folder.appendingPathComponent(file.lastPathComponent)
                // A Photos-only save can remove the library file while the picker is open.
                try manager.linkItem(at: file, to: snapshot)
                files.append(snapshot)
            }
            if includeSubtitle, let source = Subtitles.file(of: file) {
                let subtitle = Self.namedSubtitle(source, for: file, in: folder)
                try manager.copyItem(at: source, to: subtitle)
                files.append(subtitle)
            }
            guard !files.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        urls = files
        scratch = folder
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: scratch)
    }

    /// Keep the subtitle visible in AnyDrop after removing a Photos-only video.
    static func keepSubtitle(of video: URL) throws {
        guard let source = Subtitles.file(of: video) else { return }
        let folder = video.deletingLastPathComponent()
        let name = namedSubtitle(source, for: video, in: folder)
        let manager = FileManager.default
        if manager.contentsEqual(atPath: source.path, andPath: name.path) { return }
        try manager.copyItem(at: source, to: name)
    }

    private static func namedSubtitle(_ source: URL, for video: URL, in folder: URL) -> URL {
        folder.appendingPathComponent(video.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(source.pathExtension)
    }
}

private struct FilesPicker: UIViewControllerRepresentable {
    let export: FilesExport
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: export.urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: () -> Void

        init(finish: @escaping () -> Void) { self.finish = finish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish() }
    }
}

enum MediaExportRequest {
    case files(URL, includeVideo: Bool, includeSubtitle: Bool)
    case convert(URL)
    case retrySubmission(URL)
}

extension EnvironmentValues {
    @Entry var requestMediaExport: (MediaExportRequest) -> Void = { _ in }
}

extension View {
    func mediaExportPresentation() -> some View { modifier(MediaExportPresentation()) }
}

private struct MediaExportPresentation: ViewModifier {
    @Environment(Store.self) private var store
    @State private var files: FilesExport?
    @State private var conversion: URL?
    @State private var uncertain: URL?
    @State private var filesFailed = false

    func body(content: Content) -> some View {
        content
            .environment(\.requestMediaExport, present)
            .sheet(item: $files) { export in
                FilesPicker(export: export)
                    .onDisappear { export.cleanUp() }
            }
            .alert("Unable to prepare files for export", isPresented: $filesFailed) {
                Button("OK", role: .cancel) {}
            }
            .alert("Convert and Save to Photos", isPresented: presenting($conversion), presenting: conversion) { file in
                Button("Convert and Save") { store.photos.request(file, convert: true) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Conversion creates an MP4 copy and may change its quality. The original stays in AnyDrop.")
            }
            .alert("Check Photos before retrying", isPresented: presenting($uncertain), presenting: uncertain) { file in
                Button("Retry saving") { store.photos.request(file, retrySubmission: true) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The last save was interrupted. Retry only if the video is missing from Photos.")
            }
    }

    private func presenting(_ value: Binding<URL?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func present(_ request: MediaExportRequest) {
        switch request {
        case let .files(file, includeVideo, includeSubtitle):
            do { files = try FilesExport(file: file, includeVideo: includeVideo, includeSubtitle: includeSubtitle) }
            catch { filesFailed = true }
        case let .convert(file): conversion = file
        case let .retrySubmission(file): uncertain = file
        }
    }
}

struct SaveToFilesActions: View {
    let file: URL
    @Environment(\.requestMediaExport) private var export

    var body: some View {
        Button("Save to Files", systemImage: "folder") {
            export(.files(file, includeVideo: true, includeSubtitle: false))
        }
        if let subtitle = Subtitles.file(of: file), FileManager.default.fileExists(atPath: subtitle.path) {
            Button("Save Subtitles to Files", systemImage: "captions.bubble") {
                export(.files(file, includeVideo: false, includeSubtitle: true))
            }
            Button("Save Video and Subtitles to Files", systemImage: "folder.badge.plus") {
                export(.files(file, includeVideo: true, includeSubtitle: true))
            }
        }
    }
}

struct SaveToPhotosButton: View {
    let file: URL
    @Environment(Store.self) private var store
    @Environment(\.requestMediaExport) private var export

    var body: some View {
        if !canSaveToPhotos(file) {
            EmptyView()
        } else if store.photos.isSaving(file) {
            Label("Saving to Photos…", systemImage: "photo.on.rectangle")
        } else {
            switch store.photos.status(for: file) {
            case .saved:
                Label("Already saved to Photos", systemImage: "checkmark.circle")
            case .queued:
                Label("Waiting to save to Photos", systemImage: "clock")
            case .submitted:
                Button("Retry saving", systemImage: "arrow.clockwise") { export(.retrySubmission(file)) }
            case .permission:
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link(destination: settings) { Label("Open iOS Settings", systemImage: "gear") }
                }
            case .unsupported:
                Button("Convert and Save to Photos", systemImage: "film") { export(.convert(file)) }
            case .restricted, .noSpace, .interrupted, .failed:
                Button("Retry saving", systemImage: "arrow.clockwise") { store.photos.request(file) }
            case .ready, nil:
                Button("Save to Photos", systemImage: "photo.on.rectangle") { store.photos.request(file) }
            }
        }
    }
}

struct PhotoExportStatus: View {
    let file: URL
    @Environment(Store.self) private var store

    var body: some View {
        if store.photos.isSaving(file) {
            Text("Saving to Photos…").accessibilityIdentifier("photos.status")
        } else if let status = store.photos.status(for: file), status != .ready {
            Text(status.title).accessibilityIdentifier("photos.status")
        }
    }
}
