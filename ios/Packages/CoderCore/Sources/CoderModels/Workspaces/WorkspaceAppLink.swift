import Foundation

/// Where a workspace app or port leads (docs/08 sections 4.7 and 4.8).
/// Version 1 opens each URL in the system browser (docs/10 screens 14 and 22).
public enum WorkspaceAppLink: Equatable, Sendable {
    case url(URL)
    /// A command app opens a terminal that runs its command.
    case terminal
    /// An external app whose URL wants a session token. The app holds an
    /// OAuth2 access token and never forwards it (`apps.ts:181-188`).
    case blocked

    /// `getAppHref` (`site/src/modules/apps/apps.ts:131-168`). `deployment` is
    /// the access URL, `path` and `host` come from the primary region.
    public init(app: WorkspaceApp, workspace: Workspace, agent: WorkspaceAgent, deployment: URL, region: Region?) {
        if app.external, let url = app.url {
            if url.contains("$SESSION_TOKEN") && !url.hasPrefix("http") {
                self = .blocked
            } else if let parsed = URL(string: url) {
                self = .url(parsed)
            } else {
                self = .blocked
            }
            return
        }
        if app.command != nil {
            self = .terminal
            return
        }
        let scheme = deployment.scheme ?? "https"
        if let host = region?.wildcardHostname, !host.isEmpty, app.subdomain, let name = app.subdomainName,
           let url = URL(string: "\(scheme)://\(host.replacingOccurrences(of: "*", with: name))/") {
            self = .url(url)
            return
        }
        var path = region?.pathAppURL ?? ""
        if path.isEmpty { path = deployment.absoluteString }
        while path.hasSuffix("/") { path.removeLast() }
        let slug = app.slug.addingPercentEncoding(withAllowedCharacters: .uriComponentAllowed) ?? app.slug
        let link = "\(path)/@\(workspace.ownerName)/\(workspace.name).\(agent.name)/apps/\(slug)/"
        self = URL(string: link).map(WorkspaceAppLink.url) ?? .blocked
    }

    /// A port's forwarded URL. Nil without a wildcard host, where the web
    /// renders `#`.
    public static func port(
        _ port: Int,
        agent: WorkspaceAgent,
        workspace: Workspace,
        deployment: URL,
        region: Region?,
        https: Bool = false
    ) -> URL? {
        PortForwardHost(agent: agent, workspace: workspace, deployment: deployment, region: region)?.url(port: port, https: https)
    }

    /// The apps the list row and the detail screen offer: healthy or
    /// health-check-less apps that are not hidden (`WorkspacesTable.tsx:754`).
    public static func visibleApps(_ agent: WorkspaceAgent) -> [WorkspaceApp] {
        agent.apps.filter { !$0.hidden && ($0.health == .healthy || $0.health == .disabled) }
    }
}

extension CharacterSet {
    /// `encodeURIComponent`'s unreserved set.
    static let uriComponentAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
}
