import CoderAPI
import CoderModels
import CoderRealtime
import DesignKit
import DiffKit
import Foundation
@testable import PanelFeature
import QueryCache
import Testing

private struct Failure: Error {}

@MainActor
private func makeModel(
    chat: Chat?,
    harness: WatcherHarness,
    fetch: @escaping @Sendable (String, DiffStatusRef?) async throws -> ChatDiffContents = { _, _ in throw Failure() }
) -> (GitPanelModel, QueryCache) {
    let cache = QueryCache(sleep: { _ in })
    if let chat { cache.setData(.chatEntity(chatID: "chat-1"), as: Chat.self) { _ in chat } }
    let model = GitPanelModel(
        chatID: "chat-1", cache: cache, watcher: harness.watcher, preferences: .inMemory(),
        deploymentURL: URL(string: "https://coder.example.com"), fetchDiff: fetch
    )
    return (model, cache)
}

@MainActor
struct GitWatcherTests {
    @Test func theLastRootsStayKnownUntilTheNextSnapshot() async {
        let harness = WatcherHarness()
        await harness.send(.open)
        #expect(harness.watcher.lastKnownRoots == nil)
        await harness.send(changesFrame([repo("/a", diff: sampleDiff)]))
        #expect(harness.watcher.lastKnownRoots == nil)
        // The socket alone goes away: the panel keeps its diff.
        await harness.send(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1, retryingAt: .now)))
        #expect(harness.watcher.lastKnownRoots == ["/a"])
        #expect(!harness.watcher.repositories.isEmpty)
        await harness.send(.open)
        #expect(harness.watcher.lastKnownRoots == ["/a"])
        await harness.send(changesFrame([]))
        #expect(harness.watcher.lastKnownRoots == nil)
        #expect(harness.watcher.repositories.isEmpty)

        // The agent goes away: only the roots stay.
        await harness.send(changesFrame([repo("/b")]))
        await harness.finish()
        #expect(harness.watcher.repositories.isEmpty)
        #expect(harness.watcher.lastKnownRoots == ["/b"])
    }

    @Test func firstChangesReplaceLaterOnesUpsertAndRemove() async {
        let harness = WatcherHarness()
        await harness.send(.open)
        await harness.send(changesFrame([repo("/a", diff: sampleDiff), repo("/b")]))
        #expect(Set(harness.watcher.repositories.keys) == ["/a", "/b"])
        #expect(harness.watcher.everDirty == ["/a"])
        #expect(harness.watcher.hasReceivedChanges)

        await harness.send(changesFrame([repo("/b", removed: true), repo("/c", diff: "")]))
        #expect(Set(harness.watcher.repositories.keys) == ["/a", "/c"])

        // A reconnect's first message is the full state again.
        await harness.send(.open)
        await harness.send(changesFrame([repo("/c")]))
        #expect(Set(harness.watcher.repositories.keys) == ["/c"])
        #expect(harness.watcher.everDirty == ["/a"])
        await harness.finish()
    }

    @Test func refreshSendsTheRefreshMessage() async {
        let harness = WatcherHarness()
        await harness.send(.open)
        #expect(harness.watcher.refresh())
        #expect(harness.sent.all == [#"{"type":"refresh"}"#])
        await harness.finish()
    }

    @Test func preparedDiffsMatchCountingAndParsing() async {
        let harness = WatcherHarness()
        await harness.send(.open)
        await harness.send(changesFrame(edgeDiffs.map { repo($0.key, diff: $0.value) }))
        for (root, diff) in edgeDiffs {
            #expect(harness.watcher.prepared[root]?.stats == GitViews.countChanges(diff), "\(root)")
            #expect(harness.watcher.prepared[root]?.files == parseGitDiff(diff), "\(root)")
        }
        await harness.finish()
        #expect(harness.watcher.prepared.isEmpty)
    }

    @Test func preparedDiffsFollowEachRepo() async {
        let harness = WatcherHarness()
        await harness.send(.open)
        await harness.send(changesFrame([repo("/a", diff: sampleDiff), repo("/b", diff: renameDiff)]))
        let renamed = harness.watcher.prepared["/b"]?.files
        #expect(harness.watcher.prepared["/a"]?.stats == DiffStats(additions: 2, deletions: 1))

        // Only /a's diff changed; /b keeps its files through a branch switch.
        await harness.send(changesFrame([repo("/a", diff: noNewlineDiff), repo("/b", branch: "other", diff: renameDiff)]))
        #expect(harness.watcher.prepared["/a"]?.stats == DiffStats(additions: 1, deletions: 1))
        #expect(harness.watcher.prepared["/a"]?.files == parseGitDiff(noNewlineDiff))
        #expect(harness.watcher.prepared["/b"]?.files == renamed)

        await harness.send(changesFrame([repo("/a", diff: ""), repo("/b", removed: true)]))
        #expect(harness.watcher.prepared["/a"]?.stats == .zero)
        #expect(harness.watcher.prepared["/a"]?.files == [])
        #expect(harness.watcher.prepared["/b"] == nil)

        // A reconnect's full state drops repos it no longer lists.
        await harness.send(.open)
        await harness.send(changesFrame([repo("/c", diff: binaryDiff)]))
        #expect(Set(harness.watcher.prepared.keys) == ["/c"])
        #expect(harness.watcher.prepared["/c"]?.files.first?.isBinary == true)
        await harness.finish()
    }
}

