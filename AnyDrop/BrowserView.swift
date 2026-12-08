import SwiftUI
import WebKit

/// Browse to a page, then Download hands it to the Deck to pick a quality, as in the Android app's browser.
struct BrowserView: View {
    @Environment(Store.self) private var store
    @Environment(Browser.self) private var browser
    /// What the address bar shows: the page's address, or what is being typed.
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        PageView(webView: browser.webView)
            .overlay { cover }
            .safeAreaInset(edge: .top, spacing: 0) { addressBar }
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
            .background(.page)
            .onChange(of: browser.address) { showAddress() }
            .onChange(of: typing) { showAddress() }
    }

    private func showAddress() {
        if !typing { typed = browser.address?.absoluteString ?? "" }
    }

    /// The address pill, with Reload or Stop, and the page's progress along its bottom edge.
    private var addressBar: some View {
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
                .onSubmit { browser.go(typed) }
                .accessibilityIdentifier("browse.address")
            if typing, !typed.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { typed = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.faint)
            } else if browser.loading {
                Button("Stop loading", systemImage: "xmark") { browser.webView.stopLoading() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.muted)
            } else if browser.address != nil {
                Button("Reload", systemImage: "arrow.clockwise") { browser.reload() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.muted)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .background(.field, in: .capsule)
        .overlay { Capsule().strokeBorder(.hairline) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.page)
        .overlay(alignment: .bottom) {
            if browser.loading {
                ProgressView(value: browser.progress)
                    .tint(Color.tangerine)
            }
        }
    }

    /// Back, Forward, Download and the desktop-site switch.
    private var controls: some View {
        HStack(spacing: 6) {
            iconButton("Back", "chevron.backward") { browser.webView.goBack() }
                .disabled(!browser.canGoBack)
            iconButton("Forward", "chevron.forward") { browser.webView.goForward() }
                .disabled(!browser.canGoForward)
            Button {
                guard let page = browser.page else { return }
                store.screen = .deck
                store.look(page.absoluteString)
            } label: {
                Label("Download", systemImage: "arrow.down.to.line")
            }
            .buttonStyle(.pill())
            .disabled(browser.page == nil)
            .accessibilityIdentifier("browse.download")
            iconButton("Desktop site", "desktopcomputer") { browser.toggleDesktopSite() }
                .background(browser.desktop ? Color.tangerineSoft : .clear, in: .circle)
                .accessibilityAddTraits(browser.desktop ? .isSelected : [])
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.page)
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

    /// In place of the page: why it didn't open, or the start page before the first one.
    @ViewBuilder private var cover: some View {
        if let failure = browser.failure {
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
                Button("Retry") { browser.reload() }
                    .buttonStyle(.pill(.tonal, small: true))
            }
            .card()
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.page)
        } else if browser.url == nil {
            VStack(spacing: 12) {
                AppMark()
                Text("Browse & download").font(.title3.weight(.semibold))
                Text("Open any site, then tap Download to pick a quality.")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.page)
        }
    }
}

/// The browser's one page and what the screen shows about it. It lives as long as the app, so the page
/// is still there after a visit to another tab.
@MainActor @Observable
final class Browser: NSObject, WKNavigationDelegate, WKUIDelegate {
    struct Failure {
        let url: URL?
        let message: String
    }

    let webView: WKWebView
    private(set) var url: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var loading = false
    private(set) var progress = 0.0
    /// The last page asked for didn't open.
    private(set) var failure: Failure?
    /// Sites are asked for their computer version, the way Safari on a Mac asks.
    private(set) var desktop = false
    @ObservationIgnored private var adRules: Task<Void, Never>?
    @ObservationIgnored private var adRuleList: WKContentRuleList?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []

    /// What the address bar shows: the page, or the one that didn't open.
    var address: URL? { failure?.url ?? url }
    /// The page Download hands to the Deck.
    var page: URL? { failure == nil ? url : nil }

    private static let macSafari =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    override init() {
        let setup = WKWebViewConfiguration()
        setup.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: setup)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        watching = [watch(\.url), watch(\.canGoBack), watch(\.canGoForward), watch(\.isLoading),
                    watch(\.estimatedProgress)]
        adRules = Task { await compileAdRules() }
    }

    /// Opens what was typed in the address bar.
    func go(_ text: String) {
        guard let url = WebAddress.url(for: text) else { return }
        Task {
            // Rules added after a page starts loading don't apply to it.
            await adRules?.value
            webView.load(URLRequest(url: url))
        }
    }

    /// Loads the page again, or tries again the one that didn't open.
    func reload() {
        if let failed = failure?.url {
            webView.load(URLRequest(url: failed))
        } else {
            webView.reload()
        }
    }

    func toggleDesktopSite() {
        desktop.toggle()
        webView.customUserAgent = desktop ? Self.macSafari : nil
        reload()
    }

    private func watch<Value>(_ path: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
        webView.observe(path) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        url = webView.url
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        loading = webView.isLoading
        progress = webView.estimatedProgress
    }

    private func compileAdRules() async {
        adRuleList = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AnyDropAds", encodedContentRuleList: AdBlock.rules)
        // Settings › Block ads; on until it's turned off.
        if UserDefaults.standard.object(forKey: "blockAds") as? Bool ?? true, let adRuleList {
            webView.configuration.userContentController.add(adRuleList)
        }
    }

    /// Settings › Block ads: turns the blocker on or off, then loads the page again.
    func blockAds(_ on: Bool) {
        Task {
            await adRules?.value
            guard let adRuleList else { return }
            let content = webView.configuration.userContentController
            content.remove(adRuleList)
            if on { content.add(adRuleList) }
            if url != nil { reload() }
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        // Cancelled: another page was asked for meanwhile.
        guard error.code != NSURLErrorCancelled else { return }
        failure = Failure(url: error.userInfo[NSURLErrorFailingURLErrorKey] as? URL, message: error.localizedDescription)
    }

    /// A link that opens a new window opens here instead. Windows a page opens by itself, the way
    /// pop-under ads do, don't open at all.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.navigationType == .linkActivated { webView.load(navigationAction.request) }
        return nil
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

/// The browser's WKWebView in SwiftUI (iOS 26's own WebView needs iOS 26). Browser makes it once, so
/// the page survives tab switches.
private struct PageView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
