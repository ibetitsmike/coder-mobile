import CoderModels
import Foundation

/// A Git panel view: a tracked ref's diff, or a repo's local changes
/// (`AP/components/GitPanel/gitViews.ts:7-9`).
public enum GitView: Hashable, Sendable {
    case remote(refID: String)
    case local(repoRoot: String)
}

/// Added and deleted line counts of one diff.
public struct DiffStats: Hashable, Sendable {
    public var additions: Int
    public var deletions: Int

    public init(additions: Int, deletions: Int) {
        self.additions = additions
        self.deletions = deletions
    }

    public static let zero = DiffStats(additions: 0, deletions: 0)
}

/// The state a switcher entry shows (`prStateLabel`, `GitPanel.tsx:817-822`).
public enum GitViewState: Hashable, Sendable {
    case open, draft, merged, closed, branch, working

    init(pullRequestState state: String?, draft: Bool) {
        if state == "merged" {
            self = .merged
        } else if state == "closed" {
            self = .closed
        } else if draft {
            self = .draft
        } else {
            self = .open
        }
    }

    public var label: String {
        switch self {
        case .open: L10n.string("git.state.open")
        case .draft: L10n.string("git.state.draft")
        case .merged: L10n.string("git.state.merged")
        case .closed: L10n.string("git.state.closed")
        case .branch: L10n.string("git.state.branch")
        case .working: L10n.string("git.state.working")
        }
    }
}

/// One view switcher entry (`ViewItem`, `GitPanel.tsx:123-139`).
public struct GitViewItem: Hashable, Sendable, Identifiable {
    public var id: String
    public var view: GitView
    public var state: GitViewState
    /// The trigger's identifier ("PR #4847", a branch, a repo folder).
    public var triggerIdentifier: String
    /// The menu entry's primary text ("PR #4847", "Branch", "Working").
    public var itemPrimary: String
    /// The menu entry's secondary text (the PR title, a branch, a folder).
    public var itemSecondary: String?
}

/// The pure parts of the Git panel (`gitViews.ts` and the helpers at the
/// top of `GitPanel.tsx`).
enum GitViews {
    /// Rows without origin and branch share the empty-key id (`viewIdFor`).
    static func viewID(for status: ChatDiffStatus) -> String {
        "remote:\(status.remoteOrigin ?? ""):\(status.gitBranch ?? "")"
    }

