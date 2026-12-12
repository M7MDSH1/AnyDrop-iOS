import SwiftUI
import UIKit
import WebKit

/// The Browser's tabs, history, start-page sites and what it keeps per site. It lives as long as the app,
/// so pages are still there after a visit to another screen; the tabs are kept for the next launch too.
@MainActor @Observable
final class Browser {
    /// A moment's message over the page; one about a tab can switch to it.
    struct Toast: Equatable {
        let id = UUID()
        let text: String
        var tab: BrowserTab.ID?
    }

    private(set) var tabs: [BrowserTab]
    /// The tab on screen.
    private(set) var tab: BrowserTab
    private(set) var history: [Visit]
    private(set) var sites: [Site]
    /// Sites where "Block ads here" is off.
    private(set) var adsAllowed: Set<String>
    /// Sites translated whenever one of their pages opens.
    private(set) var translated: Set<String>
    /// The language pages are translated into, as Google's translator names it.
    private(set) var language: String
    var toast: Toast?
    @ObservationIgnored private(set) var adRuleList: WKContentRuleList?
    @ObservationIgnored private var adRules: Task<Void, Never>?
    /// Sites offered a translation since AnyDrop started: once a site is enough.
    @ObservationIgnored private var offered: Set<String> = []

    init() {
        let defaults = UserDefaults.standard
        let saved = PrivateState.load(Saved.self, .browserTabs)
        var restored = (saved?.tabs ?? []).map { BrowserTab(url: $0.url, title: $0.title) }
        if restored.isEmpty { restored = [BrowserTab(url: nil)] }
        tabs = restored
        tab = restored[min(max(saved?.current ?? 0, 0), restored.count - 1)]
        history = PrivateState.load([Visit].self, .browserHistory) ?? []
        sites = PrivateState.load([Site].self, .browserSites) ?? Sites.defaults
        adsAllowed = Set(defaults.stringArray(forKey: "adsAllowedSites") ?? [])
        translated = Set(defaults.stringArray(forKey: "translatedSites") ?? [])
        language = defaults.string(forKey: "translateTo") ?? Translate.language(of: Locale.preferredLanguages.first ?? "en")
        for tab in restored { tab.browser = self }
        adRules = Task { await compileAdRules() }
    }

    // MARK: Tabs

    /// Shows [tab]; a page kept from the last launch loads now.
    func select(_ tab: BrowserTab) {
        // The tab being left keeps a picture of its page for the tab list.
        if tab !== self.tab { self.tab.takePicture() }
        self.tab = tab
        tab.wake()
        saveTabs()
    }

    /// A new tab: on the start page, shown; or on [url] right after [opener], behind it (Open in new tab).
    @discardableResult
    func newTab(_ url: URL? = nil, after opener: BrowserTab? = nil) -> BrowserTab {
        let new = BrowserTab(url: nil)
        new.browser = self
        let index = opener.flatMap { opener in tabs.firstIndex { $0 === opener } }.map { $0 + 1 } ?? tabs.count
        tabs.insert(new, at: index)
        if let url { new.open(url) }
        if opener == nil { select(new) } else { saveTabs() }
        return new
    }

