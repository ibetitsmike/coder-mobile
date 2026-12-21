#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import DiffKit
import Foundation
import PanelFeature
import QueryCache
import SwiftUI
import UIKit

/// `Debug-GitPerf`: the conversation with its Git panel (inline on regular
/// width, the sheet on compact) over a large working tree: a 2 MB diff of
/// 120 files, a repo whose first file has about 4000 changed rows, and a
/// small repo. The git socket is fed the way the workspace agent feeds it
/// (`agent/agentgit/agentgit.go`): the full state first, a frame with only
/// the changed repos at most once a second while the agent edits, and an
/// empty frame every 5 s otherwise. Each second it prints the main thread's
/// frames and busy time (`Probe git ...`), the probed spans and counts
/// (`StreamSpans ...`) and the memory footprint.
///
/// Phases: `load`, `idle`, `edit` (the 2 MB repo changes every second),
/// `open` (the big file: pushed on compact, the repo's inline list on
/// regular), `scroll` (the diff's scroll view driven down and back up),
/// `editOpen` (the big file changes every second while it is open),
/// `summary` (the Summary tab while the chat updates every second).
/// `-CoderGitPerfStyle split` picks the split layout (regular only).
@MainActor
enum GitPerfHarness {
    nonisolated static let repoA = "/home/coder/coder"
    nonisolated static let repoB = "/home/coder/site"
    nonisolated static let repoC = "/home/coder/docs"
    nonisolated static let bigFile = "site/src/api/typesGenerated.ts"
    nonisolated static let origin = "https://github.com/coder/coder.git"

    /// Hands each git socket connection's continuation to the phase script.
    final class Socket: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: AsyncStream<RealtimeEvent>.Continuation?
        private var pending: [String] = []

        func connect() -> AsyncStream<RealtimeEvent> {
            AsyncStream { continuation in
                let queued: [String] = lock.withLock {
                    self.continuation?.finish()
                    self.continuation = continuation
                    defer { pending = [] }
                    return pending
                }
                continuation.yield(.open)
                for text in queued { continuation.yield(.frame(.text(text))) }
            }
        }

