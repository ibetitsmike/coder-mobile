import CoderAPI
import CoderModels
import DesignKit
import DiffKit
import Foundation
import Observation
import QueryCache

/// `unified` or `split` (`AP/components/DiffViewer/DiffViewer.tsx:57-58`).
public enum DiffStyle: String, Sendable {
    case unified, split
}

/// Panel preferences kept between launches (docs/07 section 7.1).
public struct PanelPreferences: Sendable {
    public var read: @Sendable (_ key: String) -> String?
    public var write: @Sendable (_ key: String, _ value: String?) -> Void

    public init(read: @escaping @Sendable (String) -> String?, write: @escaping @Sendable (String, String?) -> Void) {
        self.read = read
        self.write = write
    }

    public static let userDefaults = PanelPreferences(
        read: { UserDefaults.standard.string(forKey: $0) },
        write: { UserDefaults.standard.set($1, forKey: $0) }
    )

    public func scoped(to scope: String) -> PanelPreferences {
        PanelPreferences(
            read: { read("\(scope).\($0)") },
            write: { write("\(scope).\($0)", $1) }
        )
    }

    public static func inMemory() -> PanelPreferences {
        let box = LockedValue<[String: String]>([:])
        return PanelPreferences(read: { box.value[$0] }, write: { key, value in box.withLock { $0[key] = value } })
    }

    public static let diffStyleKey = "agents.diff-view-style"
}

/// The Git tab (`AP/components/GitPanel/GitPanel.tsx`, docs/07 section 7.4).
@MainActor
@Observable
public final class GitPanelModel {
    public let chatID: String
    public let watcher: GitWatcher
    public var currentUserID: String?
    private let deploymentURL: URL?
    /// Whether the workspace agent is `connected`, which the git socket needs.
    public var isAgentConnected = false
    public private(set) var diffStyle: DiffStyle
    public var wrapsLines = false
    public var toast: CoderToast?
    /// The Working diff while a comment is open. It catches up when the comment closes.
    private var heldFiles: (repoRoot: String, files: [GitFileDiff])?
    /// The one open inline comment input (`CommentableDiffViewer.tsx:205-206`)
    /// and its text.
    public var commentBox: DiffCommentBox? {
        didSet {
            if commentBox == nil {
                heldFiles = nil
                dropChangedHiddenLines()
            } else if oldValue == nil, case .local(let root) = effectiveView {
                heldFiles = (root, watcher.prepared[root]?.files ?? [])
            }
        }
    }
    public var commentDraft = ""
    /// The file whose diff is open: pushed on compact, scrolled to in the
    /// inline list on regular, so a fold or unfold keeps it (docs/11).
    public var openFile: String?
    /// Bumped by "Refresh" so the button can animate once.
    public private(set) var refreshCount = 0

    @ObservationIgnored let cache: QueryCache
    @ObservationIgnored let fetchDiff: @Sendable (_ chatID: String, _ ref: DiffStatusRef?) async throws -> ChatDiffContents
    @ObservationIgnored let localFiles: LocalFileReader?
    @ObservationIgnored private let hiddenLines: HiddenLinesModel?
    @ObservationIgnored let preferences: PanelPreferences
    @ObservationIgnored public weak var composer: (any PanelComposer)?
    /// "Review": returns to the conversation, where the pending comments
    /// show above the composer (docs/10 screen 13).
    @ObservationIgnored public var reviewComments: (@MainActor () -> Void)?
    private var chosenView: GitView?
    /// The last remote diff and its files. Comparing a diff with the one the
    /// cache still holds is instant, hashing it is not.
    @ObservationIgnored private var remoteFiles: (diff: String, files: [GitFileDiff])?
    private var fileAccess: (workspaceID: String, isAllowed: Bool)?

    public init(
        chatID: String,
        cache: QueryCache,
        watcher: GitWatcher,
        preferences: PanelPreferences,
        deploymentURL: URL? = nil,
        localFiles: LocalFileReader? = nil,
        fetchDiff: @escaping @Sendable (String, DiffStatusRef?) async throws -> ChatDiffContents
    ) {
        self.chatID = chatID
        self.cache = cache
        self.watcher = watcher
        self.preferences = preferences
        self.deploymentURL = deploymentURL
        self.fetchDiff = fetchDiff
        self.localFiles = localFiles
        self.hiddenLines = localFiles.map { HiddenLinesModel(read: $0.read) }
        diffStyle = preferences.read(PanelPreferences.diffStyleKey).flatMap(DiffStyle.init(rawValue:)) ?? .unified
        watcher.onChanges = { [weak self] in
            self?.dropChangedHiddenLines()
        }
    }

