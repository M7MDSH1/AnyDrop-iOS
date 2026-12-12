import UIKit
import UniformTypeIdentifiers

/// AnyDrop in the share sheet. iOS doesn't let share extensions open their app, so this copies the
/// shared link and tells the user to open AnyDrop and tap Paste.
final class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { show(await sharedLink()) }
    }

    /// The shared web link, or else the first link in shared text (many apps share "Look at this https://…").
    private func sharedLink() async -> String? {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, WebLink.parse(url.absoluteString) != nil {
                return url.absoluteString
            }
        }
        let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               text.utf8.count <= 65536,
               let url = finder?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.url,
               WebLink.parse(url.absoluteString) != nil {
                return url.absoluteString
            }
        }
        return nil
    }

    // Not async on purpose: in async code Swift picks the async versions of present and
    // completeRequest, which would need await.
    private func show(_ link: String?) {
        guard let link else { return finish() }
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: link]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
        let alert = UIAlertController(
            title: String(localized: "Link copied"),
            message: String(localized: "Open AnyDrop and tap Paste to download it."),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { _ in self.finish() })
        present(alert, animated: true)
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
