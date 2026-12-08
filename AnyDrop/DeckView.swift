import SwiftUI

/// Paste, type or share a link, pick a quality, and watch it download.
struct DeckView: View {
    @Environment(Store.self) private var store

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    linkField
                    lookupView
                    if !store.jobs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Downloads").font(.title3.weight(.bold))
                            ForEach(store.jobs) { JobCard(job: $0) }
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(.page)
            // Like the Android app, the Deck is headed by the app's name.
            .navigationTitle(Text(verbatim: "AnyDrop"))
            // A tap when a download lands in the library.
            .sensoryFeedback(trigger: store.library.count) { old, new in new > old ? .success : nil }
        }
    }

    /// The link pill: what was pasted or typed, and the system's Paste button.
    private var linkField: some View {
        @Bindable var store = store
        return HStack(spacing: 10) {
            Image(systemName: "link")
                .foregroundStyle(.faint)
                .accessibilityHidden(true)
            TextField("Paste a link…", text: $store.link)
                .keyboardType(.URL)
                .textContentType(.URL)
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

    @ViewBuilder private var lookupView: some View {
        switch store.lookup {
        case .none:
            if store.jobs.isEmpty {
                VStack(spacing: 12) {
                    AppMark()
                    Text("Paste a link").font(.title3.weight(.semibold))
                    Text("Or share a link to AnyDrop from any app.")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 72)
            }
        case .looking:
            HStack(spacing: 12) {
                ProgressView()
                Text("Fetching…").foregroundStyle(.muted)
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
            ChoicesCard(found: found)
                // A new link starts again from its first choice.
                .id(found.link)
        }
    }
}

/// What a link offers: its title, the qualities to pick from, and Download.
private struct ChoicesCard: View {
    @Environment(Store.self) private var store
    let found: Found
    @State private var picked: Int

    init(found: Found) {
        self.found = found
        // Settings › Maximum quality; 0 (never set) means the best.
        _picked = State(initialValue: Choice.preferred(in: found.choices, upTo: UserDefaults.standard.integer(forKey: "maxHeight")))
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
            Text("Quality").sectionLabel()
            VStack(spacing: 8) {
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

/// One download on the Deck: how far it has got, or why it failed.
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
                Button {
                    store.cancel(job)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 30, height: 30)
                        .background(.field, in: .circle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.muted)
                .accessibilityLabel("Cancel")
            }
            if job.state == .downloading, let total = job.total, total > 0 {
                let done = Double(min(job.bytes, total)) / Double(total)
                HStack(spacing: 10) {
                    ProgressView(value: done)
                        .tint(Color.tangerine)
                    Text(done, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.muted)
                }
            }
            if failed {
                Button("Retry") { store.retry(job) }
                    .buttonStyle(.pill(.tonal, small: true))
            }
        }
        .card(padding: 14)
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