    public static func live(
        chatID: String,
        cache: QueryCache,
        client: APIClient,
        watcher: GitWatcher,
        preferences: PanelPreferences = .userDefaults
    ) -> GitPanelModel {
        GitPanelModel(
            chatID: chatID, cache: cache, watcher: watcher, preferences: preferences, deploymentURL: client.baseURL,
            localFiles: .live(chatID: chatID, client: client)
        ) { chatID, ref in
            try await client.send(API.getChatDiffContents(chatID: chatID, ref: ref))
        }
    }

    // MARK: Inputs

    var chat: Chat? { cache.data(.chatEntity(chatID: chatID), as: Chat.self) }
    var remoteDiffStats: [ChatDiffStatus] { chat?.diffStatuses ?? [] }
    var primaryDiffStatus: ChatDiffStatus? { chat?.diffStatus }
    var showRemoteTab: Bool { !remoteDiffStats.isEmpty }
    public var hasGitContext: Bool { !watcher.repositories.isEmpty || showRemoteTab }
    public var isGitStatusLoading: Bool { isAgentConnected && !watcher.hasReceivedChanges }

    var repoStats: [String: DiffStats] { GitViews.repoStats(watcher.prepared.mapValues(\.stats)) }
    var localRepos: [String] {
        GitViews.localRepos(stats: repoStats, everDirty: watcher.everDirty, repositories: watcher.repositories)
    }
    var primaryRefID: String { primaryDiffStatus.map(GitViews.viewID(for:)) ?? "remote" }

    // MARK: View selection

    /// The first local repo when nothing is pushed yet, else the primary ref.
    var initialView: GitView {
        if !showRemoteTab, let first = localRepos.first { return .local(repoRoot: first) }
        return .remote(refID: primaryRefID)
    }

    public var effectiveView: GitView {
        GitViews.fallbackView(
            chosenView ?? initialView,
            localRepos: localRepos,
            remoteDiffStats: remoteDiffStats,
            primaryRefID: primaryRefID
        )
    }

    public var canOpenHiddenLines: Bool {
        guard case .local = effectiveView,
              let workspaceID = chat?.workspaceID,
              let fileAccess,
              fileAccess.workspaceID == workspaceID else { return false }
        return fileAccess.isAllowed
    }

    var fileAccessID: String? {
        if case .local = effectiveView { return chat?.workspaceID }
        return nil
    }

    public func checkFileAccess() async {
        guard let localFiles,
              let workspaceID = chat?.workspaceID,
              fileAccess?.workspaceID != workspaceID else { return }
        do {
            let isAllowed = try await localFiles.isAvailable(workspaceID)
            fileAccess = (workspaceID, isAllowed)
        } catch {}
    }

    func hiddenLines(in file: GitFileDiff) -> HiddenLinesDisplay? {
        guard canOpenHiddenLines, case .local(let root) = effectiveView,
              let expanded = hiddenLines?.expanded(root: root, file: file) else { return nil }
        let state = hiddenLines?.state(root: root, file: file)
        return HiddenLinesDisplay(expanded: expanded, loading: state?.loading, failure: state?.failure)
    }

    func openHiddenLines(_ hidden: HiddenLines, _ end: HiddenLinesModel.End, in file: GitFileDiff) async {
        guard case .local(let root) = effectiveView, let hiddenLines else { return }
        await hiddenLines.open(hidden, end, root: root, file: file)
    }

    public var items: [GitViewItem] {
        let origins = Set(remoteDiffStats.compactMap(\.remoteOrigin).filter { !$0.isEmpty })
        let remote = showRemoteTab
            ? remoteDiffStats
                .filter { GitViews.isSelectableRef($0, primaryRefID: primaryRefID) }
                .map { GitViews.remoteItem($0, hasMultipleOrigins: origins.count > 1) }
            : []
        return remote + localRepos.map(GitViews.localItem)
    }

    public var activeItem: GitViewItem? {
        let view = effectiveView
        return items.first { $0.view == view }
    }

    /// Switching views discards an open comment input, as the web's
    /// remount per ref does.
    public func select(_ item: GitViewItem) {
        guard item.view != effectiveView else { return }
        chosenView = item.view
        commentBox = nil
        commentDraft = ""
    }

    /// A segment title: the item's label with its changed-file count
    /// (docs/10 screen 12). Pull request segments show their number only.
    public func segmentTitle(_ item: GitViewItem) -> String {
        let count: Int? = switch item.view {
        case .local(let root): files(forRepo: root).count
        case .remote: item.state == .branch ? status(forRefID: item.id)?.changedFiles : nil
        }
        let base = item.state == .branch || item.state == .working ? item.itemPrimary : item.triggerIdentifier
        guard let count, count > 0 else { return base }
        return L10n.format("git.segment.counted", base, count)
    }

