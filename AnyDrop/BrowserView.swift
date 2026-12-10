import SwiftUI
import UIKit
import WebKit

/// Browse to a page, then Download hands it to the Deck to pick a quality, as in the Android app's browser.
struct BrowserView: View {
    @Environment(Store.self) private var store
    @Environment(Browser.self) private var browser
    @AppStorage("blockAds") private var blockAds = true
    /// What the address bar shows: the page's address, or what is being typed.
    @State private var typed = ""
    @FocusState private var typing: Bool
    /// Go or a picked page keeps the bar's text until the page's address arrives.
    @State private var submitted = false
    @State private var showsTabs = false
    @State private var showsHistory = false
    @State private var editing: SiteEdit?
    @State private var wide = false

    var body: some View {
        let tab = browser.tab
        PageView(webView: tab.webView)
            .overlay { cover(tab) }
            .overlay(alignment: .top) { translateCard(tab) }
            .overlay(alignment: .bottom) { toast }
            .safeAreaInset(edge: .top, spacing: 0) { topBar(tab) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !wide {
                    controls(tab)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.page)
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 560 } action: { wide = $0 }
            .background(.page)
            .onChange(of: tab.address, initial: true) { showAddress() }
            .onChange(of: tab.id) {
                typing = false
                showAddress()
            }
            // Leaving the field without Go puts the page's address back.
            .onChange(of: typing) {
                if typing { submitted = false } else if !submitted { showAddress() }
            }
            .onAppear { tab.wake() }
            .sheet(isPresented: $showsTabs) { TabsView() }
            .sheet(isPresented: $showsHistory) { HistoryView { open($0) } }
            .sheet(item: $editing) { SiteForm(edit: $0) }
    }

    private func showAddress() {
        if !typing { typed = browser.tab.address?.absoluteString ?? "" }
    }

    /// Opens a page from the history or the start page in the tab on screen.
    private func open(_ address: String) {
        typing = false
        if let url = URL(string: address) {
            submitted = true
            typed = address
            browser.tab.open(url)
        }
    }

    private func topBar(_ tab: BrowserTab) -> some View {
        HStack(spacing: 6) {
            addressBar(tab)
                .frame(maxWidth: .infinity)
            if wide { controls(tab) }
        }
        .padding(.horizontal, wide ? 12 : 16)
        .padding(.vertical, wide ? 2 : 8)
        .background(.page)
        .overlay(alignment: .bottom) {
            if tab.loading, !tab.onStart {
                ProgressView(value: tab.progress)
                    .tint(Color.tangerine)
            }
        }
    }