struct GitViewsTests {
    @Test func countsLinesButNotFileHeaders() {
        #expect(GitViews.countChanges(sampleDiff) == DiffStats(additions: 2, deletions: 1))
        #expect(GitViews.countChanges(nil) == .zero)
        #expect(GitViews.countChanges("++x\n--y\n+++ b/z\n---\n ++\n+") == DiffStats(additions: 2, deletions: 1))
    }

    /// `countRepoChanges` splits on "\n" code units, so CRLF lines count.
    @Test func countsEdgeDiffsLikeTheirParsedFiles() {
        let expected: [String: DiffStats] = [
            "/crlf": DiffStats(additions: 2, deletions: 1),
            "/no-newline": DiffStats(additions: 1, deletions: 1),
            "/binary": .zero,
            "/rename": DiffStats(additions: 1, deletions: 1),
        ]
        for (root, diff) in edgeDiffs {
            let stats = GitViews.countChanges(diff)
            let files = parseGitDiff(diff)
            #expect(stats == expected[root], "\(root)")
            #expect(stats.additions == files.reduce(0) { $0 + $1.additions }, "\(root)")
            #expect(stats.deletions == files.reduce(0) { $0 + $1.deletions }, "\(root)")
        }
    }

    @Test func localReposUnionEverDirtyStillKnownAndSort() {
        let repos = [
            "/z": decodeFixture(WorkspaceAgentRepoChanges.self, repo("/z", diff: sampleDiff)),
            "/a": decodeFixture(WorkspaceAgentRepoChanges.self, repo("/a")),
            "/m": decodeFixture(WorkspaceAgentRepoChanges.self, repo("/m")),
        ]
        let roots = GitViews.localRepos(stats: GitViews.repoStats(repos.mapValues { GitViews.countChanges($0.unifiedDiff) }), everDirty: ["/a", "/gone"], repositories: repos)
        #expect(roots == ["/a", "/z"])
    }

    @Test func viewIDAndKeylessRows() {
        let keyless = makeStatus(diffStatus(origin: nil, branch: nil))
        #expect(GitViews.viewID(for: keyless) == "remote::")
        #expect(GitViews.isSelectableRef(keyless, primaryRefID: "remote::"))
        #expect(!GitViews.isSelectableRef(keyless, primaryRefID: "remote:o:b"))
        #expect(GitViews.refSelector(for: keyless) == nil)
        let keyed = makeStatus(diffStatus(origin: "o", branch: nil))
        #expect(GitViews.refSelector(for: keyed) == DiffStatusRef(remoteOrigin: "o", gitBranch: ""))
    }