    /// A segmented control for two or three entries with distinct titles,
    /// else a menu (docs/10 screen 12).
    public var usesSegments: Bool {
        let titles = items.map(segmentTitle)
        return (2...3).contains(titles.count) && Set(titles).count == titles.count
    }

    // MARK: Selected ref

    func status(forRefID refID: String) -> ChatDiffStatus? {
        remoteDiffStats.first { GitViews.viewID(for: $0) == refID }
    }

    /// The selected status row, or the primary when the view has none.
    public var selectedRemote: ChatDiffStatus? {
        guard case .remote(let refID) = effectiveView else { return nil }
        return status(forRefID: refID) ?? primaryDiffStatus
    }

    /// The status row tracking the active view's branch: the selected ref,
    /// or for a local repo the row with its origin and branch.
    public var trackedStatus: ChatDiffStatus? {
        switch effectiveView {
        case .remote: return selectedRemote
        case .local(let root):
            guard let repo = watcher.repositories[root] else { return nil }
            return remoteDiffStats.first { $0.remoteOrigin == repo.remoteOrigin && $0.gitBranch == repo.branch }
        }
    }

    public struct PullRequest: Hashable {
        public var number: String
        public var state: GitViewState
        public var title: String
        public var url: URL?
    }

    /// The pull request of the tracked branch. A branch-only ref's url can
    /// point at its branch, so a PR number is required (`GitPanel.tsx:336-342`).
    public var pullRequest: PullRequest? {
        guard let status = trackedStatus, let number = GitViews.pullRequestNumber(status) else { return nil }
        return PullRequest(
            number: number,
            state: GitViewState(pullRequestState: status.pullRequestState, draft: status.pullRequestDraft),
            title: status.pullRequestTitle,
            url: GitViews.pullRequestURL(status)
        )
    }

    /// The lines that the selected view adds and removes.
    var activeStats: DiffStats {
        switch effectiveView {
        case .local(let root): repoStats[root] ?? .zero
        case .remote: DiffStats(additions: selectedRemote?.additions ?? 0, deletions: selectedRemote?.deletions ?? 0)
        }
    }

    // MARK: Header

    public struct BranchHeader: Hashable {
        public var branch: String
        /// The repository: `owner/repo` of the origin, or the repo root.
        public var repository: String?
        public var baseBranch: String?
        public var commitsAhead: Int?
    }

    public var branchHeader: BranchHeader? {
        switch effectiveView {
        case .remote:
            guard let status = selectedRemote else { return nil }
            // A cleared PR clears head_branch but keeps git_branch.
            let head = [status.headBranch, status.gitBranch].compactMap { $0 }.first { !$0.isEmpty }
            guard let branch = head ?? status.baseBranch else { return nil }
            return BranchHeader(
                branch: branch,
                repository: status.remoteOrigin.flatMap { $0.isEmpty ? nil : originRepoLabel($0) },
                baseBranch: head == nil ? nil : status.baseBranch,
                commitsAhead: status.commits
            )
        case .local(let root):
            guard let repo = watcher.repositories[root] else { return nil }
            let status = trackedStatus
            return BranchHeader(
                branch: GitViews.repoBranchLabel(root, repo),
                repository: repo.remoteOrigin.flatMap { $0.isEmpty ? nil : originRepoLabel($0) } ?? root,
                baseBranch: status?.baseBranch,
                commitsAhead: status?.commits
            )
        }
    }

    // MARK: Files

    private func dropChangedHiddenLines() {
        hiddenLines?.dropChanged { files(forRepo: $0) }
    }

    func files(forRepo root: String) -> [GitFileDiff] {
        if let heldFiles, heldFiles.repoRoot == root { return heldFiles.files }
        return watcher.prepared[root]?.files ?? []
    }

