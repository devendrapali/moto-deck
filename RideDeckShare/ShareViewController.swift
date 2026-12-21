import UIKit
import UniformTypeIdentifiers

/// "Moto Deck" in the iOS share sheet (e.g. Google Maps → Share).
///
/// Takes the shared link/text and opens the app with
/// `motodeck://share?text=…`; the app expands the Google Maps link and shows
/// the route. A free Apple ID gives no App Group, so a link is the only way
/// to hand data to the app. If iOS won't open the app from here, the link is
/// copied instead and the rider is told to paste it in the Ride map.
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private var handled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.systemBackground
        label.text = "Opening in Moto Deck…"
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .headline)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !handled else { return }
        handled = true
        collectSharedText { [weak self] text in
            DispatchQueue.main.async { self?.forward(text) }
        }
    }

    // MARK: Reading what was shared

    /// Joins every shared link and text (Google Maps shares the place name
    /// and a maps.app.goo.gl link).
    private func collectSharedText(_ done: @escaping (String) -> Void) {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var parts: [String] = []
        let lock = NSLock()
        let group = DispatchGroup()
        for item in items {
            if let text = item.attributedContentText?.string, !text.isEmpty {
                lock.lock(); parts.append(text); lock.unlock()
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { value, _ in
                        if let url = value as? URL {
                            lock.lock(); parts.append(url.absoluteString); lock.unlock()
                        }
                        group.leave()
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { value, _ in
                        if let text = value as? String {
                            lock.lock(); parts.append(text); lock.unlock()
                        }
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: .main) {
            // Drop exact repeats (the link often comes as text and as URL).
            var seen = Set<String>()
            let unique = parts.filter { seen.insert($0).inserted }
            done(unique.joined(separator: "\n"))
        }
    }

    // MARK: Handing over to the app

    private func forward(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            finish(message: "Nothing to open – share a place from Google Maps.")
            return
        }
        var comps = URLComponents()
        comps.scheme = "motodeck"
        comps.host = "share"
        comps.queryItems = [URLQueryItem(name: "text", value: trimmed)]
        if let url = comps.url, openApp(url) {
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        } else {
            UIPasteboard.general.string = trimmed
            finish(message: "Link copied.\nOpen Moto Deck → Ride, tap the layers button and choose \"Paste Google Maps link\".")
        }
    }

    /// Opens the main app. Share extensions have no public API for this, so
    /// the app object is found through the responder chain.
    private func openApp(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current is UIApplication, current.responds(to: selector) {
                typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let method = unsafeBitCast(current.method(for: selector), to: OpenURL.self)
                method(current, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }

    private func finish(message: String) {
        label.text = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }
}