    /// Closes [closing]; the next tab shows if it was on screen, else the one before. The last tab closed
    /// leaves a new one on the start page.
    func close(_ closing: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0 === closing }) else { return }
        closing.close()
        tabs.remove(at: index)
        if tabs.isEmpty {
            let fresh = BrowserTab(url: nil)
            fresh.browser = self
            tabs = [fresh]
        }
        if closing === tab { select(tabs[min(index, tabs.count - 1)]) } else { saveTabs() }
    }

    /// Close all tabs: one new tab on the start page is left.
    func closeAll() {
        tabs.forEach { $0.close() }
        let fresh = BrowserTab(url: nil)
        fresh.browser = self
        tabs = [fresh]
        select(fresh)
    }

    /// Opens what was typed in the address bar in the tab on screen.
    func go(_ text: String) {
        guard let url = WebAddress.url(for: text) else { return }
        tab.open(url)
    }

    /// Keeps the tabs for the next launch: their web pages and titles, not their back and forward lists.
    func saveTabs() {
        let kept = tabs.map { tab in
            Saved.Tab(url: tab.onStart ? nil : Self.web(tab.address), title: tab.title)
        }
        PrivateState.save(Saved(tabs: kept, current: tabs.firstIndex { $0 === tab } ?? 0), .browserTabs)
    }

    // MARK: History and sites

    /// A page a tab settled on goes to the top of the history.
    func visited(_ url: URL, title: String) {
        let list = History.record(history, url: url.absoluteString, title: title, at: .now)
        guard list != history else { return }
        history = list
        PrivateState.save(history, .browserHistory)
    }

    /// Remove from history: every visit to [url].
    func forget(_ url: String) {
        history.removeAll { $0.url == url }
        PrivateState.save(history, .browserHistory)
    }

    func clearHistory() {
        history = []
        PrivateState.save(history, .browserHistory)
    }

    func addSite(_ site: Site) {
        sites.append(site)
        PrivateState.save(sites, .browserSites)
    }

    func replace(_ old: Site, with new: Site) {
        guard let index = sites.firstIndex(of: old) else { return }
        sites[index] = new
        PrivateState.save(sites, .browserSites)
    }

    func remove(_ site: Site) {
        guard let index = sites.firstIndex(of: site) else { return }
        sites.remove(at: index)
        PrivateState.save(sites, .browserSites)
    }

    func moveToTop(_ site: Site) {
        guard let index = sites.firstIndex(of: site) else { return }
        let moving = sites.remove(at: index)
        sites.insert(moving, at: 0)
        PrivateState.save(sites, .browserSites)
    }

    /// Restore default sites: the defaults are used again, as before the first change.
    func restoreSites() {
        sites = Sites.defaults
        PrivateState.save(sites, .browserSites)
    }

    // MARK: Ads

    /// Settings › Block ads, unless the page's site has "Block ads here" off.
    func blocksAds(on url: URL?) -> Bool {
        (UserDefaults.standard.object(forKey: "blockAds") as? Bool ?? true) && !adsAllowed.contains(Sites.key(of: url))
    }

    /// Block ads here, for the site of the page on screen; the page loads again.
    func toggleAds(on url: URL?) {
        let site = Sites.key(of: url)
        if adsAllowed.contains(site) { adsAllowed.remove(site) } else { adsAllowed.insert(site) }
        UserDefaults.standard.set(adsAllowed.sorted(), forKey: "adsAllowedSites")
        tab.syncAds()
        tab.reload()
    }

    /// Settings › Block ads: every tab follows it, and the page on screen loads again.
    func blockAds(_ on: Bool) {
        Task {
            await adRulesReady()
            tabs.forEach { $0.syncAds() }
            if tab.page != nil { tab.reload() }
        }
    }

    /// Rules added after a page starts loading don't apply to it, so loads wait for them.
    func adRulesReady() async {
        await adRules?.value
    }

    private func compileAdRules() async {
        adRuleList = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AnyDropAds", encodedContentRuleList: AdBlock.rules)
        tabs.forEach { $0.syncAds() }
    }

    // MARK: Translation

    func translates(_ url: URL?) -> Bool {
        translated.contains(Sites.key(of: url))
    }

    func setTranslated(_ on: Bool, for url: URL?) {
        let site = Sites.key(of: url)
        if on { translated.insert(site) } else { translated.remove(site) }
        UserDefaults.standard.set(translated.sorted(), forKey: "translatedSites")
    }

    /// Whether to offer translating a page of [url]'s site: once a site, while AnyDrop runs.
    func offer(_ url: URL?) -> Bool {
        offered.insert(Sites.key(of: url)).inserted
    }

    /// A language picked on the translate card: pages are translated into it from now on, this one too.
    func translate(to language: String) {
        self.language = language
        UserDefaults.standard.set(language, forKey: "translateTo")
        tab.translate()
    }

    // MARK: Keeping

    /// [url] when it is a web page: only those are kept.
    static func web(_ url: URL?) -> URL? {
        url.flatMap { WebLink.parse($0.absoluteString) }
    }

    private struct Saved: Codable {
        struct Tab: Codable {
            var url: URL?
            var title: String
        }
        var tabs: [Tab]
        var current: Int
    }
}

