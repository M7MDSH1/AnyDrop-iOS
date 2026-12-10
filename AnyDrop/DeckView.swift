import SwiftUI

/// Paste, type or share a link, or type a name to search YouTube; pick a quality or the videos; watch them
/// download.
struct DeckView: View {
    @Environment(Store.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var wide = false

    private var showsLookup: Bool {
        if case .none = store.lookup { return false }
        return true
    }

    var body: some View {
        // Observe both collections here so the active rows and export receipts refresh together.
        let jobs = store.jobs
        let completed = store.photos.deckDownloads
        let hasDownloads = !jobs.isEmpty || !completed.isEmpty
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    linkField
                    let sideBySide = wide && !dynamicType.isAccessibilitySize && showsLookup && hasDownloads
                    let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
                    layout {
                        lookupView(showEmpty: !hasDownloads)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if hasDownloads {
                            downloads(jobs: jobs, completed: completed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(16)
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 620 } action: { wide = $0 }
            .scrollDismissesKeyboard(.interactively)
            .background(.page)
            // Like the Android app, the Deck is headed by the app's name.
            .navigationTitle(Text(verbatim: "AnyDrop"))
            // A tap when a download lands in the library.
            .sensoryFeedback(trigger: store.library.count) { old, new in new > old ? .success : nil }
            .mediaExportPresentation()
            .alert("Already downloaded", isPresented: asking, presenting: store.duplicate) { duplicate in
                Button("Replace") { store.replace(duplicate) }
                Button("Download anyway") { store.downloadAgain(duplicate) }
                Button("Cancel", role: .cancel) {}
            } message: { duplicate in
                if duplicate.copies.count == 1 {
                    Text("“\(duplicate.found.title)” is already downloaded. Replace the old one, download it again as a new file, or cancel?")
                } else {
                    Text("“\(duplicate.found.title)” is already downloaded \(duplicate.copies.count) times. Replace the oldest copy, download it again as a new file, or cancel?")
                }
            }
        }
    }

    /// The "Already downloaded" question is up while there is a duplicate.
    private var asking: Binding<Bool> {
        Binding(get: { store.duplicate != nil }, set: { if !$0 { store.duplicate = nil } })
    }

    /// The link pill: what was pasted or typed, and the system's Paste button.
    private var linkField: some View {
        @Bindable var store = store
        return HStack(spacing: 10) {
            Image(systemName: Store.isSearch(store.link) ? "magnifyingglass" : "link")
                .foregroundStyle(.faint)
                .accessibilityHidden(true)
            TextField("Paste a link, or search YouTube…", text: $store.link)
                // Safari's keyboard: a space bar for names, and "." for links.
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { store.look(store.link) }
                .accessibilityIdentifier("deck.link")
            if !store.link.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { store.link = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.faint)
            }
            // The system's Paste button pastes without asking for permission each time.
            PasteButton(payloadType: String.self) { paste($0) }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 52)
        .background(.field, in: .capsule)
        .overlay { Capsule().strokeBorder(.hairline) }
    }

    private func paste(_ strings: [String]) {
        Task { @MainActor in store.look(strings.first ?? "") }
    }

    @ViewBuilder private func lookupView(showEmpty: Bool) -> some View {
        switch store.lookup {
        case .none:
            if showEmpty {
                VStack(spacing: 12) {
                    AppMark()
                    Text("Paste a link, or type a name").font(.title3.weight(.semibold))
                    Text("A name searches YouTube. Or share a link to AnyDrop from any app.")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, verticalSizeClass == .compact ? 12 : 72)
            }
        case .looking(let text):
            HStack(spacing: 12) {
                ProgressView()
                Group {
                    if Store.isSearch(text) {
                        Text("Searching YouTube…")
                    } else {
                        Text("Fetching…")
                    }
                }
                .foregroundStyle(.muted)
            }
            .card()
        case .failed(let link, let message):
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.statusRed)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.statusRed)
                        .accessibilityIdentifier("deck.error")
                }
                Button("Retry") { store.look(link) }
                    .buttonStyle(.pill(.tonal, small: true))
            }
            .card()
        case .found(let found):
            // A new link starts again from its first choice, or with its own picks.
            if found.entries.isEmpty {
                ChoicesCard(found: found)
                    .id(found.link)
            } else {
                EntriesCard(found: found)
                    .id(found.link)
            }
        }
    }

    /// The downloads, with Pause all or Resume all when there are several, and Clear finished.
    private func downloads(jobs: [Job], completed: [PhotoExports.Record]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Downloads").font(.title3.weight(.bold))
                Spacer(minLength: 8)
                if jobs.filter({ $0.state == .waiting || $0.state == .downloading }).count > 1 {
                    Button("Pause all") { store.pauseAll() }
                        .buttonStyle(.pill(.tonal, small: true))
                } else if jobs.filter({ $0.state == .paused }).count > 1 {
                    Button("Resume all") { store.resumeAll() }
                        .buttonStyle(.pill(.tonal, small: true))
                }
                if completed.contains(where: \.status.isFinished) {
                    Button("Clear finished") { store.photos.clearFinished() }
                        .buttonStyle(.pill(.tonal, small: true))
                        .accessibilityIdentifier("deck.clearFinished")
                }
            }
            ForEach(jobs) { JobCard(job: $0) }
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(completed) { record in
                    completedDownload(record)
                }
            }
        }
    }

    private func completedDownload(_ record: PhotoExports.Record) -> some View {
        let file = store.photos.file(for: record)
        let name = file.map(title(of:)) ?? URL(fileURLWithPath: record.filename).deletingPathExtension().lastPathComponent
        return VStack(alignment: .leading, spacing: 8) {
            Text(name)
                .font(.headline)
                .lineLimit(2)
            Group {
                if let file, record.status != .ready {
                    PhotoExportStatus(file: file)
                } else {
                    Text(record.status.title)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.muted)
            if let file {
                SaveToPhotosButton(file: file)
                    .buttonStyle(.borderless)
                Menu {
                    SaveToFilesActions(file: file)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("deck.download.\(name)")
    }
}

/// What a link offers: its title, the qualities to pick from, and Download.
private struct ChoicesCard: View {
    @Environment(Store.self) private var store
    @AppStorage("audioLanguages") private var audioLanguages = false
    @AppStorage("subtitles") private var subtitles = false
    let found: Found
    @State private var picked: Int

    init(found: Found) {
        self.found = found
        // Settings › Maximum quality; 0 (never set) means the best.
        _picked = State(initialValue: Choice.preferred(in: found.choices, upTo: UserDefaults.standard.integer(forKey: "maxHeight")))
    }

    /// A language's name in the app's language: "English", "العربية".
    static func language(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                AsyncImage(url: found.thumbnail) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.field.overlay {
                        Image(systemName: "film").foregroundStyle(.faint)
                    }
                }
                .frame(width: 112, height: 63)
                .clipShape(.rect(cornerRadius: 14))
                .accessibilityHidden(true)
                Text(found.title).font(.headline).lineLimit(3)
            }
            if found.inPlaylist {
                VStack(alignment: .leading, spacing: 8) {
                    Text("This video is part of a playlist.")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                    Button("Get the whole playlist") { store.look(found.link, playlist: true) }
                        .buttonStyle(.pill(.tonal, small: true))
                }
            }
            Text("Quality").sectionLabel()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 8)], spacing: 8) {
                ForEach(Array(found.choices.enumerated()), id: \.offset) { index, choice in
                    Button {
                        picked = index
                    } label: {
                        ChoiceLabel(choice: choice, picked: index == picked)
                    }
                    .buttonStyle(ChoiceStyle(picked: index == picked))
                    .accessibilityAddTraits(index == picked ? .isSelected : [])
                    .accessibilityIdentifier("choice.\(index)")
                }
            }
            // Settings › Media: a dubbed or translated voice, and subtitles to save with the video.
            if audioLanguages, found.voices.count > 1 {
                Text("Voice").sectionLabel()
                Picker("Voice", selection: Binding<String?>(
                    get: { store.voice ?? found.voices.first },
                    set: { store.voice = $0 == found.voices.first ? nil : $0 })) {
                    ForEach(found.voices, id: \.self) { code in
                        Text(Self.language(code)).tag(Optional(code))
                    }
                }
                .pickerStyle(.menu)
                .tint(Color.tangerineText)
                .accessibilityIdentifier("deck.voice")
            }
            if subtitles, !found.subtitles.isEmpty, found.choices.indices.contains(picked), !found.choices[picked].isAudio {
                Text("Subtitles").sectionLabel()
                Picker("Subtitles", selection: Binding<String?>(
                    get: { store.subtitleLanguage }, set: { store.subtitleLanguage = $0 })) {
                    Text("None").tag(String?.none)
                    ForEach(found.subtitles, id: \.self) { code in
                        Text(Self.language(code)).tag(Optional(code))
                    }
                }
                .pickerStyle(.menu)
                .tint(Color.tangerineText)
                .accessibilityIdentifier("deck.subtitles")
            }
            Button {
                guard found.choices.indices.contains(picked) else { return }
                store.download(found.choices[picked], of: found)
            } label: {
                Label("Download", systemImage: "arrow.down.to.line")
            }
            .buttonStyle(.pill())
            .disabled(found.choices.isEmpty)
            .accessibilityIdentifier("deck.download")
        }
        .card()
        .sensoryFeedback(.selection, trigger: picked)
    }
}