    @Test func fallbackPrefersFirstLocalRepoThenPrimary() {
        let status = makeStatus(diffStatus())
        let primary = GitViews.viewID(for: status)
        #expect(GitViews.fallbackView(.remote(refID: primary), localRepos: ["/a"], remoteDiffStats: [], primaryRefID: primary)
            == .local(repoRoot: "/a"))
        #expect(GitViews.fallbackView(.remote(refID: "remote:x:y"), localRepos: [], remoteDiffStats: [status], primaryRefID: primary)
            == .remote(refID: primary))
        #expect(GitViews.fallbackView(.local(repoRoot: "/gone"), localRepos: ["/a"], remoteDiffStats: [status], primaryRefID: primary)
            == .remote(refID: primary))
        #expect(GitViews.fallbackView(.local(repoRoot: "/gone"), localRepos: ["/a"], remoteDiffStats: [], primaryRefID: primary)
            == .local(repoRoot: "/a"))
        #expect(GitViews.fallbackView(.local(repoRoot: "/a"), localRepos: ["/a"], remoteDiffStats: [status], primaryRefID: primary)
            == .local(repoRoot: "/a"))
    }

    @Test func remoteItemsNamePullRequestsAndBranches() {
        let pr = makeStatus(diffStatus(url: "https://github.com/coder/coder/pull/18411", state: "open", draft: true, title: "Fix race"))
        let item = GitViews.remoteItem(pr, hasMultipleOrigins: false)
        #expect(item.state == .draft)
        #expect(item.triggerIdentifier == "PR #18411")
        #expect(item.itemSecondary == "Fix race")

        let prefixed = GitViews.remoteItem(pr, hasMultipleOrigins: true)
        #expect(prefixed.itemPrimary == "coder/coder · PR #18411")

        let branch = GitViews.remoteItem(makeStatus(diffStatus(branch: "", extra: ["head_branch": "legacy"])), hasMultipleOrigins: false)
        #expect(branch.state == .branch)
        #expect(branch.itemPrimary == "Branch")
        #expect(branch.triggerIdentifier == "legacy")

        let merged = GitViews.remoteItem(makeStatus(diffStatus(prNumber: 7, state: "merged", draft: true)), hasMultipleOrigins: false)
        #expect(merged.state == .merged)
    }

    @Test func switcherMenuShowsEachPullRequestsStateAndDetail() {
        func pullRequest(_ number: Int, _ state: String?, draft: Bool = false) -> GitViewItem {
            GitViews.remoteItem(makeStatus(diffStatus(branch: "b\(number)", prNumber: number, state: state, draft: draft)), hasMultipleOrigins: false)
        }
        let items = [
            pullRequest(1, "merged"),
            pullRequest(2, "closed"),
            pullRequest(3, "open", draft: true),
            // A pull request with no state yet shows as open, as on the web.
            pullRequest(4, nil),
            GitViews.remoteItem(makeStatus(diffStatus(branch: "plain")), hasMultipleOrigins: false),
            GitViews.localItem("/home/coder/coder"),
        ]
        #expect(items.map { $0.state.pullRequestIndicator } == [.merged, .closed, .draft, .open, nil, nil])
        #expect(items.map(\.itemPrimary) == ["PR #1", "PR #2", "PR #3", "PR #4", "Branch", "Working"])
        #expect(items.map { GitViewChoices.menuDetail($0) } == [
            "Merged", "Closed", "Draft", "Open", "plain", "coder",
        ])
    }
}