    /// `countRepoChanges`: `+` and `-` lines, not the `+++` and `---` headers.
    static func countChanges(_ diff: String?) -> DiffStats {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("git.countChanges", span) }
        #endif
        // Bytes, as the web splits on "\n" code units: a CRLF line ends at
        // its "\n" too, while "\r\n" is one Swift Character.
        var stats = DiffStats.zero
        var first: UInt8 = 0
        var leading = 0
        var isPrefixDone = false
        func tally() {
            if first == UInt8(ascii: "+"), leading < 3 { stats.additions += 1 }
            if first == UInt8(ascii: "-"), leading < 3 { stats.deletions += 1 }
        }
        for byte in (diff ?? "").utf8 {
            if byte == UInt8(ascii: "\n") {
                tally()
                (first, leading, isPrefixDone) = (0, 0, false)
            } else if leading == 0 {
                (first, leading) = (byte, 1)
            } else if !isPrefixDone, byte == first, leading < 3 {
                leading += 1
            } else {
                isPrefixDone = true
            }
        }
        tally()
        return stats
    }

    /// `computeRepoStats`: repos with no added or deleted lines are left out.
    static func repoStats(_ counted: [String: DiffStats]) -> [String: DiffStats] {
        counted.filter { $0.value != .zero }
    }

    /// The last path segment of `repoRoot`, or `repoRoot` when it has none.
    static func repoLabel(_ repoRoot: String) -> String {
        repoRoot.split(separator: "/").last.map(String.init) ?? repoRoot
    }

    /// A repo's branch, or its folder name for a detached or unnamed HEAD.
    static func repoBranchLabel(_ repoRoot: String, _ repo: WorkspaceAgentRepoChanges) -> String {
        let branch = repo.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        return branch.isEmpty ? repoLabel(repoRoot) : branch
    }

    /// A keyless row predates the keyed schema and the API cannot select
    /// it, so only a keyless primary stays selectable (`isSelectableRef`).
    static func isSelectableRef(_ status: ChatDiffStatus, primaryRefID: String) -> Bool {
        viewID(for: status) == primaryRefID || !(status.remoteOrigin ?? "").isEmpty || !(status.gitBranch ?? "").isEmpty
    }

    /// Dirty repos plus ever-dirty repos the watcher still knows, sorted
    /// (`computeLocalRepos`).
    static func localRepos(
        stats: [String: DiffStats],
        everDirty: Set<String>,
        repositories: [String: WorkspaceAgentRepoChanges]
    ) -> [String] {
        var roots = Set(stats.keys)
        for root in everDirty where repositories[root] != nil {
            roots.insert(root)
        }
        return roots.sorted { $0.localizedCompare($1) == .orderedAscending }
    }

    /// The view to render when the active one is no longer valid
    /// (`fallbackView`, `GitPanel.tsx:153-189`).
    static func fallbackView(
        _ view: GitView,
        localRepos: [String],
        remoteDiffStats: [ChatDiffStatus],
        primaryRefID: String
    ) -> GitView {
        let showRemoteTab = !remoteDiffStats.isEmpty
        switch view {
        case .remote(let refID):
            if !showRemoteTab {
                return localRepos.first.map { .local(repoRoot: $0) } ?? .remote(refID: primaryRefID)
            }
            let isTracked = refID == primaryRefID || remoteDiffStats.contains {
                isSelectableRef($0, primaryRefID: primaryRefID) && viewID(for: $0) == refID
            }
            return isTracked ? view : .remote(refID: primaryRefID)
        case .local(let repoRoot):
            if localRepos.contains(repoRoot) { return view }
            if showRemoteTab { return .remote(refID: primaryRefID) }
            return localRepos.first.map { .local(repoRoot: $0) } ?? .remote(refID: primaryRefID)
        }
    }

    /// The fetch selector; keyless rows fetch without one (`refSelectorFor`).
    static func refSelector(for status: ChatDiffStatus?) -> DiffStatusRef? {
        guard let status, !(status.remoteOrigin ?? "").isEmpty || !(status.gitBranch ?? "").isEmpty else { return nil }
        return DiffStatusRef(remoteOrigin: status.remoteOrigin ?? "", gitBranch: status.gitBranch ?? "")
    }

    // The backend builds this exact route on its AccessURL. Never send the
    // user to another origin or an arbitrary path supplied by a diff.
    static func loginURL(_ auth: ChatDiffExternalAuth, deployment: URL?) -> URL? {
        let id = auth.providerID
        guard let deployment, let scheme = deployment.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = deployment.host(), !host.isEmpty,
              !id.isEmpty, id != ".", id != "..", !id.contains("/"), !id.contains("\\"), !id.contains("%")
        else { return nil }
        let defaultPort = scheme == "https" ? 443 : 80
        let expected = deployment.appending(path: "external-auth").appending(component: id)
        guard let url = URL(string: auth.authenticateURL, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == scheme, url.host()?.lowercased() == host.lowercased(),
              (url.port ?? defaultPort) == (deployment.port ?? defaultPort),
              url.user() == nil, url.password() == nil, url.query() == nil, url.fragment() == nil,
              url.path(percentEncoded: true) == expected.path(percentEncoded: true) else { return nil }
        return expected
    }

    static func pullRequestURL(_ status: ChatDiffStatus) -> URL? {
        guard let raw = status.url, let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil else { return nil }
        return url
    }

    static func pullRequestNumber(_ status: ChatDiffStatus?) -> String? {
        guard let status else { return nil }
        return status.prNumber.map(String.init) ?? PullRequestURL(status.url)?.number
    }

    /// `buildRemoteItem` (`GitPanel.tsx:195-237`).
    static func remoteItem(_ status: ChatDiffStatus, hasMultipleOrigins: Bool) -> GitViewItem {
        let id = viewID(for: status)
        let originPrefix: (String) -> String = { text in
            guard hasMultipleOrigins, let origin = status.remoteOrigin, !origin.isEmpty else { return text }
            return L10n.format("git.item.originPrefixed", originRepoLabel(origin), text)
        }
        if let number = pullRequestNumber(status) {
            let label = originPrefix(L10n.format("git.item.pullRequest", number))
            return GitViewItem(
                id: id,
                view: .remote(refID: id),
                state: GitViewState(pullRequestState: status.pullRequestState, draft: status.pullRequestDraft),
                triggerIdentifier: label,
                itemPrimary: label,
                itemSecondary: status.pullRequestTitle.isEmpty ? nil : status.pullRequestTitle
            )
        }
        // head_branch covers legacy rows that predate git_branch.
        let branch = [status.gitBranch, status.headBranch].compactMap { $0 }.first { !$0.isEmpty }
        let identifier = originPrefix(branch ?? GitViewState.branch.label)
        return GitViewItem(
            id: id,
            view: .remote(refID: id),
            state: .branch,
            triggerIdentifier: identifier,
            itemPrimary: GitViewState.branch.label,
            itemSecondary: identifier
        )
    }

    static func localItem(_ repoRoot: String) -> GitViewItem {
        GitViewItem(
            id: "local:\(repoRoot)",
            view: .local(repoRoot: repoRoot),
            state: .working,
            triggerIdentifier: repoLabel(repoRoot),
            itemPrimary: GitViewState.working.label,
            itemSecondary: repoLabel(repoRoot)
        )
    }

    /// The exact composer text of "Commit" (`GitPanel.tsx:401-412`).
    static func commitPrompt(repoRoot: String) -> String {
        "Commit and push the working changes in \(repoRoot). If there are unstaged files, commit them too."
    }
}