        func send(_ text: String) {
            lock.withLock {
                if let continuation { continuation.yield(.frame(.text(text))) } else { pending.append(text) }
            }
        }
    }

    // MARK: Diffs

    /// 120 Go files of ten hunks each, about 2 MB. `edits[i]` changes one
    /// added line of file `i % 120`.
    nonisolated static func repoADiff(edits: [Int: Int]) -> String {
        var out = ""
        out.reserveCapacity(2_200_000)
        for file in 0..<120 {
            let path = "coderd/pkg\(file / 10)/handler\(file).go"
            out += "diff --git a/\(path) b/\(path)\nindex 3b18e51..a9c2f04 100644\n--- a/\(path)\n+++ b/\(path)\n"
            for hunk in 0..<10 {
                let start = 40 + hunk * 60
                out += "@@ -\(start),14 +\(start),16 @@ func handle\(file)_\(hunk)(ctx context.Context) error {\n"
                for k in 0..<3 { out += " \tvalue\(file)_\(hunk)_\(k) := compute(ctx, \"abcdefghijklmnopqrstuvwxyz\", \(k))\n" }
                for k in 0..<8 { out += "-\tresult\(file)_\(hunk)_\(k) := legacyCompute(ctx, \"abcdefghijklmnop\", \(k), nil)\n" }
                for k in 0..<10 {
                    let edit = hunk == 0 && k == 0 ? edits[file].map { " // edit \($0)" } ?? "" : ""
                    out += "+\tresult\(file)_\(hunk)_\(k) := compute(ctx, \"abcdefghijklmnop\", \(k), opts)\(edit)\n"
                }
                for k in 3..<6 { out += " \tvalue\(file)_\(hunk)_\(k) := compute(ctx, \"abcdefghijklmnopqrstuvwxyz\", \(k))\n" }
            }
        }
        return out
    }

    /// The big TypeScript file first (8 hunks of 50 blocks, 3900 unified
    /// rows; every third block has more additions than deletions, so split
    /// rows have missing sides), then three small files. `edit` changes
    /// one line of the big file.
    nonisolated static func repoBDiff(edit: Int) -> String {
        var out = "diff --git a/\(bigFile) b/\(bigFile)\nindex 51c0d2e..7f3a9b1 100644\n--- a/\(bigFile)\n+++ b/\(bigFile)\n"
        var oldLine = 1
        var newLine = 1
        for hunk in 0..<8 {
            var body = ""
            var oldCount = 0
            var newCount = 0
            for block in 0..<50 {
                let n = hunk * 50 + block
                for k in 0..<2 { body += " export interface Context\(n)_\(k) { readonly id: string; readonly name: string }\n" }
                let (deletions, additions) = block % 3 == 2 ? (2, 6) : (4, 4)
                for k in 0..<deletions { body += "-export interface Type\(n)_\(k) { field\(k): string; legacy: number }\n" }
                for k in 0..<additions {
                    let suffix = n == 0 && k == 0 && edit > 0 ? " // edit \(edit)" : ""
                    body += "+export interface Type\(n)_\(k) { field\(k): string; renamed: number | null }\(suffix)\n"
                }
                oldCount += 2 + deletions
                newCount += 2 + additions
            }
            out += "@@ -\(oldLine),\(oldCount) +\(newLine),\(newCount) @@ export namespace Api\(hunk) {\n" + body
            oldLine += oldCount + 40
            newLine += newCount + 40
        }
        for file in 0..<3 { out += smallFile("site/src/pages/Page\(file).tsx") }
        return out
    }

    nonisolated static func repoCDiff() -> String {
        smallFile("docs/admin/setup.md") + smallFile("docs/admin/upgrade.md")
    }

    nonisolated private static func smallFile(_ path: String) -> String {
        "diff --git a/\(path) b/\(path)\nindex 1111111..2222222 100644\n--- a/\(path)\n+++ b/\(path)\n"
            + "@@ -10,4 +10,5 @@ section\n context one\n-old line\n+new line\n+added line\n context two\n context three\n"
    }

    nonisolated static func frame(_ repos: [(root: String, diff: String)]) -> String {
        var message: [String: Any] = ["type": "changes", "scanned_at": "2026-11-25T12:00:00Z"]
        if !repos.isEmpty {
            message["repositories"] = repos.map { repo in
                ["repo_root": repo.root, "branch": "sample/feature", "remote_origin": origin, "unified_diff": repo.diff] as [String: Any]
            }
        }
        let data = try! JSONSerialization.data(withJSONObject: message)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Panel

    static func panel(socket: Socket, style: String) -> (ChatPanelModel, QueryCache) {
        let now = Date()
        let chat = chat(now: now, minutesAgo: 10)
        let cache = QueryCache()
        cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
        let watcher = GitWatcher(service: GitWatchService { _ in socket.connect() })
        let preferences = PanelPreferences.inMemory()
        preferences.write("agents.last-active-tab.\(chat.id)", PanelTab.git.rawValue)
        preferences.write("agents.diff-view-style", style)
        let remote = AgentsHarness.decode(ChatDiffContents.self, ["chat_id": chat.id, "diff": repoCDiff()])
        let git = GitPanelModel(chatID: chat.id, cache: cache, watcher: watcher, preferences: preferences) { _, _ in remote }
        let workspace = PanelHarness.workspace(now: now, withMenuItems: true, name: "coder-dev-jordan")
        let regions = AgentsHarness.decode(RegionsResponse.self, ["regions": [[
            "id": "region-1", "name": "primary", "display_name": "Default", "icon_url": "", "healthy": true,
            "path_app_url": "https://coder.example.com", "wildcard_hostname": "*.apps.coder.example.com",
        ]]])
        let ports = AgentsHarness.decode(WorkspaceAgentListeningPortsResponse.self, ["ports": [
            ["process_name": "node", "network": "tcp", "port": 3000],
        ]])
        let watch = ChatWorkspaceWatch(service: ChatWorkspaceService(
            workspace: { _ in workspace },
            watch: { _ in AsyncStream { $0.yield(.open) } },
            regions: { regions },
            listeningPorts: { _ in
                StreamPerfSpans.count("req.listeningPorts")
                return ports
            }
        ))
        let summary = ChatSummaryModel(
            chatID: chat.id,
            cache: cache,
            fetchEntitlements: { Entitlements(features: [:], hasLicense: false) },
            fetchCost: { _ in ChatCost(chatID: chat.id, totalCostMicros: 0, requestCount: 0, unpricedRequestCount: 0) }
        )
        let panel = ChatPanelModel(
            chatID: chat.id, cache: cache, summary: summary, git: git, workspace: watch,
            terminal: PanelHarness.sampleTerminal, deploymentURL: URL(string: "https://coder.example.com")!, preferences: preferences
        )
        return (panel, cache)
    }

    /// The chat with a pull request and a long markdown summary.
    static func chat(now: Date, minutesAgo: Double) -> Chat {
        let status: [String: Any] = [
            "chat_id": ConversationHarness.chatID, "remote_origin": origin, "git_branch": "sample/feature",
            "url": "https://github.com/coder/coder/pull/18411", "pull_request_state": "open",
            "pull_request_title": "feat: large refactor", "pull_request_draft": false,
            "changes_requested": false, "additions": 30_000, "deletions": 12_000, "changed_files": 126,
            "base_branch": "main", "head_branch": "sample/feature", "pr_number": 18411, "commits": 12,
        ]
        let summary = (1...12).map { "- Step \($0): moved the **handler \($0)** to `compute` and updated [the docs](https://coder.com/docs)" }
            .joined(separator: "\n")
        return AgentsHarness.chat(2, "Refactor the handlers", status: "running", ago: minutesAgo * 60, now: now, extra: [
            "workspace_id": AgentsHarness.workspaceID, "agent_id": PanelHarness.agentID,
            "diff_status": status, "diff_statuses": [status],
            "summary": "Refactored every handler onto `compute`.\n\n" + summary,
        ])
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}

/// Prints the time from an action to the next display link callback,
/// which waits for the main thread to finish the action's work.
@MainActor
final class GitPerfFirstTick {
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var label = ""

    func arm(_ label: String) {
        self.label = label
        start = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        print(String(format: "GitFirstTick %@ ms=%.1f", label, (CACurrentMediaTime() - start) * 1000))
        link.invalidate()
        self.link = nil
    }
}

/// Drives the tallest vertical scroll view outside the transcript, as a
/// steady fling would, down for `seconds` and back up.
@MainActor
final class GitPerfScroller {
    private var link: CADisplayLink?
    private weak var scrollView: UIScrollView?
    private var speed: CGFloat = 0
    private var last: CFTimeInterval = 0
    private(set) var distance: CGFloat = 0

    /// `transcript` drives the chat transcript instead.
    func start(pointsPerSecond: CGFloat, transcript: Bool = false) -> String {
        guard let scrollView = Self.target(transcript: transcript) else { return "none" }
        self.scrollView = scrollView
        speed = pointsPerSecond
        last = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        return String(format: "content=%.0fx%.0f", scrollView.contentSize.width, scrollView.contentSize.height)
    }

    func reverse() { speed = -speed }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scrollView else { return }
        let now = link.timestamp
        let step = speed * CGFloat(now - last)
        last = now
        let maxY = max(scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height, 0)
        let minY = -scrollView.adjustedContentInset.top
        let y = min(max(scrollView.contentOffset.y + step, minY), maxY)
        distance += abs(y - scrollView.contentOffset.y)
        scrollView.contentOffset.y = y
    }

    private static func target(transcript: Bool) -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var best: UIScrollView?
        func visit(_ view: UIView) {
            // The inline diff list is the one collection view to drive.
            let isDiff = view.accessibilityIdentifier == "git.inlineDiff"
            if transcript {
                if let scroll = view as? UICollectionView, scroll.window != nil,
                   scroll.contentSize.height > (best?.contentSize.height ?? 0) {
                    best = scroll
                }
            } else if let scroll = view as? UIScrollView, isDiff || !(scroll is UICollectionView), !(scroll is UITableView), !(scroll is UITextView),
               scroll.contentSize.height > scroll.bounds.height + 100, scroll.window != nil,
               scroll.contentSize.height > (best?.contentSize.height ?? 0) {
                best = scroll
            }
            view.subviews.forEach(visit)
        }
        windows.forEach(visit)
        return best
    }
}