/// One tab: its own page, with its own back and forward list.
@MainActor @Observable
final class BrowserTab: NSObject, Identifiable, WKNavigationDelegate, WKUIDelegate {
    struct Failure {
        let url: URL?
        let message: String
    }

    /// The translate card: offered for a page in another language, then working, then done.
    enum Translation {
        case offer, working, done
    }

    let id = UUID()
    let webView: WKWebView
    private(set) var url: URL?
    private(set) var title: String
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var loading = false
    private(set) var progress = 0.0
    /// The last page asked for didn't open.
    private(set) var failure: Failure?
    /// Sites are asked for their computer version, the way Safari on a Mac asks.
    private(set) var desktop = false
    /// The start page covers the page: a new tab, or Start page from the menu.
    private(set) var onStart: Bool
    /// The page as it last looked, for the tab list.
    private(set) var picture: UIImage?
    var translation: Translation?
    @ObservationIgnored weak var browser: Browser?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    /// Its page loads when the tab is shown: one kept from the last launch, or one iOS closed to free memory.
    @ObservationIgnored private var asleep: Bool
    @ObservationIgnored private var blocking = false
    @ObservationIgnored private var visit: Task<Void, Never>?
    @ObservationIgnored private var translating: Task<Void, Never>?

    private static let macSafari =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    init(url: URL?, title: String = "") {
        self.url = url
        self.title = title
        onStart = url == nil
        asleep = url != nil
        let setup = WKWebViewConfiguration()
        setup.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: setup)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        watching = [watch(\.url), watch(\.title), watch(\.canGoBack), watch(\.canGoForward), watch(\.isLoading),
                    watch(\.estimatedProgress)]
    }

    /// What the address bar shows: the page, or the one that didn't open; nothing on the start page.
    var address: URL? { onStart ? nil : failure?.url ?? url }
    /// The page Download hands to the Deck.
    var page: URL? { onStart || failure != nil ? nil : url }
    /// Back leaves the start page for the page under it.
    var canGoBackward: Bool { onStart ? url != nil : canGoBack }

    func back() {
        if onStart { onStart = false } else { webView.goBack() }
    }

    /// The tab is shown: a page kept from before loads now.
    func wake() {
        guard asleep else { return }
        asleep = false
        if webView.backForwardList.currentItem != nil { webView.reload() } else if let url { open(url) }
    }

    /// Loads [url] here, once the ad rules are ready, with its site's ad setting.
    func open(_ url: URL) {
        guard Browser.web(url) != nil else { return }
        onStart = false
        asleep = false
        Task {
            await browser?.adRulesReady()
            syncAds(for: url)
            webView.load(URLRequest(url: url))
        }
    }

    /// Loads the page again, or tries again the one that didn't open.
    func reload() {
        if let failed = failure?.url {
            open(failed)
        } else if asleep {
            wake()
        } else {
            webView.reload()
        }
    }

    func toggleDesktopSite() {
        desktop.toggle()
        webView.customUserAgent = desktop ? Self.macSafari : nil
        reload()
    }

    /// Start page, from the menu.
    func showStart() {
        onStart = true
        translation = nil
        browser?.saveTabs()
    }

    /// Closed: its page stops.
    func close() {
        visit?.cancel()
        translating?.cancel()
        webView.stopLoading()
    }

    /// Keeps a picture of the page for the tab list.
    func takePicture() {
        guard !onStart, webView.window != nil else { return }
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            MainActor.assumeIsolated {
                if let image { self?.picture = image }
            }
        }
    }

    /// Settings › Block ads and the site's "Block ads here", for the page that's opening.
    func syncAds(for url: URL? = nil) {
        guard let browser, let rules = browser.adRuleList else { return }
        let block = browser.blocksAds(on: url ?? webView.url)
        guard block != blocking else { return }
        blocking = block
        let content = webView.configuration.userContentController
        if block { content.add(rules) } else { content.remove(rules) }
    }

    // MARK: Translation

    /// Translate, on the card or in the menu: the site's pages are translated from now on.
    func translate() {
        guard let browser, let url else { return }
        browser.setTranslated(true, for: url)
        translating?.cancel()
        // The translator starts once a page: another language needs the page again.
        if translation == .done || translation == .working {
            translation = nil
            webView.evaluateJavaScript(Translate.reset)
            return
        }
        translation = .working
        let language = browser.language
        translating = Task {
            _ = await run(Translate.script(to: language))
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                let state = await run(Translate.state)
                if state == "done" {
                    translation = .done
                    return
                }
                if state == "failed" {
                    translation = nil
                    browser.setTranslated(false, for: url)
                    browser.toast = Browser.Toast(text: String(localized: "This site doesn't allow translation"))
                    return
                }
            }
            translation = nil
        }
    }

    /// Show original: the site is no longer translated.
    func showOriginal() {
        guard let browser, let url else { return }
        browser.setTranslated(false, for: url)
        translating?.cancel()
        translation = nil
        webView.evaluateJavaScript(Translate.reset)
    }

    /// A page opened: it is translated when its site is, else offered once when it is in another language.
    private func lookAtLanguage() {
        guard let browser, let url = Browser.web(url) else { return }
        if browser.translates(url) {
            translate()
            return
        }
        translating = Task {
            let phone = Locale.preferredLanguages.first ?? "en"
            let languages = phone == browser.language ? [phone] : [phone, browser.language]
            guard await run(Translate.foreign(languages)) == "foreign", !Task.isCancelled, self.url == url,
                  browser.offer(url) else { return }
            translation = .offer
        }
    }

    /// What a script on the page gives back, as text. The completion-handler version, because the async one
    /// traps when a script gives back nothing.
    private func run(_ script: String) async -> String {
        await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
            webView.evaluateJavaScript(script) { result, _ in done.resume(returning: result as? String ?? "") }
        }
    }

    // MARK: The page

    private func watch<Value>(_ path: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
        webView.observe(path) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        let moved = url != webView.url || title != (webView.title ?? "")
        url = webView.url
        title = webView.title ?? ""
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        loading = webView.isLoading
        progress = webView.estimatedProgress
        guard moved else { return }
        browser?.saveTabs()
        noteVisit()
    }

    /// A page is visited once its address and title have settled for a moment, so redirects aren't.
    private func noteVisit() {
        visit?.cancel()
        guard let url = Browser.web(url), failure == nil else { return }
        visit = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, self.url == url, failure == nil else { return }
            browser?.visited(url, title: title)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        let allowed = navigationAction.targetFrame?.isMainFrame == false || url?.absoluteString == "about:blank"
            || Browser.web(url) != nil
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
        translation = nil
        translating?.cancel()
        syncAds()
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        syncAds()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        // Cancelled: another page was asked for meanwhile.
        guard error.code != NSURLErrorCancelled else { return }
        failure = Failure(url: error.userInfo[NSURLErrorFailingURLErrorKey] as? URL, message: error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        lookAtLanguage()
        // A sign-in on this page reaches the next download without waiting for WebKit then.
        SignIns.refresh()
    }

    /// iOS closed the page to free memory: it loads again now, or when its tab is shown.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if browser?.tab === self { webView.reload() } else { asleep = true }
    }

    /// A link that opens a new window opens here instead. Windows a page opens by itself, the way
    /// pop-under ads do, don't open at all.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.navigationType == .linkActivated, Browser.web(navigationAction.request.url) != nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    /// Long-press a link: Open in new tab, beside the system's own actions (Copy Link, Share…).
    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let link = elementInfo.linkURL else { return completionHandler(nil) }
        completionHandler(UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] suggested in
            let newTab = UIAction(title: String(localized: "Open in new tab"), image: UIImage(systemName: "plus.square.on.square")) { _ in
                guard let self, let browser = self.browser else { return }
                let opened = browser.newTab(link, after: self)
                browser.toast = Browser.Toast(text: String(localized: "Opened in a new tab"), tab: opened.id)
            }
            return UIMenu(children: [newTab as UIMenuElement] + suggested)
        })
    }
}
