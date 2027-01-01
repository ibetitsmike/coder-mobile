#if DEBUG
import AgentsFeature
import CoderAPI
import CoderModels
import CoderRealtime
import ConversationFeature
import DesignKit
import Foundation
import ProjectsFeature
import QueryCache
import SwiftUI
import UsageKit
import WorkspacesFeature

/// `Debug-ListPerf`: the regular shell's Agents list over a deep chat
/// history, served through the real `APIClient` by an in-process transport,
/// with one shared `QueryCache` as in a signed-in session. The chat watch
/// sends `status_change` events at a steady rate. Each second it prints the
/// main thread's frames and busy time (`Probe list ...`), the time in each
/// probed span and the counts (`StreamSpans ...`) and the requests by
/// endpoint (`ListRequests ...`).
///
/// Phases: `load` (first page, then more pages up to `-CoderListPerfPages`),
/// `idle`, `watch` (an event every `-CoderListPerfEventMs`), `refresh` (pull
/// to refresh) and `foreground` (the app returns from the background).
/// `-CoderListPerfChats` (default 300), `-CoderListPerfRunning` (default 8),
/// `-CoderListPerfLatency` (ms, default 80), `-CoderListPerfWatchSeconds`
/// (default 60) and `-CoderListPerfDetail projects|workspace` (default
/// projects) shape the run.
@MainActor
enum ListPerfHarness {
    static let username = "jordan"

    struct Settings {
        var chats = Self.number("CoderListPerfChats") ?? 300
        var running = Self.number("CoderListPerfRunning") ?? 8
        var pages = Self.number("CoderListPerfPages") ?? 4
        var latencyMs = Self.number("CoderListPerfLatency") ?? 80
        var eventMs = Self.number("CoderListPerfEventMs") ?? 2000
        var watchSeconds = Self.number("CoderListPerfWatchSeconds") ?? 60
        var detail = UserDefaults.standard.string(forKey: "CoderListPerfDetail") ?? "projects"

        private static func number(_ key: String) -> Int? {
            UserDefaults.standard.string(forKey: key).flatMap { Int($0) }
        }
    }

    /// The server side: the chats with their current statuses, the other
    /// endpoints' bodies, and the requests seen since the last drain.
    final class Server: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var chats: [[String: Any]]
        private var requests: [String: Int] = [:]
        private var bytes = 0
        private let latency: Duration
        private let fixed: [String: Data]
        private let workspaces: Data

        @MainActor init(chats: [[String: Any]], latencyMs: Int, now: Date) {
            self.chats = chats
            latency = .milliseconds(latencyMs)
            let organization: [String: Any] = [
                "id": AgentsHarness.organizationID, "name": "coder", "display_name": "Coder", "icon": "", "description": "",
                "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now), "is_default": true,
                "default_org_member_roles": [],
            ]
            let models: [String: Any] = [
                "models": [[
                    "id": AgentsHarness.sonnetID, "organization_id": AgentsHarness.organizationID,
                    "ai_provider_id": AgentsHarness.organizationID, "model": "claude-sonnet", "display_name": "Sonnet",
                    "enabled": true, "is_default": true, "context_limit": 200_000, "compression_threshold": 75,
                    "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
                ]],
                "providers": [], "unsupported_providers": [],
            ]
            let projects: [[String: Any]] = zip(AgentsHarness.projectIDs, ["Platform API", "Dashboard", "Reliability"]).map { id, name in
                [
                    "id": id, "organization_id": AgentsHarness.organizationID, "owner_id": AgentsHarness.userID, "name": name,
                    "description": "", "icon": "", "limit_templates": false, "templates": [], "hidden_template_count": 0,
                    "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
                    "permissions": ["update": true, "delete": true, "share": true],
                ]
            }
            let spend: [String: Any] = [
                "user_id": AgentsHarness.userID, "effective_group_id": "4b1d2c0e-0000-4000-8000-0000000000a1",
                "effective_budget": ["spend_limit_micros": 50_000_000, "limit_source": "group"],
                "period_start": "2026-11-01T00:00:00Z", "period_end": "2026-12-01T00:00:00Z",
                "current_spend_micros": 18_000_000,
            ]
            let entitlements: [String: Any] = [
                "features": ["aibridge": ["entitlement": "entitled", "enabled": true]], "has_license": true,
            ]
            func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
            fixed = [
                "organizations": json([organization]),
                "models": json(models),
                "projects": json(projects),
                "spend": json(spend),
                "entitlements": json(entitlements),
                "quota": json(["credits_consumed": 120, "budget": 500]),
                "byWorkspace": json([String: String]()),
            ]
            let sample = WorkspacesHarness.sampleWorkspaces(now: now)
            let many: [[String: Any]] = (0..<40).map { index in
                var workspace = sample[index % sample.count]
                workspace["id"] = String(format: "7a1c2a0e-0000-4000-8000-%012d", index)
                workspace["name"] = "\(workspace["name"] as? String ?? "ws")-\(index)"
                return workspace
            }
            workspaces = json(["workspaces": many, "count": many.count])
        }

