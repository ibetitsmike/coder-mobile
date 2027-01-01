import CoderModels
import Foundation

/// Where an inbox notification's action or content link leads. The
/// deployment's own pages the app has open in place; anything else opens in
/// the browser, as the web opens other origins in a new tab
/// (`InboxItem.tsx:37-55`).
public enum InboxLink: Hashable, Sendable {
    /// `/@owner/name`, and its pages such as `/@owner/name/builds/4`.
    case workspace(owner: String, name: String)
    /// `/agents/<chat id>`.
    case chat(id: String)
    /// `/agents`.
    case agents
    /// `/workspaces`, with its `filter` query when it has one.
    case workspaces(filter: String?)
    case browser(URL)

    /// Nil for a link that is neither a web nor a mail address.
    public init?(_ link: String, deployment: URL) {
        guard let url = URL(string: link, relativeTo: deployment)?.absoluteURL,
              url.isWebLink || url.scheme?.lowercased() == "mailto"
        else { return nil }
        guard Self.isSameOrigin(url, deployment) else {
            self = .browser(url)
            return
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let first = parts.first, first.hasPrefix("@"), first.count > 1, parts.count >= 2 {
            self = .workspace(owner: String(first.dropFirst()), name: parts[1])
        } else if parts == ["agents"] {
            self = .agents
        } else if parts.count == 2, parts[0] == "agents", UUID(uuidString: parts[1]) != nil {
            self = .chat(id: parts[1])
        } else if parts == ["workspaces"] {
            // Form encoding, as `URLSearchParams` reads it: "+" is a space.
            let filter = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .percentEncodedQueryItems?.first { $0.name == "filter" }?.value?
                .replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            self = .workspaces(filter: filter?.isEmpty == false ? filter : nil)
        } else {
            self = .browser(url)
        }
    }

    private static func isSameOrigin(_ url: URL, _ deployment: URL) -> Bool {
        url.scheme?.lowercased() == deployment.scheme?.lowercased()
            && url.host()?.lowercased() == deployment.host()?.lowercased()
            && (url.port ?? defaultPort(url)) == (deployment.port ?? defaultPort(deployment))
    }

    private static func defaultPort(_ url: URL) -> Int? {
        switch url.scheme?.lowercased() {
        case "https": 443
        case "http": 80
        default: nil
        }
    }
}