    /// The address pill, with Reload or Stop.
    private func addressBar(_ tab: BrowserTab) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.faint)
                .accessibilityHidden(true)
            TextField("Search or type a link", text: $typed)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($typing)
                .onSubmit {
                    submitted = WebAddress.url(for: typed) != nil
                    typing = false
                    browser.go(typed)
                }
                .accessibilityIdentifier("browse.address")
            if typing, !typed.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { typed = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.faint)
            } else if tab.loading, !tab.onStart {
                Button("Stop loading", systemImage: "xmark") { tab.webView.stopLoading() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.muted)
            } else if tab.address != nil {
                Button("Reload", systemImage: "arrow.clockwise") { tab.reload() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.muted)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .background(.field, in: .capsule)
        .overlay { Capsule().strokeBorder(.hairline) }
    }

    /// Back, Forward, Download, the tabs and the menu.
    private func controls(_ tab: BrowserTab) -> some View {
        let download = {
            guard let page = tab.page else { return }
            store.screen = .deck
            store.look(page.absoluteString)
        }
        return HStack(spacing: 4) {
            iconButton("Back", "chevron.backward") { tab.back() }
                .disabled(!tab.canGoBackward)
            iconButton("Forward", "chevron.forward") { tab.webView.goForward() }
                .disabled(!tab.canGoForward || tab.onStart)
            Group {
                if wide {
                    iconButton("Download", "arrow.down.to.line", action: download)
                        .foregroundStyle(Color.tangerineText)
                } else {
                    Button("Download", systemImage: "arrow.down.to.line", action: download)
                        .buttonStyle(.pill())
                }
            }
            .disabled(tab.page == nil)
            .accessibilityIdentifier("browse.download")
            tabsButton
            menu(tab)
        }
    }

    /// How many tabs there are; opens the tab list.
    private var tabsButton: some View {
        Button {
            browser.tab.takePicture()
            showsTabs = true
        } label: {
            Text(verbatim: browser.tabs.count > 99 ? "99+" : String(browser.tabs.count))
                .font(.caption.weight(.bold))
                .minimumScaleFactor(0.6)
                .frame(width: 24, height: 24)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary, lineWidth: 2) }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(Text("Tabs: \(browser.tabs.count)"))
        .accessibilityIdentifier("browse.tabs")
    }

    /// The Android app's menu. What acts on the page is off on the start page.
    private func menu(_ tab: BrowserTab) -> some View {
        Menu {
            Button("New tab", systemImage: "plus.square.on.square") { browser.newTab() }
            Button("History", systemImage: "clock.arrow.circlepath") { showsHistory = true }
            Section {
                Toggle(isOn: Binding(get: { tab.desktop }, set: { _ in tab.toggleDesktopSite() })) {
                    Label("Desktop site", systemImage: "desktopcomputer")
                }
                Toggle(isOn: Binding(get: { browser.translates(tab.page) }, set: { on in
                    if on { tab.translate() } else { tab.showOriginal() }
                })) {
                    Label("Translate page", systemImage: "translate")
                }
                if blockAds {
                    Toggle(isOn: Binding(get: { browser.blocksAds(on: tab.page) }, set: { _ in browser.toggleAds(on: tab.page) })) {
                        Label("Block ads here", systemImage: "hand.raised")
                    }
                }
                Button("Add to start page", systemImage: "bookmark") {
                    guard let page = tab.page else { return }
                    editing = SiteEdit(name: Sites.suggestedName(title: tab.title, url: page.absoluteString),
                                       address: page.absoluteString, fromPage: true)
                }
                Button("Copy link", systemImage: "doc.on.doc") {
                    UIPasteboard.general.url = tab.page
                    browser.toast = Browser.Toast(text: String(localized: "Link copied"))
                }
                Button("Start page", systemImage: "house") { tab.showStart() }
            }
            .disabled(tab.page == nil)
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(Text("More"))
        .accessibilityIdentifier("browse.more")
    }

    private func iconButton(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(Text(title))
    }

    /// Over the page: the visited pages that match while typing, the start page, or why a page didn't open.
    @ViewBuilder private func cover(_ tab: BrowserTab) -> some View {
        let matches = typing ? Array(History.search(browser.history, typed).prefix(8)) : []
        if !matches.isEmpty {
            suggestions(matches)
        } else if tab.onStart {
            StartPage(edit: { editing = $0 }, seeAll: { showsHistory = true }, open: { open($0) })
        } else if let failure = tab.failure {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.statusRed)
                        .accessibilityHidden(true)
                    Text(failure.message)
                        .font(.subheadline)
                        .foregroundStyle(.statusRed)
                        .accessibilityIdentifier("browse.error")
                }
                Button("Retry") { tab.reload() }
                    .buttonStyle(.pill(.tonal, small: true))
            }
            .card()
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.page)
        }
    }

    /// While typing: the visited pages that match, newest first.
    private func suggestions(_ matches: [Visit]) -> some View {
        List {
            Section {
                ForEach(matches, id: \.self) { visit in
                    Button { open(visit.url) } label: { VisitRow(visit: visit) }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.surface)
                }
            } header: {
                if typed.isEmpty { Text("Recently visited") } else { Text("From history") }
            }
            Button("See all history") {
                typing = false
                showsHistory = true
            }
            .listRowBackground(Color.surface)
        }
        .scrollContentBackground(.hidden)
        .background(.page)
    }

    /// The Android app's translate message, under the address bar.
    @ViewBuilder private func translateCard(_ tab: BrowserTab) -> some View {
        if let state = tab.translation, !tab.onStart, !typing {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if state == .done {
                        Text("Page translated").font(.subheadline.weight(.semibold))
                    } else {
                        Text("Translate this page?").font(.subheadline.weight(.semibold))
                    }
                    Menu {
                        Picker("Translation language", selection: Binding(get: { browser.language },
                                                                         set: { browser.translate(to: $0) })) {
                            ForEach(languages, id: \.self) { code in
                                Text(verbatim: name(of: code)).tag(code)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: name(of: browser.language) + " · ")
                            Text("Google Translate")
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.caption)
                        .foregroundStyle(.muted)
                    }
                    .accessibilityLabel(Text("Translation language"))
                }
                Spacer(minLength: 8)
                switch state {
                case .working:
                    ProgressView()
                case .done:
                    Button("Show original") { tab.showOriginal() }
                        .buttonStyle(.pill(.tonal, small: true))
                case .offer:
                    Button("Translate") { tab.translate() }
                        .buttonStyle(.pill(small: true))
                }
                Button("Close", systemImage: "xmark") { tab.translation = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.faint)
            }
            .card(padding: 12)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .task(id: state) {
                // The offer goes after 12 seconds, the done message after 6.
                guard state != .working else { return }
                try? await Task.sleep(for: .seconds(state == .offer ? 12 : 6))
                if !Task.isCancelled, tab.translation == state { tab.translation = nil }
            }
        }
    }

    /// The card's languages by name, the one in use among them.
    private var languages: [String] {
        let codes = Translate.languages.contains(browser.language) ? Translate.languages : Translate.languages + [browser.language]
        return codes.sorted { name(of: $0).localizedStandardCompare(name(of: $1)) == .orderedAscending }
    }

    private func name(of code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    /// A moment's message over the controls; Switch shows a tab a link opened in.
    @ViewBuilder private var toast: some View {
        if let toast = browser.toast {
            HStack(spacing: 12) {
                Text(toast.text)
                    .font(.subheadline)
                if let id = toast.tab, let opened = browser.tabs.first(where: { $0.id == id }) {
                    Button("Switch") {
                        browser.select(opened)
                        browser.toast = nil
                    }
                    .buttonStyle(.pill(.tonal, small: true))
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, toast.tab == nil ? 18 : 6)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(.surface, in: .capsule)
            .overlay { Capsule().strokeBorder(.hairline) }
            .padding(.bottom, 12)
            .task(id: toast) {
                try? await Task.sleep(for: .seconds(toast.tab == nil ? 3 : 6))
                if !Task.isCancelled, browser.toast == toast { browser.toast = nil }
            }
        }
    }
}

/// The start page: the sites, which stand in for bookmarks, and the pages visited last.
private struct StartPage: View {
    @Environment(Browser.self) private var browser
    let edit: (SiteEdit) -> Void
    let seeAll: () -> Void
    let open: (String) -> Void
    @State private var removing: Site?

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                HStack(spacing: 14) {
                    AppMark(size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Browse & download").font(.headline)
                        Text("Open any site, then tap Download to pick a quality.")
                            .font(.subheadline)
                            .foregroundStyle(.muted)
                    }
                    Spacer(minLength: 0)
                }
                VStack(spacing: 14) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8, alignment: .top)],
                              spacing: 16) {
                        ForEach(Array(browser.sites.enumerated()), id: \.offset) { index, site in
                            SiteTile(name: site.name) { open(site.url) }
                                .contextMenu {
                                    Button("Edit", systemImage: "pencil") {
                                        edit(SiteEdit(old: site, name: site.name, address: site.url))
                                    }
                                    if index > 0 {
                                        Button("Move to top", systemImage: "arrow.up.to.line") { browser.moveToTop(site) }
                                    }
                                    Button("Remove", systemImage: "trash", role: .destructive) { removing = site }
                                }
                        }
                        SiteTile(name: String(localized: "Add site"), symbol: "plus") {
                            edit(SiteEdit(name: "", address: ""))
                        }
                    }
                    Text("Long-press a site to edit, move or remove it")
                        .font(.caption)
                        .foregroundStyle(.faint)
                        .multilineTextAlignment(.center)
                    if browser.sites != Sites.defaults {
                        Button("Restore default sites") { browser.restoreSites() }
                            .buttonStyle(.pill(.tonal, small: true))
                    }
                }
                if !browser.history.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Recently visited").sectionLabel()
                            Spacer()
                            Button("See all", action: seeAll)
                                .font(.subheadline)
                        }
                        ForEach(browser.history.prefix(5), id: \.self) { visit in
                            Button { open(visit.url) } label: { VisitRow(visit: visit) }
                                .buttonStyle(.plain)
                        }
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(.page)
        .alert("Remove site", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { site in
            Button("Remove", role: .destructive) { browser.remove(site) }
            Button("Cancel", role: .cancel) {}
        } message: { site in
            Text("Remove \(site.name) from the start page?")
        }
    }
}