@MainActor
struct GitPanelModelTests {
    @Test func opensOnTheFirstLocalRepoWhenNothingIsPushed() async {
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(), harness: harness)
        await harness.send(.open)
        await harness.send(changesFrame([repo("/home/coder/coder", diff: sampleDiff)]))
        #expect(model.effectiveView == .local(repoRoot: "/home/coder/coder"))
        #expect(model.items.map(\.itemPrimary) == ["Working"])
        #expect(model.segmentTitle(model.items[0]) == "Working · 1")
        guard case .files(let files, let stats) = model.content else {
            Issue.record("expected files")
            return
        }
        #expect(files.map(\.name) == ["provisionerd/runner.go"])
        #expect(stats == DiffStats(additions: 2, deletions: 1))
        await harness.finish()
    }

    @Test func remoteItemsComeFirstAndTheLocalRepoTracksItsPullRequest() async {
        let origin = "https://github.com/coder/coder.git"
        let pr = diffStatus(origin: origin, branch: "fix/race", url: "https://github.com/coder/coder/pull/18411", draft: true,
                            extra: ["commits": 3, "base_branch": "main"])
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(diffStatus: pr, diffStatuses: [pr]), harness: harness)
        await harness.send(.open)
        await harness.send(changesFrame([repo("/r", branch: "fix/race", origin: origin, diff: sampleDiff)]))
        #expect(model.items.map(\.id) == ["remote:\(origin):fix/race", "local:/r"])
        #expect(model.usesSegments)
        #expect(model.effectiveView == .remote(refID: "remote:\(origin):fix/race"))

        model.select(model.items[1])
        #expect(model.effectiveView == .local(repoRoot: "/r"))
        #expect(model.pullRequest?.number == "18411")
        #expect(model.pullRequest?.state == .draft)
        #expect(model.branchHeader == GitPanelModel.BranchHeader(branch: "fix/race", repository: "coder/coder", baseBranch: "main", commitsAhead: 3))
        await harness.finish()
    }

    @Test(arguments: [true, false])
    func aFileThatTheAgentCommittedIsGoneAndAReconnectKeepsIt(chosen: Bool) async throws {
        // A pushed branch takes the place of a chosen repository while that is away.
        let pr = diffStatus(branch: "other", url: "https://github.com/coder/coder/pull/1")
        let harness = WatcherHarness()
        let (model, cache) = makeModel(chat: chosen ? makeChat(diffStatus: pr, diffStatuses: [pr]) : makeChat(), harness: harness)
        await harness.send(.open)
        await harness.send(changesFrame([repo("/r", diff: sampleDiff)]))
        if chosen {
            model.select(try #require(model.items.first { $0.view == .local(repoRoot: "/r") }))
            let key = try #require(GitViews.refSelector(for: makeStatus(pr)).map {
                QueryKey.chatDiffContents(chatID: "chat-1", remoteOrigin: $0.remoteOrigin, gitBranch: $0.gitBranch)
            })
            cache.setData(key, as: ChatDiffContents.self) { _ in decodeFixture(ChatDiffContents.self, ["chat_id": "chat-1", "diff": noNewlineDiff]) }
        }
        model.openFile = "provisionerd/runner.go"
        #expect(!model.hasLostOpenFile)

        await harness.send(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1, retryingAt: .now)))
        #expect(!model.hasLostOpenFile)
        await harness.send(.open)
        #expect(!model.hasLostOpenFile)
        await harness.send(changesFrame([repo("/r", diff: sampleDiff)]))
        #expect(!model.hasLostOpenFile)

        await harness.send(changesFrame([repo("/r", diff: "")]))
        #expect(model.hasLostOpenFile)
        model.openFile = nil
        #expect(!model.hasLostOpenFile)

        // The agent goes away with the repository.
        await harness.send(changesFrame([repo("/r", diff: sampleDiff)]))
        model.openFile = "provisionerd/runner.go"
        await harness.finish()
        #expect(!model.hasLostOpenFile)
    }

    @Test func aRemoteFileIsNotGoneWhileItsDiffLoads() throws {
        let status = diffStatus(origin: "o", branch: "b")
        let (model, cache) = makeModel(chat: makeChat(diffStatus: status, diffStatuses: [status]), harness: WatcherHarness())
        model.openFile = "provisionerd/runner.go"
        #expect(model.content == .loading)
        #expect(!model.hasLostOpenFile)
        let key = try #require(model.remoteDiffKey)
        cache.setData(key, as: ChatDiffContents.self) { _ in decodeFixture(ChatDiffContents.self, ["chat_id": "chat-1", "diff": sampleDiff]) }
        #expect(!model.hasLostOpenFile)
        cache.setData(key, as: ChatDiffContents.self) { _ in decodeFixture(ChatDiffContents.self, ["chat_id": "chat-1", "diff": noNewlineDiff]) }
        #expect(model.hasLostOpenFile)
    }

    @Test func emptyStatesFollowLoadingThenContext() async {
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(), harness: harness)
        #expect(model.content == .empty(title: "Git is not set up for this chat.", body: "Git status will appear here once a Git repository is detected in the workspace."))
        model.isAgentConnected = true
        #expect(model.content == .empty(title: "Waiting for Git status", body: "Checking the workspace for Git repositories."))
        await harness.finish()
    }

    @Test func remoteDiffIsFetchedWithTheRefSelector() async throws {
        let status = diffStatus(origin: "o", branch: "b", extra: ["additions": 2, "deletions": 1])
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(diffStatus: status, diffStatuses: [status]), harness: harness) { chatID, ref in
            #expect(chatID == "chat-1")
            #expect(ref == DiffStatusRef(remoteOrigin: "o", gitBranch: "b"))
            return decodeFixture(ChatDiffContents.self, ["chat_id": "chat-1", "diff": sampleDiff])
        }
        #expect(model.remoteDiffKey == .chatDiffContents(chatID: "chat-1", remoteOrigin: "o", gitBranch: "b"))
        #expect(model.content == .loading)
        let task = Task { await model.observeRemoteDiff() }
        for _ in 0..<200 { await Task.yield() }
        guard case .files(let files, let stats) = model.content else {
            Issue.record("expected files, got \(model.content)")
            task.cancel()
            return
        }
        #expect(files.count == 1)
        #expect(stats == DiffStats(additions: 2, deletions: 1))
        task.cancel()
        await harness.finish()
    }

    @Test("A failed remote diff keeps the error's detail (DiffViewer.tsx:528-530)")
    func remoteDiffFailureShowsTheDetail() async throws {
        let status = diffStatus(origin: "o", branch: "b")
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(diffStatus: status, diffStatuses: [status]), harness: harness) { _, _ in
            throw APIError.http(
                status: 500,
                response: APIErrorResponse(message: "Failed to get chat diff.", detail: "github diff request failed with status 401: Bad credentials"),
                body: nil
            )
        }
        let task = Task { await model.observeRemoteDiff() }
        for _ in 0..<200 { await Task.yield() }
        guard case .failed(let error) = model.content else {
            Issue.record("expected failed, got \(model.content)")
            task.cancel()
            return
        }
        #expect(error.message == "Failed to get chat diff.")
        #expect(error.detail == "github diff request failed with status 401: Bad credentials")
        #expect(!error.showsWorkspacesLink)
        task.cancel()
        await harness.finish()
    }

    private func authRequired(_ url: String = "https://coder.example.com/external-auth/github-test") -> ChatDiffContents {
        decodeFixture(ChatDiffContents.self, [
            "chat_id": "chat-1",
            "external_auth_required": [
                "provider_id": "github-test", "display_name": "GitHub", "display_icon": "",
                "authenticate_url": url,
            ],
        ])
    }

    @Test func onlyTheChatOwnerCanAuthenticateTheRemoteDiff() async throws {
        let status = diffStatus()
        let harness = WatcherHarness()
        let (model, cache) = makeModel(chat: makeChat(diffStatus: status, diffStatuses: [status]), harness: harness)
        let key = try #require(model.remoteDiffKey)
        cache.setData(key, as: ChatDiffContents.self) { _ in authRequired() }
        let viewer = GitPanelModel.ExternalAuthPrompt(displayName: "GitHub", isOwner: false, loginURL: nil, error: nil)
        #expect(model.content == .authenticationRequired(viewer))
        model.currentUserID = "guest"
        #expect(model.content == .authenticationRequired(viewer))
        model.currentUserID = "me"
        #expect(model.content == .authenticationRequired(.init(
            displayName: "GitHub", isOwner: true,
            loginURL: URL(string: "https://coder.example.com/external-auth/github-test"), error: nil
        )))
        cache.setData(key, as: ChatDiffContents.self) { _ in ChatDiffContents(chatID: "chat-1", diff: sampleDiff) }
        #expect(model.currentFiles.map(\.name) == ["provisionerd/runner.go"])
        await harness.finish()
    }

    @Test(arguments: [
        "https://other.example.com/external-auth/github-test",
        "http://coder.example.com/external-auth/github-test",
        "https://coder.example.com:8443/external-auth/github-test",
        "https://guest@coder.example.com/external-auth/github-test",
        "https://coder.example.com/external-auth/another-provider",
        "https://coder.example.com/external-auth/github-test?redirect=https://other.example.com",
        "https://coder.example.com/external-auth/github-test/../other",
        "https://coder.example.com/external-auth%2Fgithub-test",
    ])
    func rejectsMismatchedDiffLoginURLs(_ url: String) throws {
        let auth = try #require(authRequired(url).externalAuthRequired)
        #expect(GitViews.loginURL(auth, deployment: URL(string: "https://coder.example.com")) == nil)
    }

    @Test func loginRefreshesEveryChatRefAndKeepsThePromptOnFailure() async throws {
        let status = diffStatus()
        let harness = WatcherHarness()
        let (model, cache) = makeModel(chat: makeChat(diffStatus: status, diffStatuses: [status]), harness: harness)
        model.currentUserID = "me"
        await harness.send(.open)
        let active = try #require(model.remoteDiffKey)
        let otherRef = QueryKey.chatDiffContents(chatID: model.chatID, remoteOrigin: "other", gitBranch: "main")
        let otherChat = QueryKey.chatDiffContents(chatID: "chat-2", remoteOrigin: "other", gitBranch: "main")
        for key in [active, otherRef, otherChat] {
            cache.setData(key, as: ChatDiffContents.self) { _ in authRequired() }
        }
        model.refreshRemoteDiffs()
        #expect(cache.state(active).isInvalidated)
        #expect(cache.state(otherRef).isInvalidated)
        #expect(!cache.state(otherChat).isInvalidated)
        #expect(!cache.state(.chatEntity(chatID: model.chatID)).isInvalidated)
        #expect(harness.sent.all.isEmpty)

        cache.observe(QueryDefinition(key: active) { () async throws -> ChatDiffContents in
            throw APIError.http(status: 500, response: APIErrorResponse(message: "Diff unavailable", detail: "Try again"), body: nil)
        })
        defer { cache.release(active) }
        await cache.refetch(active)
        guard case .authenticationRequired(let prompt) = model.content else {
            Issue.record("expected authentication prompt to persist alongside the error")
            await harness.finish()
            return
        }
        #expect(prompt.loginURL == URL(string: "https://coder.example.com/external-auth/github-test"))
        #expect(prompt.error?.message == "Diff unavailable")
        #expect(prompt.error?.detail == "Try again")
        await harness.finish()
    }

    @Test func keylessStatusWithoutURLHasNoFetch() async {
        let status = diffStatus(origin: nil, branch: nil)
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(diffStatus: status, diffStatuses: [status]), harness: harness)
        #expect(model.remoteDiffKey == nil)
        #expect(model.content == .files([], stats: .zero))
        await harness.finish()
    }

    @Test func commitInsertsThePromptOnce() async {
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(), harness: harness)
        let composer = FakeComposer()
        model.composer = composer
        let prompt = "Commit and push the working changes in /r. If there are unstaged files, commit them too."

        model.commit(repoRoot: "/r")
        #expect(composer.panelDraftText == prompt)
        model.commit(repoRoot: "/r")
        #expect(composer.panelDraftText == prompt)
        #expect(composer.focusCount == 2)

        composer.panelDraftText = "Also run the tests."
        model.commit(repoRoot: "/r")
        #expect(composer.panelDraftText == "Also run the tests.\n\n\(prompt)")
        await harness.finish()
    }

    @Test func refreshWhileDisconnectedShowsTheToast() async {
        let harness = WatcherHarness()
        await harness.finish()
        let (model, _) = makeModel(chat: makeChat(), harness: harness)
        model.refresh()
        #expect(model.toast?.text == "Unable to refresh git status.")
        #expect(model.toast?.description == "Connection lost. Reconnecting…")
    }

    @Test func theWorkingDiffWaitsWhileACommentIsOpen() async {
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(), harness: harness)
        await harness.send(.open)
        await harness.send(changesFrame([repo("/a", diff: sampleDiff)]))
        model.commentBox = DiffCommentBox(fileName: "provisionerd/runner.go", line: 11, side: .additions)
        await harness.send(changesFrame([repo("/a", diff: noNewlineDiff)]))
        #expect(model.currentFiles == parseGitDiff(sampleDiff))
        model.commentBox = DiffCommentBox(fileName: "provisionerd/runner.go", line: 12, side: .additions)
        #expect(model.currentFiles == parseGitDiff(sampleDiff))
        model.commentBox = nil
        #expect(model.currentFiles == parseGitDiff(noNewlineDiff))
        await harness.finish()
    }

    @Test func aCommentHoldsOnlyItsRepository() async {
        let harness = WatcherHarness()
        let (model, _) = makeModel(chat: makeChat(), harness: harness)
        await harness.send(.open)
        await harness.send(changesFrame([repo("/a", diff: sampleDiff), repo("/b", diff: sampleDiff)]))
        model.commentBox = DiffCommentBox(fileName: "provisionerd/runner.go", line: 11, side: .additions)
        await harness.send(changesFrame([repo("/b", diff: noNewlineDiff)]))
        #expect(model.files(forRepo: "/b") == parseGitDiff(noNewlineDiff))
        await harness.finish()
    }

    @Test func diffStyleIsPersisted() async {
        let harness = WatcherHarness()
        let preferences = PanelPreferences.inMemory()
        let cache = QueryCache()
        let model = GitPanelModel(chatID: "chat-1", cache: cache, watcher: harness.watcher, preferences: preferences) { _, _ in throw Failure() }
        #expect(model.diffStyle == .unified)
        model.setDiffStyle(.split)
        #expect(preferences.read("agents.diff-view-style") == "split")
        let reloaded = GitPanelModel(chatID: "chat-1", cache: cache, watcher: harness.watcher, preferences: preferences) { _, _ in throw Failure() }
        #expect(reloaded.diffStyle == .split)
        await harness.finish()
    }
}

