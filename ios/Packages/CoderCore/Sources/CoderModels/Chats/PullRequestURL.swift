import Foundation

/// A pull request named by its URL (`parsePullRequestUrl`,
/// `AP/utils/pullRequest.ts:6-56`).
public struct PullRequestURL: Hashable, Sendable {
    public var owner: String
    public var repo: String
    public var number: String

    /// The first `pull/{digits}` segment pair after at least an owner and a
    /// repo, outside a repository content route.
    public init?(_ url: String?) {
        guard let url, let components = URLComponents(string: url), components.scheme != nil else { return nil }
        let segments = components.path.split(separator: "/").map(String.init)
        guard segments.count >= 4 else { return nil }
        let contentRoutes: Set<String> = ["tree", "blob", "compare", "commit", "commits", "branches", "releases", "tags", "wiki"]
        for (index, segment) in segments.enumerated() where segment == "pull" {
            guard index + 1 < segments.count else { continue }
            let number = segments[index + 1]
            guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) else { continue }
            if segments[..<index].contains(where: contentRoutes.contains) { continue }
            guard index >= 2 else { return nil }
            owner = segments[index - 2]
            repo = segments[index - 1]
            self.number = number
            return
        }
        return nil
    }
}

/// `originRepoLabel` (`AP/utils/originRepoLabel.ts`): the repository path
/// of a remote origin URL or scp-style address, without `.git`.
public func originRepoLabel(_ origin: String) -> String {
    let path: String
    if let components = URLComponents(string: origin), components.scheme != nil {
        path = components.path
    } else if let colon = origin.firstIndex(of: ":") {
        path = String(origin[origin.index(after: colon)...])
    } else {
        path = origin
    }
    var repoPath = path.split(separator: "/").joined(separator: "/")
    if repoPath.hasSuffix(".git") { repoPath.removeLast(4) }
    return repoPath.isEmpty ? origin : repoPath
}