/// The videos of a playlist, a post or a search: pick some, as videos or as sound only, and download them.
private struct EntriesCard: View {
    @Environment(Store.self) private var store
    let found: Found
    @State private var picked: Set<Int>
    @State private var sound = false

    init(found: Found) {
        self.found = found
        // As in the Android app: a search starts with none picked, a playlist or a post with all.
        _picked = State(initialValue: found.isSearch ? [] : Set(found.entries.map(\.id)))
    }

    /// A YouTube playlist gives each video's own link; a post's videos are its items.
    private var isPlaylist: Bool { !found.isSearch && found.entries.contains { $0.url != nil } }
    private var allPicked: Bool { picked.count == found.entries.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if found.isSearch {
                        Text("YouTube results, \(found.entries.count) videos")
                    } else if isPlaylist {
                        Text("Playlist, \(found.entries.count) videos")
                    } else {
                        Text("\(found.entries.count) items")
                    }
                }
                .font(.headline)
                Group {
                    if isPlaylist {
                        Text("Pick the videos to download, or download them all.")
                    } else {
                        Text("Pick the ones to download, as video or as sound only.")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.muted)
            }
            Picker("Download as", selection: $sound) {
                Text("Video").tag(false)
                Text("Sound only").tag(true)
            }
            .pickerStyle(.segmented)
            HStack {
                Spacer()
                Button {
                    picked = allPicked ? [] : Set(found.entries.map(\.id))
                } label: {
                    if allPicked {
                        Text("Clear all")
                    } else {
                        Text("Select all")
                    }
                }
                .buttonStyle(.pill(.tonal, small: true))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 8)], spacing: 8) {
                ForEach(found.entries) { entry in
                    Button {
                        if picked.contains(entry.id) {
                            picked.remove(entry.id)
                        } else {
                            picked.insert(entry.id)
                        }
                    } label: {
                        EntryRow(entry: entry, picked: picked.contains(entry.id))
                    }
                    .buttonStyle(ChoiceStyle(picked: picked.contains(entry.id)))
                    .accessibilityAddTraits(picked.contains(entry.id) ? .isSelected : [])
                    .accessibilityIdentifier("entry.\(entry.item)")
                }
            }
            Button {
                store.download(found.entries.filter { picked.contains($0.id) }, of: found, sound: sound)
            } label: {
                Label("Download (\(picked.count))", systemImage: "arrow.down.to.line")
            }
            .buttonStyle(.pill())
            .disabled(picked.isEmpty)
            .accessibilityIdentifier("deck.download")
        }
        .card()
        .sensoryFeedback(.selection, trigger: picked)
    }
}

