import UIKit
import UniformTypeIdentifiers

/// AnyDrop in the share sheet. iOS doesn't let share extensions open their app, so this copies the
/// link first, then asks iOS to open AnyDrop anyway (anydrop://add?url=…). If iOS says no, or stays
/// silent, it tells the user to open AnyDrop and tap Paste.
final class ShareViewController: UIViewController {
    private var finished = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task {
            guard let link = await sharedLink(), let url = Handoff.url(for: link) else {
                extensionContext?.completeRequest(returningItems: nil)
                return
            }
            UIPasteboard.general.string = link
            open(url)
            try? await Task.sleep(for: .seconds(2))
            showCopied()
        }
    }

    /// The shared web link, or else the first link in shared text (many apps share "Look at this https://…").
    private func sharedLink() async -> String? {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                return url.absoluteString
            }
        }
        let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let url = finder?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.url {
                return url.absoluteString
            }
        }
        return nil
    }

    /// Share extensions may not open apps; the app object up the responder chain still can on some
    /// iOS versions (it worked on iOS 18; iOS 26 is reported to refuse). The build setting
    /// APPLICATION_EXTENSION_API_ONLY is off for this target so the call compiles.
    private func open(_ url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:]) { opened in
                    Task { @MainActor in
                        if opened { self.close() } else { self.showCopied() }
                    }
                }
                return
            }
            responder = current.next
        }
        showCopied()
    }

    private func close() {
        guard !finished else { return }
        finished = true
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func showCopied() {
        guard !finished else { return }
        finished = true
        let alert = UIAlertController(
            title: String(localized: "Link copied"),
            message: String(localized: "Open AnyDrop and tap Paste to download it."),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { _ in
            Task { @MainActor in self.extensionContext?.completeRequest(returningItems: nil) }
        })
        present(alert, animated: true)
    }
}
