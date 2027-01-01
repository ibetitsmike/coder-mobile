import CoderModels
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// A link whose text names another address than the one it opens asks first
// (DECISIONS P100).

extension EnvironmentValues {
    /// Hosts of the signed-in deployments. A link text that is one of them
    /// counts as an address, whatever its last part is.
    @Entry public var markdownKnownHosts: Set<String> = []
}

/// File and code endings are deliberately not among these website endings.
private let usualTopLevelDomains: Set<String> = [
    "com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "dev", "app", "io", "ai", "co", "me",
    "tv", "cloud", "online", "site", "page", "tech", "xyz", "shop", "store", "blog", "link", "live", "space",
    "website", "email", "top", "club", "pro", "de", "uk", "us", "ca", "fr", "nl", "eu", "ch", "be", "es",
    "it", "se", "dk", "fi", "cz", "pt", "jp", "cn", "kr", "au", "nz", "br", "ru", "ie", "ly", "fm", "gg",
]

/// Whether `label` names another address than `destination` or hides characters.
func isMisleadingLabel(_ label: String, destination: URL, knownHosts: Set<String>) -> Bool {
    if HiddenCharacters.count(in: label, isFile: false) > 0 { return true }
    let target = webHost(destination)
    let named = autolinkLiterals(label).compactMap { inline -> String? in
        guard case .link(let destination, _) = inline else { return nil }
        return URL.webLink(destination).flatMap { $0.user() == nil ? webHost($0) : nil }
    }
    if named.contains(where: { $0 != target }) { return true }
    if named.isEmpty, label.range(of: #"https?://"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
    guard let bare = bareDomain(label, knownHosts: knownHosts) else { return false }
    return bare != target
}

/// The host as it is compared: ASCII, lowercase, without a leading "www.".
private func webHost(_ url: URL) -> String? {
    guard var host = url.host(percentEncoded: false)?.lowercased() else { return nil }
    if host.hasPrefix("www.") { host.removeFirst(4) }
    if host.hasSuffix(".") { host.removeLast() }
    return host
}

/// The host of a label that is a domain as a whole, such as "github.com/x".
private func bareDomain(_ label: String, knownHosts: Set<String>) -> String? {
    let text = label.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?()[]{}<>\"'‘’“”")))
    let labels = text.prefix { !"/?#:".contains($0) }.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count > 1, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }),
          let host = URL.webLink("https://" + text).flatMap(webHost)
    else { return nil }
    let isKnown = knownHosts.contains { URL(string: "https://" + $0).flatMap(webHost) == host }
    return isKnown || usualTopLevelDomains.contains(String(labels[labels.count - 1])) ? host : nil
}

extension [MarkdownInline] {
    /// The text a reader sees.
    var plainText: String {
        map { inline in
            switch inline {
            case .text(let text), .code(let text): text
            case .emphasis(let inner), .strong(let inner), .strikethrough(let inner), .link(_, let inner): inner.plainText
            case .image(let alt, _): alt
            case .lineBreak: " "
            }
        }.joined()
    }
}

/// Marks the address of a link that asks. Without `AsksBeforeOpening` above
/// it, nothing opens, because no app has this scheme.
enum AskedLink {
    static let scheme = "coder-ask"

    static func url(for destination: URL) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "link"
        parts.queryItems = [URLQueryItem(name: "url", value: destination.absoluteString)]
        return parts.url
    }

    static func destination(of url: URL) -> URL? {
        guard url.scheme == scheme else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value.flatMap(URL.init(string:))
    }
}

struct AsksBeforeOpening: ViewModifier {
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            guard let destination = AskedLink.destination(of: url) else {
                openURL(url)
                return .handled
            }
            LinkQuestion.ask(destination) { openURL(destination) }
            return .handled
        })
    }
}

/// "Open This Link?" as an alert of the window in use, which is below the app
/// lock's window. Not a SwiftUI alert: a transcript cell can go away while the
/// question shows, and a page under a sheet cannot present one.
@MainActor
public enum LinkQuestion {
    #if canImport(UIKit)
    private static weak var current: UIAlertController?

    static func ask(_ url: URL, open: @escaping @MainActor () -> Void) {
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first(where: \.isKeyWindow)
        guard current == nil, var presenter = window?.rootViewController else { return }
        while let presented = presenter.presentedViewController { presenter = presented }
        let alert = UIAlertController(title: String(localized: "markdown.link.question", bundle: .module), message: url.absoluteString, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "markdown.link.cancel", bundle: .module), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "markdown.link.open", bundle: .module), style: .default) { _ in open() })
        current = alert
        presenter.present(alert, animated: true)
    }

    /// The question ends with the session it belongs to.
    public static func dismiss() {
        current?.dismiss(animated: false)
    }
    #else
    static func ask(_ url: URL, open: @escaping @MainActor () -> Void) {}
    public static func dismiss() {}
    #endif
}
