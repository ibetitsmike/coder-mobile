import CoderModels
import Foundation

struct OverviewBranches: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        enum State: String, Sendable {
            case noPR, detached, merged, closed, draft, changes, approved, review, unknown

            var priority: Int {
                switch self {
                case .approved: 0
                case .changes: 1
                case .review: 2
                case .draft: 3
                case .noPR, .detached: 4
                case .unknown: 5
                case .merged: 6
                case .closed: 7
                }
            }

            var isOpen: Bool { priority <= Self.draft.priority }

            var label: String {
                switch self {
                case .merged, .closed, .draft: L10n.string("git.state.\(rawValue)")
                default: L10n.string("overview.branch.\(rawValue)")
                }
            }
        }

        let status: ChatDiffStatus
        let label: String
        let state: State
        let isSelectable: Bool
        let repo: Repo?
        var id: String { GitViews.viewID(for: status) }
        var isPullRequest: Bool { state != .noPR && state != .detached }

        init(status: ChatDiffStatus, primary: String) {
            self.status = status
            repo = Repo(status)
            isSelectable = GitViews.isSelectableRef(status, primaryRefID: primary)
            if let number = GitViews.pullRequestNumber(status) {
                let title = status.pullRequestTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                label = "#\(number) \(title.isEmpty ? L10n.string("overview.pullRequest") : title)"
                if status.pullRequestState == "merged" { state = .merged }
                else if status.pullRequestState == "closed" { state = .closed }
                else if status.pullRequestState != "open" { state = .unknown }
                else if status.pullRequestDraft { state = .draft }
                else if status.changesRequested { state = .changes }
                else if status.approved == true { state = .approved }
                else { state = .review }
            } else {
                let branch = [status.gitBranch, status.headBranch].compactMap { $0 }.first { !$0.isEmpty }
                label = branch ?? L10n.string("overview.noBranch")
                state = branch == nil ? .detached : .noPR
            }
        }
    }

    struct Repo: Hashable, Sendable {
        let host: String
        let path: String

        init?(_ status: ChatDiffStatus) {
            if let origin = status.remoteOrigin, !origin.isEmpty {
                path = originRepoLabel(origin)
                host = Self.host(origin)
            } else if let pr = PullRequestURL(status.url), let url = status.url {
                path = "\(pr.owner)/\(pr.repo)"
                host = Self.host(url)
            } else {
                return nil
            }
        }

        private static func host(_ origin: String) -> String {
            if let url = URLComponents(string: origin), let host = url.host {
                return host.lowercased() + (url.port.map { ":\($0)" } ?? "")
            }
            guard let colon = origin.firstIndex(of: ":"), !origin[..<colon].contains("/") else { return "" }
            return origin[..<colon].split(separator: "@").last?.lowercased() ?? ""
        }
    }

    let rows: [Row]
    let showRepoNames: Bool
    private let repos: Set<Repo>

    init(chat: Chat?) {
        let primary = chat?.diffStatus.map(GitViews.viewID(for:)) ?? "remote"
        let refs = chat?.diffStatuses ?? [chat?.diffStatus].compactMap { $0 }
        // `orderBranches` (coder/coder#33950): the open pull request of the
        // branch the chat reported last, or else the one it tracked last, then
        // the others by review state, newest first.
        let newestFirst = refs.reversed().map { Row(status: $0, primary: primary) }
        let open = newestFirst.filter(\.state.isOpen)
        let current = (open.first { $0.id == primary } ?? open.first)?.id
        rows = newestFirst.sorted { a, b in
            if (a.id == current) != (b.id == current) { return a.id == current }
            return a.state.priority < b.state.priority
        }
        repos = Set(rows.compactMap(\.repo))
        showRepoNames = Set(rows.filter(\.isPullRequest).compactMap(\.repo)).count > 1
    }

    struct Run: Identifiable {
        var rows: [Row]
        var id: String { rows[0].id }
    }

    /// Neighbours of one repository.
    var runs: [Run] {
        rows.reduce(into: []) { runs, row in
            if let last = runs.last, last.rows[0].repo == row.repo { runs[runs.count - 1].rows.append(row) } else { runs.append(Run(rows: [row])) }
        }
    }

    func label(for repo: Repo?) -> String {
        guard let repo else { return L10n.string("overview.branch.unknownRepo") }
        if repos.contains(where: { $0.path == repo.path && $0.host != repo.host }) {
            return "\(repo.host)/\(repo.path)"
        }
        return repo.path
    }

    var title: String {
        let count = rows.count == 1 ? L10n.string("overview.branch.one") : L10n.format("overview.branch.many", String(rows.count))
        return repos.count > 1 ? L10n.format("overview.branch.repos", count, String(repos.count)) : count
    }

    var summary: String {
        let approved = rows.count { $0.state == .approved }
        if approved > 0 { return L10n.format("overview.summary.approved", String(approved)) }
        let review = rows.count { $0.state == .review || $0.state == .changes }
        if review > 0 { return L10n.format("overview.summary.review", String(review)) }
        let drafts = rows.count { $0.state == .draft }
        if drafts == 1 { return L10n.string("overview.summary.draft") }
        if drafts > 1 { return L10n.format("overview.summary.drafts", String(drafts)) }
        return L10n.string(rows.contains { $0.state == .unknown } ? "overview.summary.unknown" : "overview.summary.none")
    }
}