/// A start-page site: the first letter of its name in a square, the name under it.
private struct SiteTile: View {
    let name: String
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if let symbol {
                        Image(systemName: symbol).font(.title2.weight(.semibold))
                    } else {
                        Text(verbatim: name.first.map { String($0).uppercased() } ?? "?").font(.title2.weight(.bold))
                    }
                }
                .foregroundStyle(symbol == nil ? Color.tangerineText : Color.muted)
                .frame(width: 56, height: 56)
                .background(symbol == nil ? Color.tangerineSoft : Color.field, in: .rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.hairline) }
                Text(verbatim: name)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityIdentifier("browse.site")
    }
}

/// What the address bar opens, by the Android app's rules: a link anywhere in the text, a local address,
/// a host name, or else a Google search.
enum WebAddress {
    static func url(for input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let link = text.firstMatch(of: #/https?://\S+/#) { return URL(string: String(link.output)) }
        if !text.contains(" ") {
            if text.wholeMatch(of: #/(localhost|127\.0\.0\.1)(:\d+)?(/.*)?/#) != nil { return URL(string: "http://" + text) }
            if text.wholeMatch(of: #/[\w-]+(\.[\w-]+)+(:\d+)?(/.*)?/#) != nil { return URL(string: "https://" + text) }
        }
        let words = text.addingPercentEncoding(withAllowedCharacters: .urlUnreserved) ?? text
        return URL(string: "https://www.google.com/search?q=" + words)
    }
}

/// The tab's WKWebView in SwiftUI (iOS 26's own WebView needs iOS 26). Each tab keeps its own web view, so its
/// page survives switching tabs and screens; this shows the one on screen.
private struct PageView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ box: UIView, context: Context) {
        guard webView.superview !== box else { return }
        box.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = box.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.addSubview(webView)
    }
}