        @MainActor func setStatus(_ index: Int, _ status: String, now: Date) -> [String: Any] {
            let stamp = AgentsHarness.stamp(now)
            return lock.withLock {
                chats[index]["status"] = status
                chats[index]["updated_at"] = stamp
                return chats[index]
            }
        }

        func drain() -> (requests: [String: Int], kilobytes: Int) {
            lock.withLock {
                defer { requests = [:]; bytes = 0 }
                return (requests, bytes / 1024)
            }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            try await Task.sleep(for: latency)
            let url = request.url!
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
            let path = url.path
            let (name, body): (String, Data?) = lock.withLock {
                switch path {
                case "/api/v2/chats":
                    let offset = Int(query["offset"] ?? "") ?? 0
                    let limit = Int(query["limit"] ?? "") ?? 50
                    let page = Array(chats.dropFirst(offset).prefix(limit))
                    return (query["offset"] == nil ? "chats.search" : "chats", try! JSONSerialization.data(withJSONObject: page))
                case "/api/experimental/chats/projects": return ("projects", fixed["projects"])
                case "/api/v2/organizations": return ("organizations", fixed["organizations"])
                case "/api/v2/workspaces": return ("workspaces limit=\(query["limit"] ?? "-")", workspaces)
                case "/api/v2/users/me/ai/spend": return ("spend", fixed["spend"])
                case "/api/v2/entitlements": return ("entitlements", fixed["entitlements"])
                case "/api/v2/chats/by-workspace": return ("byWorkspace", fixed["byWorkspace"])
                default:
                    if path.hasSuffix("/chats/models") { return ("models", fixed["models"]) }
                    if path.hasSuffix("/workspace-quota") { return ("quota", fixed["quota"]) }
                    return ("unknown \(path)", nil)
                }
            }
            lock.withLock {
                requests[name, default: 0] += 1
                bytes += body?.count ?? 0
            }
            let status = body == nil ? 404 : 200
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (body ?? Data(#"{"message":"not found"}"#.utf8), response)
        }
    }

    struct Token: CredentialProvider {
        func accessToken() async throws -> String { "harness" }
        func refreshedToken(after failedToken: String) async throws -> String { "harness" }
    }

    /// Hands each watch connection's continuation to the phase script.
    final class Watch: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: AsyncStream<RealtimeEvent>.Continuation?

        func connect() -> AsyncStream<RealtimeEvent> {
            AsyncStream { continuation in
                lock.withLock {
                    self.continuation?.finish()
                    self.continuation = continuation
                }
                continuation.yield(.open)
            }
        }

        func send(_ object: [String: Any]) {
            let text = String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
            _ = lock.withLock { continuation?.yield(.frame(.text(text))) }
        }
    }