struct DiffCommentTests {
    @Test func sameSideSelectionIsNormalized() {
        let box = DiffCommentBox(fileName: "f", line: 14, side: .additions).extended(to: 11, side: .additions)
        #expect(box.contentRange == (11, 14, .additions))
        #expect(box.contains(line: 12, side: .additions))
        #expect(!box.contains(line: 12, side: .deletions))
    }

    @Test func crossSideSelectionUsesTheEndPoint() {
        let box = DiffCommentBox(fileName: "f", line: 3, side: .deletions).extended(to: 9, side: .additions)
        #expect(box.contentRange == (9, 9, .additions))
    }

    @Test func commentCarriesTheSelectedLinesAndTrimmedText() {
        let files = parseGitDiff(sampleDiff)
        let box = DiffCommentBox(fileName: "provisionerd/runner.go", line: 11, side: .additions).extended(to: 12, side: .additions)
        let comment = DiffLineComment(box: box, files: files, text: "  use a const \n")
        #expect(comment == DiffLineComment(fileName: "provisionerd/runner.go", startLine: 11, endLine: 12, content: "b := 3\nc := 4", text: "use a const"))
        #expect(DiffLineComment(box: box, files: files, text: "  ") == nil)
    }

    // The diff view expands tabs for display; the comment quotes the raw
    // lines.
    @Test func commentQuotesTheRawLinesWithTheirTabs() {
        let files = parseGitDiff("diff --git a/f.go b/f.go\n--- a/f.go\n+++ b/f.go\n@@ -1,2 +1,2 @@\n \tfunc() {\n-\t\treturn\n+\t\treturn nil\n")
        let box = DiffCommentBox(fileName: "f.go", line: 1, side: .additions).extended(to: 2, side: .additions)
        #expect(DiffLineComment(box: box, files: files, text: "check")?.content == "\tfunc() {\n\t\treturn nil")
    }
}
