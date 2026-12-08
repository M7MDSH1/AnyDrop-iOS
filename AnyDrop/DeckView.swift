import SwiftUI

/// Paste, type or share a link, pick what to download, and watch it download.
struct DeckView: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Paste a link…", text: $store.link)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { store.look(store.link) }
                            .accessibilityIdentifier("deck.link")
                        // The system's Paste button pastes without asking for permission each time.
                        PasteButton(payloadType: String.self) { paste($0) }
                            .labelStyle(.iconOnly)
                            .buttonBorderShape(.capsule)
                    }
                }
                lookupSection
                if !store.jobs.isEmpty {
                    Section {
                        ForEach(store.jobs) { JobRow(job: $0) }
                    }
                }
            }
            .navigationTitle("Deck")
        }
    }

    private func paste(_ strings: [String]) {
        Task { @MainActor in store.look(strings.first ?? "") }
    }

    @ViewBuilder private var lookupSection: some View {
        switch store.lookup {
        case .none:
            if store.jobs.isEmpty {
                ContentUnavailableView {
                    VStack(spacing: 12) {
                        AppMark()
                        Text("Paste a link")
                    }
                } description: {
                    Text("Or share a link to AnyDrop from any app.")
                }
                .listRowBackground(Color.clear)
            }
        case .looking:
            HStack(spacing: 12) {
                ProgressView()
                Text("Fetching…").foregroundStyle(.secondary)
            }
        case .failed(let link, let message):
            Section {
                Text(message)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("deck.error")
                Button("Retry") { store.look(link) }
            }
        case .found(let found):
            Section("Select what to download") {
                HStack(spacing: 12) {
                    AsyncImage(url: found.thumbnail) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.secondary.opacity(0.15)
                    }
                    .frame(width: 96, height: 54)
                    .clipShape(.rect(cornerRadius: 6))
                    .accessibilityHidden(true)
                    Text(found.title).font(.headline).lineLimit(3)
                }
                ForEach(Array(found.choices.enumerated()), id: \.offset) { index, choice in
                    Button {
                        store.download(choice, of: found)
                    } label: {
                        Label("Download \(choice.name)", systemImage: choice.isAudio ? "music.note" : "film")
                    }
                    .accessibilityIdentifier("choice.\(index)")
                }
            }
        }
    }
}

/// One download on the Deck: how far it has got, or why it failed.
struct JobRow: View {
    @Environment(Store.self) private var store
    let job: Job

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(job.title).font(.headline).lineLimit(2)
                Spacer()
                if case .failed = job.state {
                    Button("Retry") { store.retry(job) }
                        .buttonStyle(.borderless)
                }
                Button {
                    store.cancel(job)
                } label: {
                    Image(systemName: "xmark.circle.fill").imageScale(.large)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Cancel")
            }
            switch job.state {
            case .waiting:
                Text("Waiting…").font(.caption).foregroundStyle(.secondary)
            case .downloading:
                if let total = job.total, total > 0 {
                    ProgressView(value: Double(min(job.bytes, total)), total: Double(total))
                }
                Text("Downloading… \(job.bytes.formatted(.byteCount(style: .file)))")
                    .font(.caption).foregroundStyle(.secondary)
            case .joining:
                Text("Joining video and sound…").font(.caption).foregroundStyle(.secondary)
            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }
}

extension Choice {
    /// "720p · 25 MB", "Sound only · 3 MB", or "Best available".
    var name: String {
        let kind = isAudio ? String(localized: "Sound only") : height.map { "\($0)p" } ?? String(localized: "Best available")
        guard let size, size > 0 else { return kind }
        return "\(kind) · \(size.formatted(.byteCount(style: .file)))"
    }
}