    private func remoteFiles(_ diff: String?) -> [GitFileDiff] {
        guard let diff, !diff.isEmpty else { return [] }
        if let remoteFiles, remoteFiles.diff == diff { return remoteFiles.files }
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("git.parse", span) }
        #endif
        let files = parseGitDiff(diff)
        remoteFiles = (diff, files)
        return files
    }

    /// The cache key of the remote diff, nil when it cannot be fetched
    /// (`RemoteDiffPanel.tsx:75-81`).
    public var remoteDiffKey: QueryKey? {
        guard let status = selectedRemote else { return nil }
        let selector = GitViews.refSelector(for: status)
        guard selector != nil || !(status.url ?? "").isEmpty else { return nil }
        return .chatDiffContents(
            chatID: chatID,
            remoteOrigin: selector?.remoteOrigin ?? "",
            gitBranch: selector?.gitBranch ?? ""
        )
    }

    /// Observes the remote diff while the calling task runs.
    public func observeRemoteDiff() async {
        guard let key = remoteDiffKey, let status = selectedRemote else { return }
        let selector = GitViews.refSelector(for: status)
        let chatID = chatID
        let fetchDiff = fetchDiff
        await cache.observeUntilCancelled(QueryDefinition(key: key) { try await fetchDiff(chatID, selector) })
    }

    public struct ExternalAuthPrompt: Equatable {
        public let displayName: String
        public let isOwner: Bool
        public let loginURL: URL?
        public let error: ErrorAlertContent?
    }

    public enum Content: Equatable {
        /// No ref or repo to show: the remote empty states.
        case empty(title: String, body: String)
        case loading
        case failed(ErrorAlertContent)
        case authenticationRequired(ExternalAuthPrompt)
        case files([GitFileDiff], stats: DiffStats)
    }

    public var content: Content {
        switch effectiveView {
        case .local(let root):
            return .files(files(forRepo: root), stats: repoStats[root] ?? .zero)
        case .remote:
            guard let status = selectedRemote else { return remoteEmptyState }
            guard let key = remoteDiffKey else { return .files([], stats: .zero) }
            let state = cache.state(key)
            if let contents = cache.data(key, as: ChatDiffContents.self) {
                if let auth = contents.externalAuthRequired {
                    let isOwner = currentUserID?.isEmpty == false && currentUserID == chat?.ownerID
                    return .authenticationRequired(ExternalAuthPrompt(
                        displayName: auth.displayName,
                        isOwner: isOwner,
                        loginURL: isOwner ? GitViews.loginURL(auth, deployment: deploymentURL) : nil,
                        error: state.error.map { ErrorAlertContent($0, fallback: L10n.string("error.generic")) }
                    ))
                }
                return .files(remoteFiles(contents.diff), stats: DiffStats(additions: status.additions, deletions: status.deletions))
            }
            if let error = state.error { return .failed(ErrorAlertContent(error, fallback: L10n.string("error.generic"))) }
            return .loading
        }
    }

    /// Loading beats every settled state: the status row can still arrive
    /// (`GitPanel.tsx:694-719`).
    var remoteEmptyState: Content {
        if isGitStatusLoading {
            return .empty(title: L10n.string("git.empty.loading.title"), body: L10n.string("git.empty.loading.body"))
        }
        if hasGitContext {
            return .empty(title: L10n.string("git.empty.unpushed.title"), body: L10n.string("git.empty.unpushed.body"))
        }
        return .empty(title: L10n.string("git.empty.notSetUp.title"), body: L10n.string("git.empty.notSetUp.body"))
    }

    /// The open file is gone from its view, such as after a commit. A diff that loads, or a
    /// repository whose socket is away, says nothing about its files.
    var hasLostOpenFile: Bool {
        guard let openFile, case .files(let files, _) = content, !files.contains(where: { $0.name == openFile }) else { return false }
        return !(chosenView ?? effectiveView).isLocal || watcher.hasReceivedChanges
    }

    // MARK: Actions

    public func setDiffStyle(_ style: DiffStyle) {
        diffStyle = style
        preferences.write(PanelPreferences.diffStyleKey, style.rawValue)
    }

    func refreshRemoteDiffs() {
        cache.invalidateChatDiffContents(chatID)
    }

    /// `handleRefresh` (`GitPanel.tsx:296-310`).
    public func refresh() {
        cache.invalidateChatEntity(chatID)
        refreshRemoteDiffs()
        guard watcher.refresh() else {
            toast = CoderToast(style: .error, text: L10n.string("git.refresh.failed"), description: L10n.string("git.refresh.reconnecting"))
            return
        }
        refreshCount += 1
    }

    /// `handleCommit` (`GitPanel.tsx:401-412`): inserts the prompt unless the
    /// draft already has it, then focuses the composer.
    public func commit(repoRoot: String) {
        guard let composer else { return }
        let prompt = GitViews.commitPrompt(repoRoot: repoRoot)
        let current = composer.panelDraftText
        if !current.contains(prompt) {
            let isBlank = current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            composer.panelInsertText(isBlank ? prompt : "\n\n\(prompt)")
        }
        composer.focusComposer()
    }

    /// Whether "Commit" is enabled: the repo has a diff.
    public func canCommit(repoRoot: String) -> Bool {
        !(watcher.repositories[repoRoot]?.unifiedDiff ?? "").isEmpty
    }

    /// The files of the active view, for the pushed file screen.
    public var currentFiles: [GitFileDiff] {
        if case .files(let files, _) = content { return files }
        return []
    }

    /// Adds a line comment to the draft. The web then focuses the composer;
    /// on compact the composer is under the sheet, so "Review" does that.
    public func addComment(_ comment: DiffLineComment, focusComposer: Bool) {
        composer?.addLineComment(comment)
        if focusComposer { composer?.focusComposer() }
    }

    public var pendingCommentCount: Int { composer?.pendingLineCommentCount ?? 0 }
}