    /// Recent chats first: the running ones and a few with unread replies
    /// near the top, then a long tail spread over a month, some in
    /// projects and some with pull requests.
    static func chatObjects(count: Int, running: Int, now: Date) -> [[String: Any]] {
        (0..<count).map { index in
            let n = 1_000 + index
            let ago = index < 20 ? Double(index) * 300 : Double(index) * 9_000
            var extra: [String: Any] = [:]
            if index % 9 == 0 { extra["project_id"] = AgentsHarness.projectIDs[index % 3] }
            if index % 7 == 3 {
                extra["diff_statuses"] = [AgentsHarness.pullRequest(state: index % 2 == 0 ? "open" : "merged", additions: index, deletions: 3, now: now)]
            }
            if index % 11 == 5 { extra["has_unread"] = true }
            if index < 3 { extra["pin_order"] = index + 1 }
            if index % 13 == 6 { extra["last_turn_summary"] = "Opened a pull request with tests" }
            let status = index < running ? "running" : (index % 17 == 8 ? "error" : "waiting")
            return AgentsHarness.chatObject(n, "Chat \(n): tune the provisioner queue", status: status, ago: ago, now: now, extra: extra)
        }
    }
}

/// Times a burst of build log lines through the tool card's log store
/// (`-CoderBuildLogBurst` in `Debug-WorkspaceBuildLogs`).
@MainActor
enum ListPerfProbe {
    static func measureBurst(lines: Int, template: ProvisionerJobLog, yield: @Sendable (ProvisionerJobLog) -> Void) async {
        try? await Task.sleep(for: .seconds(2))
        StreamPerfSpans.isActive = true
        _ = StreamPerfSpans.drain()
        TranscriptPerfProbe.shared.begin()
        for index in 0..<lines {
            var line = template
            line.id = Int64(100_000 + index)
            line.output = "Step \(index): pulling layer sha256:\(String(repeating: "a", count: 40)) done"
            yield(line)
        }
        try? await Task.sleep(for: .seconds(4))
        TranscriptPerfProbe.shared.end("buildLogBurst lines=\(lines)")
        let totals = StreamPerfSpans.drain().sorted { $0.key < $1.key }
        print("StreamSpans burst " + totals.map { name, total in
            "\(name)=" + String(format: "%.1f/%d/%.1f", total.mainMs, total.mainCount, total.mainMaxMs)
        }.joined(separator: " "))
        StreamPerfSpans.isActive = false
        print("Probe done")
    }
}

struct HarnessListPerf: View {
    private let settings = ListPerfHarness.Settings()
    @State private var cache: QueryCache
    @State private var agents: AgentsListModel
    @State private var chatActions: ChatActionsModel
    @State private var projects: ProjectsListModel
    @State private var usage: UsageIndicatorModel
    @State private var workspaceActions: WorkspaceActionsModel
    @State private var selection: SignedInShell.TabID = .agents
    private let workspacesService: WorkspacesService
    private let server: ListPerfHarness.Server
    private let watch = ListPerfHarness.Watch()

