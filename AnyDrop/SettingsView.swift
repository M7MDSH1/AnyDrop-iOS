import SwiftUI
import UIKit

/// The Android app's settings that mean something on iPhone, and About.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Browser.self) private var browser
    @AppStorage("maxHeight") private var maxHeight = 0
    @AppStorage("blockAds") private var blockAds = true
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("audioLanguages") private var audioLanguages = false
    @AppStorage("subtitles") private var subtitles = false
    @AppStorage(DownloadDestination.setting) private var downloadDestination = DownloadDestination.anyDrop

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// What the downloads take, together.
    private var storage: String {
        let bytes = store.library.reduce(Int64(0)) { total, file in
            total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return bytes.formatted(.byteCount(style: .file))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Maximum quality", selection: $maxHeight) {
                        Text("Best available").tag(0)
                        Text("Up to 4K (2160p)").tag(2160)
                        Text("Up to 1080p").tag(1080)
                        Text("Up to 720p").tag(720)
                        Text("Up to 480p").tag(480)
                    }
                    LabeledContent("Storage", value: storage)
                    Picker("Download destination", selection: $downloadDestination) {
                        ForEach(DownloadDestination.allCases, id: \.self) { destination in
                            Text(destination.title).tag(destination)
                        }
                    }
                    Toggle("Automatically Save Videos to Photos", isOn: Binding(
                        get: { downloadDestination != .anyDrop },
                        set: { downloadDestination = $0 ? .both : .anyDrop }
                    ))
                    .tint(Color.tangerine)
                } header: {
                    Text("Downloads")
                } footer: {
                    Text("Videos follow the destination selected when queued. Audio and subtitles stay in Files under On My iPhone › AnyDrop.")
                }
                Section {
                    Toggle("Audio languages", isOn: $audioLanguages)
                        .tint(Color.tangerine)
                    Toggle("Subtitles", isOn: $subtitles)
                        .tint(Color.tangerine)
                } header: {
                    Text("Media")
                } footer: {
                    Text("Audio languages: pick a dubbed or translated voice when a video has several. Subtitles: offer a video's subtitles to save with it.")
                }
                Section("Browser") {
                    Toggle("Block ads", isOn: $blockAds)
                        .tint(Color.tangerine)
                        .onChange(of: blockAds) { browser.blockAds(blockAds) }
                    NavigationLink("Signed-in sites") { SignInsView() }
                }
                Section("App") {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag(0)
                        Text("Light").tag(1)
                        Text("Dark").tag(2)
                    }
                    // iOS keeps each app's language in its own Settings page.
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        Link("Language", destination: settings)
                    }
                    if let code = URL(string: "https://github.com/M7MDSH1/AnyDrop-iOS") {
                        Link("Source code", destination: code)
                    }
                }
                UpdatesSection()
                Section {
                    VStack(spacing: 8) {
                        AppMark(size: 56)
                        Text(verbatim: "AnyDrop v\(version)")
                            .font(.headline)
                            .accessibilityIdentifier("settings.version")
                        Text("Download, keep and play media from anywhere")
                            .font(.subheadline)
                            .foregroundStyle(.muted)
                        Text("Created by M7MDSH · © 2026")
                            .font(.caption)
                            .foregroundStyle(.faint)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(.page)
            .navigationTitle("Settings")
        }
    }
}

/// Settings › Updates: which version this is, and whether GitHub has a newer one. An iPhone can't install it
/// from here, so a newer one opens its page.
private struct UpdatesSection: View {
    @Environment(Updates.self) private var updates

    var body: some View {
        Section {
            HStack(spacing: 10) {
                status
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                    .accessibilityIdentifier("settings.update")
                Spacer(minLength: 8)
                if updates.status == .checking { ProgressView() }
            }
            if case .available(let release) = updates.status {
                Link("Open page", destination: release.page)
            } else if updates.status == .checking {
                Button("Checking…") {}
                    .disabled(true)
            } else {
                Button("Check for updates") {
                    Task { await updates.check() }
                }
            }
        } header: {
            Text("Updates")
        }
    }

    @ViewBuilder private var status: some View {
        switch updates.status {
        case .idle:
            Text("You have version \(updates.version).")
        case .checking:
            Text("Checking for updates…")
        case .upToDate:
            Text("You have the latest version (v\(updates.version))")
        case .failed:
            Text("Couldn't reach GitHub. Check your connection and try again.")
        case .available(let release):
            Text("Version \(release.version) is out (you have \(updates.version)).")
        }
    }
}

/// The sites that keep the Browser signed in. Downloads use those sign-ins; sign out of a site here.
struct SignInsView: View {
    @State private var sites: [String]?
    @State private var leaving: String?
    @State private var asking = false

    private var leavingSite: String { leaving ?? "" }

    var body: some View {
        List {
            Section {
                ForEach(sites ?? [], id: \.self) { site in
                    HStack {
                        Text(site)
                        Spacer(minLength: 8)
                        Button("Sign out") {
                            leaving = site
                            asking = true
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("signin.out.\(site)")
                    }
                    .listRowBackground(Color.surface)
                }
            } footer: {
                Text("To download videos only signed-in people can see, sign in to the site in the Browser. Public posts need no sign-in.")
            }
        }
        .overlay {
            if sites?.isEmpty == true {
                Text("Not signed in to any site.")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
            }
        }
        .scrollContentBackground(.hidden)
        .background(.page)
        .navigationTitle("Signed-in sites")
        .task { sites = await SignIns.sites() }
        .alert(Text("Sign out of \(leavingSite)?"), isPresented: $asking, presenting: leaving) { site in
            Button("Sign out", role: .destructive) {
                Task {
                    await SignIns.signOut(of: site)
                    sites = await SignIns.sites()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { site in
            Text("You'll be signed out of your \(site) account in AnyDrop.")
        }
    }
}