/// One video of a list: its picture and length, its title and who made it, and a check mark.
private struct EntryRow: View {
    let entry: Entry
    let picked: Bool

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: entry.thumbnail.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.field.overlay {
                    Image(systemName: "film").foregroundStyle(.faint)
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(.rect(cornerRadius: 10))
            .overlay(alignment: .bottomTrailing) {
                if let length = entry.length {
                    Text(length)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.black.opacity(0.7), in: .rect(cornerRadius: 4))
                        .padding(4)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let uploader = entry.uploader, !uploader.isEmpty {
                    Text(uploader)
                        .font(.caption)
                        .foregroundStyle(.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(picked ? Color.tangerine : Color.faint)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
    }
}

/// One quality, with a radio mark: "720p ··· 25 MB".
private struct ChoiceLabel: View {
    let choice: Choice
    let picked: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: picked ? "largecircle.fill.circle" : "circle")
                .font(.title3)
                .foregroundStyle(picked ? Color.tangerine : Color.faint)
                .accessibilityHidden(true)
            Text(choice.kind).font(.body.weight(.semibold))
            Spacer(minLength: 8)
            if let size = choice.size, size > 0 {
                Text(size.formatted(.byteCount(style: .file)))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.muted)
            }
        }
    }
}

/// The option rows: soft tangerine with a tangerine edge when picked.
private struct ChoiceStyle: ButtonStyle {
    let picked: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(picked ? Color.tangerineSoft : Color.field, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(picked ? Color.tangerine : Color.hairline, lineWidth: picked ? 1.5 : 1)
            }
            .contentShape(.rect(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// One download on the Deck: how far it has got, Pause, and Resume, Retry or Remove when it has stopped.
struct JobCard: View {
    @Environment(Store.self) private var store
    let job: Job

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: failed ? "exclamationmark.triangle.fill" : job.choice.isAudio ? "music.note" : "film")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(failed ? Color.statusRed : Color.tangerineText)
                    .frame(width: 40, height: 40)
                    .background(.field, in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(failed ? Color.statusRed : Color.muted)
                }
                Spacer(minLength: 0)
                switch job.state {
                case .waiting, .downloading:
                    iconButton("Pause", "pause.fill") { store.pause(job) }
                case .paused, .failed:
                    iconButton("Remove from list", "xmark") { store.remove(job) }
                case .joining:
                    EmptyView()
                }
            }
            if job.state == .downloading || job.state == .paused, let total = job.total, total > 0 {
                let done = Double(min(job.bytes, total)) / Double(total)
                HStack(spacing: 10) {
                    ProgressView(value: done)
                        .tint(job.state == .paused ? Color.faint : Color.tangerine)
                    Text(done, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.muted)
                }
            }
            if job.state == .paused {
                Button("Resume") { store.resume(job) }
                    .buttonStyle(.pill(.tonal, small: true))
            } else if failed {
                Button("Retry") { store.resume(job) }
                    .buttonStyle(.pill(.tonal, small: true))
            }
        }
        .card(padding: 14)
    }

    private func iconButton(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .frame(width: 30, height: 30)
                .background(.field, in: .circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.muted)
        .accessibilityLabel(Text(title))
    }

    private var failed: Bool {
        if case .failed = job.state { return true }
        return false
    }

    private var status: String {
        switch job.state {
        case .waiting: String(localized: "Waiting…")
        case .downloading: String(localized: "Downloading… \(job.bytes.formatted(.byteCount(style: .file)))")
        case .joining: String(localized: "Joining video and sound…")
        case .paused: String(localized: "Paused")
        case .failed(let message): message
        }
    }
}

extension Choice {
    /// "720p", "Sound only" or "Best available".
    var kind: String {
        isAudio ? String(localized: "Sound only") : height.map { "\($0)p" } ?? String(localized: "Best available")
    }

    /// The choice picked at first: the tallest video up to [maxHeight] (0: no limit, the first and best),
    /// else the smallest video.
    static func preferred(in choices: [Choice], upTo maxHeight: Int) -> Int {
        guard maxHeight > 0 else { return 0 }
        let videos = choices.indices.compactMap { index -> (index: Int, height: Int)? in
            choices[index].isAudio ? nil : choices[index].height.map { (index: index, height: $0) }
        }
        if let best = videos.filter({ $0.height <= maxHeight }).max(by: { $0.height < $1.height }) { return best.index }
        return videos.min(by: { $0.height < $1.height })?.index ?? 0
    }
}
