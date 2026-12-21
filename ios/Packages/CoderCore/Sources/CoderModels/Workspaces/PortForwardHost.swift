import Foundation

/// The host a workspace agent's ports forward through
/// (`site/src/utils/portForward.ts`): the region's wildcard host with
/// `<port>[s]--<agent>--<workspace>--<owner>` in place of its `*`, on the
/// deployment's scheme.
public struct PortForwardHost: Equatable, Sendable {
    public var wildcardHostname: String
    public var scheme: String
    public var agentName: String
    public var workspaceName: String
    public var ownerName: String

    public init(wildcardHostname: String, scheme: String, agentName: String, workspaceName: String, ownerName: String) {
        self.wildcardHostname = wildcardHostname
        self.scheme = scheme
        self.agentName = agentName
        self.workspaceName = workspaceName
        self.ownerName = ownerName
    }

    /// Nil without a wildcard host, where the web leaves links alone
    /// (`AgentChatPage.tsx:716-725`).
    public init?(agent: WorkspaceAgent, workspace: Workspace, deployment: URL, region: Region?) {
        guard let host = region?.wildcardHostname, !host.isEmpty else { return nil }
        self.init(
            wildcardHostname: host,
            scheme: deployment.scheme ?? "https",
            agentName: agent.name,
            workspaceName: workspace.name,
            ownerName: workspace.ownerName
        )
    }

    /// `portForwardURL` (`portForward.ts:25-55`); an HTTPS port gets the
    /// `s` suffix.
    public func url(port: Int, https: Bool = false) -> URL? {
        URL(string: origin(port: port, https: https) + "/")
    }

    /// `rewriteLocalhostURL` (`portForward.ts:62-91`): a link to
    /// `localhost`, `127.0.0.1` or `0.0.0.0` leads to the forwarded port,
    /// keeping its path and query and dropping its fragment and user info.
    /// Any other link, or one that does not parse, comes back unchanged, as
    /// does a link whose forwarded URL would not parse, where the web
    /// renders `#`.
    public func rewritingLocalhost(_ link: String) -> String {
        guard let parsed = URLComponents(string: link), let linkScheme = parsed.scheme?.lowercased(),
              let host = parsed.host?.lowercased(), Self.localHosts.contains(host)
        else { return link }
        let https = linkScheme == "https"
        var rewritten = origin(port: parsed.port ?? (https ? 443 : 80), https: https)
        rewritten += parsed.percentEncodedPath.isEmpty ? "/" : parsed.percentEncodedPath
        if let query = parsed.percentEncodedQuery, !query.isEmpty { rewritten += "?" + query }
        return URL(string: rewritten) == nil ? link : rewritten
    }

    private static let localHosts: Set<String> = ["localhost", "127.0.0.1", "0.0.0.0"]

    private func origin(port: Int, https: Bool) -> String {
        let subdomain = "\(port)\(https ? "s" : "")--\(agentName)--\(workspaceName)--\(ownerName)"
        return "\(scheme)://\(wildcardHostname.replacingOccurrences(of: "*", with: subdomain))"
    }
}
