import CoderModels
import CoderRealtime
import Foundation
@testable import PanelFeature

func decodeFixture<T: Decodable>(_ type: T.Type, _ object: Any) -> T {
    let data = try! JSONSerialization.data(withJSONObject: object)
    do {
        return try WireJSON.decoder.decode(T.self, from: data)
    } catch {
        fatalError("Test fixture for \(T.self) does not decode: \(error)")
    }
}

func diffStatus(
    origin: String? = "https://github.com/coder/coder.git",
    branch: String? = "fix/race",
    url: String? = nil,
    prNumber: Int? = nil,
    state: String? = nil,
    draft: Bool = false,
    title: String = "",
    extra: [String: Any] = [:]
) -> [String: Any] {
    var object: [String: Any] = [
        "chat_id": "chat-1",
        "pull_request_title": title,
        "pull_request_draft": draft,
        "changes_requested": false,
        "additions": 0,
        "deletions": 0,
        "changed_files": 0,
    ]
    if let origin { object["remote_origin"] = origin }
    if let branch { object["git_branch"] = branch }
    if let url { object["url"] = url }
    if let prNumber { object["pr_number"] = prNumber }
    if let state { object["pull_request_state"] = state }
    object.merge(extra) { $1 }
    return object
}

func makeStatus(_ object: [String: Any]) -> ChatDiffStatus {
    decodeFixture(ChatDiffStatus.self, object)
}

func makeChat(diffStatus: [String: Any]? = nil, diffStatuses: [[String: Any]] = [], extra: [String: Any] = [:]) -> Chat {
    var object: [String: Any] = [
        "id": "chat-1",
        "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
        "owner_id": "me",
        "last_model_config_id": "",
        "title": "Chat",
        "title_source": "generated",
        "title_updated_at": "2026-11-20T10:00:00Z",
        "status": "waiting",
        "created_at": "2026-11-20T10:00:00Z",
        "updated_at": "2026-11-20T10:00:00Z",
        "archived": false,
        "shared": false,
        "pin_order": 0,
        "mcp_server_ids": [],
        "labels": [:],
        "has_unread": false,
        "client_type": "ui",
        "children": [],
        "diff_statuses": diffStatuses,
    ]
    if let diffStatus { object["diff_status"] = diffStatus }
    object.merge(extra) { $1 }
    return decodeFixture(Chat.self, object)
}

func repo(_ root: String, branch: String = "main", origin: String? = nil, diff: String? = nil, removed: Bool? = nil) -> [String: Any] {
    var object: [String: Any] = ["repo_root": root, "branch": branch]
    if let origin { object["remote_origin"] = origin }
    if let diff { object["unified_diff"] = diff }
    if let removed { object["removed"] = removed }
    return object
}

func changesFrame(_ repositories: [[String: Any]]) -> RealtimeEvent {
    let data = try! JSONSerialization.data(withJSONObject: ["type": "changes", "repositories": repositories])
    return .frame(.text(String(decoding: data, as: UTF8.self)))
}

let sampleDiff = """
diff --git a/provisionerd/runner.go b/provisionerd/runner.go
index 1111111..2222222 100644
--- a/provisionerd/runner.go
+++ b/provisionerd/runner.go
@@ -10,3 +10,4 @@ func run()
 a := 1
-b := 2
+b := 3
+c := 4
 d := 5
"""

let noNewlineDiff = """
diff --git a/n.txt b/n.txt
--- a/n.txt
+++ b/n.txt
@@ -1 +1 @@
-old
\\ No newline at end of file
+new
\\ No newline at end of file
"""

let binaryDiff = """
diff --git a/img.png b/img.png
index 1111111..2222222 100644
Binary files a/img.png and b/img.png differ

"""

let renameDiff = """
diff --git a/a.go b/b.go
similarity index 100%
rename from a.go
rename to b.go
diff --git a/x.go b/y.go
similarity index 90%
rename from x.go
rename to y.go
--- a/x.go
+++ b/y.go
@@ -1,2 +1,2 @@
-a
+b
 c

"""

/// Diffs whose counts are easy to get wrong, by repo root.
let edgeDiffs: [String: String] = [
    "/crlf": sampleDiff.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n",
    "/no-newline": noNewlineDiff,
    "/binary": binaryDiff,
    "/rename": renameDiff,
]

/// A git watcher whose socket the test drives.
@MainActor
final class WatcherHarness {
    let watcher: GitWatcher
    let sent = SentBox()
    private let outbox = OutboxBox()
    private let events = EventQueue()
    private var sentCount = 0
    private var task: Task<Void, Never>?

    init() {
        let box = outbox
        let events = events
        watcher = GitWatcher(service: GitWatchService { outbox in
            box.set(outbox)
            return AsyncStream { await events.next() }
        })
        let watcher = watcher
        task = Task { await watcher.run() }
    }

    /// An `.open` installs the sender, as the socket connector does.
    /// Returns once the watcher has handled the event and asks for the next.
    func send(_ event: RealtimeEvent) async {
        await events.waitForRequests(sentCount + 1)
        if event == .open {
            let sent = sent
            outbox.get()?.install { if case .text(let text) = $0 { sent.append(text) } }
        }
        sentCount += 1
        await events.push(event)
        await events.waitForRequests(sentCount + 1)
    }

    func finish() async {
        outbox.get()?.install(nil)
        await events.push(nil)
        await task?.value
    }
}

/// Socket events handed out one at a time. The watcher handles an event
/// before it asks for the next, so a request marks the previous one done.
private actor EventQueue {
    private var pending: [RealtimeEvent?] = []
    private var waiter: CheckedContinuation<RealtimeEvent?, Never>?
    private var requests = 0

    func next() async -> RealtimeEvent? {
        requests += 1
        if !pending.isEmpty { return pending.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    func push(_ event: RealtimeEvent?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: event)
        } else {
            pending.append(event)
        }
    }

    func waitForRequests(_ count: Int) async {
        for _ in 0..<5_000 where requests < count {
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
}

final class OutboxBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: SocketOutbox?
    func get() -> SocketOutbox? { lock.withLock { value } }
    func set(_ next: SocketOutbox) { lock.withLock { value = next } }
}

final class SentBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var all: [String] { lock.withLock { values } }
    func append(_ value: String) { lock.withLock { values.append(value) } }
}

@MainActor
final class FakeComposer: PanelComposer {
    var panelDraftText = ""
    var comments: [DiffLineComment] = []
    var focusCount = 0
    var pendingLineCommentCount: Int { comments.count }
    func panelInsertText(_ text: String) { panelDraftText += text }
    func addLineComment(_ comment: DiffLineComment) { comments.append(comment) }
    func focusComposer() { focusCount += 1 }
}