struct HarnessGitPerf: View {
    @State private var conversation = ConversationHarness.model()
    @State private var composer: ComposerModel
    @State private var panel: ChatPanelModel
    @State private var bridge: ComposerPanelBridge
    @State private var path = [0]
    private let socket: GitPerfHarness.Socket
    private let cache: QueryCache
    @Environment(\.horizontalSizeClass) private var sizeClass

    init() {
        let conversation = ConversationHarness.model()
        let composer = ConversationHarness.composer(for: conversation)
        let socket = GitPerfHarness.Socket()
        self.socket = socket
        _conversation = State(initialValue: conversation)
        _composer = State(initialValue: composer)
        _bridge = State(initialValue: ComposerPanelBridge(composer: composer))
        let (panel, cache) = GitPerfHarness.panel(socket: socket, style: UserDefaults.standard.string(forKey: "CoderGitPerfStyle") ?? "unified")
        _panel = State(initialValue: panel)
        self.cache = cache
        UserDefaults.standard.set(true, forKey: PanelPreference.openKey)
    }

    var body: some View {
        TabView(selection: .constant(0)) {
            Tab("Agents", image: "coder.agents", value: 0) {
                NavigationStack(path: $path) {
                    Color.clear
                        .navigationDestination(for: Int.self) { _ in
                            ConversationWithPanel(panel: panel, bridge: bridge, opensSheet: true) { isPanelOpen in
                                ConversationView(
                                    model: conversation, composer: composer,
                                    context: ConversationHarness.context,
                                    workspaceName: panel.workspaceName,
                                    workspaceMenu: conversationWorkspaceMenu(panel: panel, isPanelOpen: isPanelOpen) { _ in },
                                    isPanelOpen: isPanelOpen
                                )
                            }
                        }
                }
            }
            Tab("Workspaces", systemImage: "display", value: 1) { Color.clear }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) { Color.clear }
        }
        .task { await run() }
    }

    // MARK: The phase script

    @State private var phase = "load"
    @State private var second = 0
    @State private var windowStart = CACurrentMediaTime()
    private let firstTick = GitPerfFirstTick()

    private func run() async {
        panel.git.composer = bridge
        panel.git.wrapsLines = UserDefaults.standard.bool(forKey: "CoderGitPerfWrap")
        StreamPerfSpans.isActive = true
        _ = StreamPerfSpans.drain()
        TranscriptPerfProbe.shared.begin()
        windowStart = CACurrentMediaTime()
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                if CACurrentMediaTime() - windowStart >= 1 { newWindow() }
            }
        }
        defer { ticker.cancel() }

        // The full state: every repo.
        let first = await Task.detached {
            GitPerfHarness.frame([
                (GitPerfHarness.repoA, GitPerfHarness.repoADiff(edits: [:])),
                (GitPerfHarness.repoB, GitPerfHarness.repoBDiff(edit: 0)),
                (GitPerfHarness.repoC, GitPerfHarness.repoCDiff()),
            ])
        }.value
        try? await Task.sleep(for: .seconds(1))
        newWindow()
        firstTick.arm("load")
        socket.send(first)
        await waitUntil { panel.git.items.contains { $0.view == .local(repoRoot: GitPerfHarness.repoA) } }
        select(GitPerfHarness.repoA)
        try? await Task.sleep(for: .seconds(3))

        phase = "idle"
        let empty = GitPerfHarness.frame([])
        for _ in 0..<2 {
            socket.send(empty)
            try? await Task.sleep(for: .seconds(4))
        }

        phase = "edit"
        var edits: [Int: Int] = [:]
        for tick in 1...20 {
            edits[(tick * 7) % 120] = tick
            let snapshot = edits
            let text = await Task.detached { GitPerfHarness.frame([(GitPerfHarness.repoA, GitPerfHarness.repoADiff(edits: snapshot))]) }.value
            socket.send(text)
            try? await Task.sleep(for: .seconds(1))
        }

        if stopAfter == phase { return await finish() }
        phase = "open"
        newWindow()
        firstTick.arm("open")
        select(GitPerfHarness.repoB)
        if sizeClass == .compact { panel.git.openFile = GitPerfHarness.bigFile }
        try? await Task.sleep(for: .seconds(4))

        if stopAfter == phase { return await finish() }
        phase = "scroll"
        let scroller = GitPerfScroller()
        print("GitScroll target \(scroller.start(pointsPerSecond: 2500))")
        try? await Task.sleep(for: .seconds(5))
        scroller.reverse()
        try? await Task.sleep(for: .seconds(5))
        scroller.stop()
        print(String(format: "GitScroll distance=%.0f", scroller.distance))

        if stopAfter == phase { return await finish() }
        phase = "editOpen"
        for tick in 1...10 {
            let text = await Task.detached { GitPerfHarness.frame([(GitPerfHarness.repoB, GitPerfHarness.repoBDiff(edit: tick))]) }.value
            socket.send(text)
            try? await Task.sleep(for: .seconds(1))
        }

        if stopAfter == phase { return await finish() }
        phase = "summary"
        panel.git.openFile = nil
        panel.tab = .summary
        try? await Task.sleep(for: .seconds(1))
        for tick in 1...6 {
            let chat = GitPerfHarness.chat(now: .now, minutesAgo: Double(10 - tick) / 10)
            cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
            try? await Task.sleep(for: .seconds(1))
        }

        await finish()
    }

    /// `-CoderGitPerfStopAfter <phase>` ends the run after that phase.
    private var stopAfter: String? { UserDefaults.standard.string(forKey: "CoderGitPerfStopAfter") }

    private func finish() async {
        phase = "end"
        try? await Task.sleep(for: .seconds(1.1))
        print("Probe done")
    }

    private func select(_ root: String) {
        if let item = panel.git.items.first(where: { $0.view == .local(repoRoot: root) }) { panel.git.select(item) }
    }

    /// Ends the current window and starts the next, so an action taken
    /// right after it is the window's first event.
    private func newWindow() {
        second += 1
        TranscriptPerfProbe.shared.end("git t=\(second) phase=\(phase)")
        let totals = StreamPerfSpans.drain().sorted { $0.key < $1.key }
        let fields = totals.map { name, total in
            var field = "\(name)=" + String(format: "%.1f/%d/%.1f", total.mainMs, total.mainCount, total.mainMaxMs)
            if total.otherCount > 0 { field += String(format: "/off=%.1f/%d", total.otherMs, total.otherCount) }
            return field
        }
        print("StreamSpans t=\(second) phase=\(phase) " + fields.joined(separator: " "))
        print(String(format: "GitMem t=%d phase=%@ footprintMB=%.1f", second, phase, GitPerfHarness.footprintMB()))
        TranscriptPerfProbe.shared.begin()
        windowStart = CACurrentMediaTime()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
#endif