    init() {
        let settings = ListPerfHarness.Settings()
        let now = Date()
        let cache = QueryCache()
        let server = ListPerfHarness.Server(
            chats: ListPerfHarness.chatObjects(count: settings.chats, running: settings.running, now: now),
            latencyMs: settings.latencyMs, now: now
        )
        self.server = server
        let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: ListPerfHarness.Token(), transport: server)
        var service = AgentsListService.live(client: client)
        service.watch = { [watch] in watch.connect() }
        let agents = AgentsListModel(cache: cache, service: service, currentUserID: AgentsHarness.userID)
        _cache = State(initialValue: cache)
        _agents = State(initialValue: agents)
        _chatActions = State(initialValue: AgentsHarness.actions(cache: cache))
        _projects = State(initialValue: ProjectsListModel(
            cache: cache, service: .live(client: client), currentUserID: AgentsHarness.userID, knownChats: { agents.chats ?? [] }
        ))
        _usage = State(initialValue: UsageIndicatorModel(cache: cache, service: .live(client: client)))
        let workspacesService = WorkspacesHarness.service(now: now)
        self.workspacesService = workspacesService
        _workspaceActions = State(initialValue: WorkspaceActionsModel(
            cache: cache, service: workspacesService, deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false, currentUserID: AgentsHarness.userID, terminalService: PanelHarness.sampleTerminal
        ))
    }

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        // As the shell: compact width has no usage ring and no detail pane.
        if sizeClass == .compact {
            NavigationStack { agentsList }
                .chatActionsPresentations(chatActions)
                .task { await run() }
        } else {
            regular
        }
    }

    private var agentsList: some View {
        AgentsListView(
            model: agents, actions: chatActions,
            onNewChat: {}, onOpenChat: { _ in }
        )
    }

    private var regular: some View {
        RegularShellFrame(
            tabs: BottomBarTab.allCases, selection: BottomBarTab.allCases.first { $0.id == selection },
            needsYou: HarnessWideList.needsYou, onSelect: { selection = $0.id }
        ) {
            AccountButton(drawsGlass: true)
                .task { await usage.observe(username: ListPerfHarness.username) }
            UsageIndicatorButton(model: usage)
        } trailing: {
            TopBarButton(systemImage: "square.and.pencil", label: "New chat") {}
        } content: {
            TwoPane {
                NavigationStack { agentsList }
            } detail: {
                NavigationStack {
                    if settings.detail == "workspace" {
                        HarnessWorkspaceDetail(name: "coder-dev-jordan", actions: workspaceActions, service: workspacesService)
                    } else {
                        ProjectsListView(model: projects, selectedProjectID: nil) { _ in }
                    }
                }
            }
        }
        .chatActionsPresentations(chatActions)
        .task { await run() }
        .task { await HarnessWideList.scroll() }
    }

    // MARK: The phase script

    @State private var phase = "load"
    @State private var second = 0

    private func run() async {
        StreamPerfSpans.isActive = true
        _ = StreamPerfSpans.drain()
        _ = server.drain()
        TranscriptPerfProbe.shared.begin()
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                endWindow()
                TranscriptPerfProbe.shared.begin()
            }
        }
        defer { ticker.cancel() }

        await waitUntil { agents.chats != nil && agents.listState.fetchStatus == .idle }
        while (cache.data(agents.listKey, as: ChatPages.self)?.pages.count ?? 0) < settings.pages, agents.listState.hasNextPage {
            agents.loadMore()
            await waitUntil { agents.listState.fetchStatus == .idle }
        }
        try? await Task.sleep(for: .seconds(2))
        phase = "idle"
        try? await Task.sleep(for: .seconds(10))

        phase = "watch"
        let pool = Array(0..<min(settings.chats, settings.running + 2))
        var turn = 0
        let clock = ContinuousClock()
        let end = clock.now + .seconds(settings.watchSeconds)
        while clock.now < end {
            // One chat finishes its turn, another starts one, so the count
            // of running chats stays the same.
            let index = pool[turn % pool.count]
            let isRunning = turn % 2 == 1
            let chat = server.setStatus(index, isRunning ? "running" : "waiting", now: .now)
            watch.send(["kind": "status_change", "chat": chat])
            turn += 1
            try? await Task.sleep(for: .milliseconds(settings.eventMs))
        }

        phase = "refresh"
        await agents.refresh()
        try? await Task.sleep(for: .seconds(4))

        phase = "foreground"
        agents.enterForeground()
        try? await Task.sleep(for: .seconds(6))

        phase = "end"
        try? await Task.sleep(for: .seconds(1.1))
        print("Probe done")
    }

    private func endWindow() {
        second += 1
        TranscriptPerfProbe.shared.end("list t=\(second) phase=\(phase)")
        let totals = StreamPerfSpans.drain().sorted { $0.key < $1.key }
        let fields = totals.map { name, total in
            var field = "\(name)=" + String(format: "%.1f/%d/%.1f", total.mainMs, total.mainCount, total.mainMaxMs)
            if total.otherCount > 0 { field += String(format: "/off=%.1f/%d", total.otherMs, total.otherCount) }
            return field
        }
        print("StreamSpans t=\(second) phase=\(phase) " + fields.joined(separator: " "))
        let (requests, kilobytes) = server.drain()
        let list = requests.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        print("ListRequests t=\(second) phase=\(phase) kb=\(kilobytes) " + list.joined(separator: " "))
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
#endif
