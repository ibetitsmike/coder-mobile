import Intents
import UIKit
import UniformTypeIdentifiers

/// Saves what was shared for the app and opens it on a new chat, or on the
/// chat picked in the share sheet, where the user writes and sends.
class ShareViewController: UIViewController {
    /// The app's bundle id: this one is `<id>.share`, or `<id>.action`.
    let appID = ((Bundle.main.bundleIdentifier ?? "") as NSString).deletingPathExtension

    override func viewDidLoad() {
        super.viewDidLoad()
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        start()
    }

    func start() {
        let intent = extensionContext?.intent as? INSendMessageIntent
        Task { await share(to: intent?.conversationIdentifier.flatMap(ShareInbox.Target.init(conversationID:))) }
    }

    /// Nil is for a new chat.
    func share(to chat: ShareInbox.Target?) async {
        do {
            try await save(for: chat)
        } catch {
            show(String(localized: "Could not share with Coder"), String(localized: "Coder could not read this item."))
            return
        }
        guard await openApp() else {
            show(String(localized: "Saved for Coder"), String(localized: "Open Coder to continue."))
            return
        }
        finish()
    }

    private func save(for chat: ShareInbox.Target?) async throws {
        guard let inbox = ShareInbox(appID: appID) else { throw CocoaError(.fileNoSuchFile) }
        let staging = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        defer { try? FileManager.default.removeItem(at: staging) }

        var texts: [String] = []
        var files: [URL] = []
        for item in extensionContext?.inputItems as? [NSExtensionItem] ?? [] {
            // A page's title beside its link, or a caption beside a picture.
            var parts = [item.attributedContentText?.string ?? ""]
            for provider in item.attachments ?? [] {
                switch try await SharedItem.load(provider, into: staging.appending(path: String(files.count), directoryHint: .isDirectory)) {
                case .text(let text): parts.append(text)
                case .file(let url): files.append(url)
                }
            }
            for part in parts where !part.allSatisfy(\.isWhitespace) && !texts.contains(part) { texts.append(part) }
        }
        guard !texts.isEmpty || !files.isEmpty else { throw CocoaError(.fileReadUnknown) }
        try inbox.add(text: texts.joined(separator: "\n"), files: files, staging: staging, target: chat)
    }

    /// A share extension has no call of its own for this; its responder
    /// chain ends in an application object that can.
    private func openApp() async -> Bool {
        guard let url = URL(string: "\(appID)://share") else { return false }
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication { return await application.open(url) }
            responder = current.next
        }
        return false
    }

    private func show(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in self?.finish() })
        present(alert, animated: true)
    }

    func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
