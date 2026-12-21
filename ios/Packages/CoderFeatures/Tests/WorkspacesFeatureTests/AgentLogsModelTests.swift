import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Startup logs")
struct AgentLogsModelTests {
    static let script = "src-script", dotfiles = "src-dotfiles", codeServer = "src-code-server", silent = "src-silent"

    /// The captured agent with four sources, `failing` naming the scripts that failed.
    static func agent(failing: Set<String> = [], lifecycle: WorkspaceAgentLifecycle = .ready, running: Set<String> = []) throws -> WorkspaceAgent {
        var agent = try #require(workspaceAgents(try Fixture.workspace()).first)
        agent.name = "main"
        agent.lifecycleState = lifecycle
        let sources = [(script, "Startup Script"), (codeServer, "code-server"), (dotfiles, "Install dotfiles"), (silent, "Personalize")]
        agent.logSources = try sources.map { id, name in
            try decodeJSON(WorkspaceAgentLogSource.self, [
                "workspace_agent_id": agent.id, "id": id, "created_at": "2026-01-01T10:00:00Z", "display_name": name, "icon": "",
            ])
        }
        agent.scripts = try sources.map { id, name in
            var script: [String: Any] = [
                "id": "script-\(id)", "log_source_id": id, "log_path": "", "script": "", "cron": "",
                "run_on_start": true, "run_on_stop": false, "start_blocks_login": false, "timeout": 0,
                "display_name": name, "resource_address": "",
            ]
            if failing.contains(id) {
                script["exit_code"] = 1
                script["status"] = "exit_failure"
            } else if !running.contains(id) {
                script["exit_code"] = 0
                script["status"] = "ok"
            }
            return try decodeJSON(WorkspaceAgentScript.self, script)
        }
        return agent
    }

    nonisolated static func line(_ id: Int64, _ source: String, _ output: String, second: Int? = nil) -> [String: Any] {
        ["id": id, "created_at": String(format: "2026-01-01T12:00:%02dZ", second ?? Int(id)), "output": output, "level": "info", "source_id": source]
    }

    nonisolated static func frame(_ lines: [[String: Any]]) throws -> RealtimeEvent {
        .frame(.text(String(decoding: try JSONSerialization.data(withJSONObject: lines), as: UTF8.self)))
    }

    struct Streaming {
        let logs: AgentLogsModel
        let socket: AsyncStream<RealtimeEvent>.Continuation
        let after: @Sendable () async -> Int64
        let calls: CallLog
    }

    func streaming() async -> Streaming {
        let stream = AsyncStream<RealtimeEvent>.makeStream()
        let calls = CallLog()
        let afterBox = AgentAfterBox()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in throw URLError(.badURL) })
        service.watchAgentLogs = { agentID, after in
            afterBox.set(after)
            Task { calls.append("watch \(agentID) after \(await after())") }
            return stream.stream
        }
        let logs = AgentLogsModel(agentID: "agent-1", service: service)
        logs.start()
        await until { calls.calls.count == 1 }
        return Streaming(logs: logs, socket: stream.continuation, after: afterBox.get()!, calls: calls)
    }

    func model(_ lines: [[String: Any]]) throws -> AgentLogsModel {
        let logs = AgentLogsModel(agentID: "agent-1", service: WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in throw URLError(.badURL) }))
        logs.append(try decodeJSON([WorkspaceAgentLog].self, lines))
        return logs
    }

    @Test("The stream reads from the start, orders lines by time without repeats, and resumes after the last line")
    func stream() async throws {
        let s = await streaming()
        #expect(s.calls.calls == ["watch agent-1 after 0"])
        #expect(s.logs.isLoading)
        s.socket.yield(.open)
        s.socket.yield(try Self.frame([Self.line(2, Self.script, "b"), Self.line(1, Self.script, "a")]))
        // A reconnect replays a line and adds one that ran earlier.
        s.socket.yield(try Self.frame([Self.line(2, Self.script, "b"), Self.line(5, Self.dotfiles, "c", second: 0)]))
        await until { s.logs.entries.count == 3 }
        #expect(s.logs.entries.map(\.id) == [5, 1, 2])
        #expect(!s.logs.isLoading)
        #expect(await s.after() == 5)
    }

    @Test("A stream that ends shows the failure, and Retry watches again after the last line")
    func retry() async throws {
        let s = await streaming()
        s.socket.yield(try Self.frame([Self.line(3, Self.script, "a")]))
        await until { s.logs.entries.count == 1 }
        s.socket.finish()
        await until { s.logs.failed }
        s.logs.retry()
        #expect(!s.logs.failed)
        await until { s.calls.calls.count == 2 }
        #expect(s.calls.calls.last == "watch agent-1 after 3")
    }

    @Test("A watch that fails before any line does not say the agent has no logs; an open watch with none does")
    func failedBeforeAnyLine() async throws {
        let failing = await streaming()
        failing.socket.finish()
        await until { failing.logs.failed }
        #expect(!failing.logs.hasNoLogs)
        let open = await streaming()
        #expect(!open.logs.hasNoLogs)
        open.socket.yield(.open)
        await until { !open.logs.isLoading }
        #expect(open.logs.hasNoLogs)
    }

    @Test("Tabs list the sources with output, failed first, then the startup script, then by name")
    func tabs() throws {
        let logs = try model([
            Self.line(1, Self.codeServer, "x"), Self.line(2, Self.script, "y"),
            Self.line(3, Self.dotfiles, "z"), Self.line(4, Self.silent, ""),
        ])
        let ready = try Self.agent()
        #expect(logs.tabs(ready).map(\.title) == ["All logs", "Startup Script", "code-server", "Install dotfiles"])
        #expect(logs.selectedTab(ready).id == "all")

        let failing = try Self.agent(failing: [Self.dotfiles])
        #expect(logs.tabs(failing).map(\.title) == ["All logs", "Install dotfiles", "Startup Script", "code-server"])
        #expect(logs.selectedTab(failing).id == Self.dotfiles)
        logs.chosenTab = Self.codeServer
        #expect(logs.selectedTab(failing).id == Self.codeServer)
    }

    @Test("Search keeps the selected tab's lines whose text contains it, in any case and without ANSI codes")
    func search() throws {
        let logs = try model([
            Self.line(1, Self.script, "+ make gen"),
            Self.line(2, Self.codeServer, "\u{1B}[33mHTTP\u{1B}[0m server listening"),
            Self.line(3, Self.script, "go run ./scripts/dbgen"),
            Self.line(4, Self.codeServer, "Installing code-server"),
        ])
        let agent = try Self.agent()
        logs.search = "SERVER"
        #expect(logs.lines(agent).map(\.id) == [2, 4])
        // Two lines from one source in a row: only the first shows it.
        #expect(logs.lines(agent).map(\.marker?.displayName) == ["code-server", nil])
        logs.search = "33m"
        #expect(logs.lines(agent).isEmpty)
        logs.search = "GEN"
        logs.chosenTab = Self.script
        #expect(logs.lines(agent).map(\.id) == [1, 3])
        #expect(logs.lines(agent).allSatisfy { $0.marker == nil })
    }

    @Test("Copy and Share hand over the shown lines as drawn, named after the agent and tab")
    func export() throws {
        let logs = try model([
            Self.line(1, Self.script, "Downloading 10%\rDownloading 100%"),
            Self.line(2, Self.script, "\u{1B}[1mdone\u{1B}[0m"),
        ])
        #expect(AgentLogsModel.text(logs.lines(try Self.agent())) == "Downloading 100%\ndone")
        let tabs = logs.tabs(try Self.agent())
        #expect(AgentLogsModel.fileName(agentName: "main", tab: tabs[0]) == "main-all-logs.txt")
        #expect(AgentLogsModel.fileName(agentName: "main", tab: tabs[1]) == "main-startup-script.txt")
        let symbols = AgentLogTab(id: "src-9", title: "★★", isFailed: false, isStartupScript: false)
        #expect(AgentLogsModel.fileName(agentName: "main", tab: symbols) == "main-src-9.txt")
    }

    @Test("The row counts the scripts still running while the agent starts and warns when starting failed")
    func badge() throws {
        #expect(AgentLogsBadge(try Self.agent()) == .none)
        #expect(AgentLogsBadge(try Self.agent(lifecycle: .starting, running: [Self.script, Self.codeServer])) == .running(2))
        #expect(AgentLogsBadge(try Self.agent(lifecycle: .starting)) == .none)
        #expect(AgentLogsBadge(try Self.agent(failing: [Self.dotfiles])) == .warning)
        #expect(AgentLogsBadge(try Self.agent(lifecycle: .startTimeout)) == .warning)
    }

    @Test("A source keeps the web's dot color", arguments: [("Install dotfiles", 9), ("code-server", 5), ("Personalize", 4), ("a very long display name that overflows int32 hashing for sure ok", 6)])
    func color(name: String, index: Int) {
        #expect(AgentLogSourceMarker(displayName: name).colorIndex == index)
    }
}

final class AgentAfterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (@Sendable () async -> Int64)?

    func set(_ newValue: @escaping @Sendable () async -> Int64) { lock.withLock { value = newValue } }
    func get() -> (@Sendable () async -> Int64)? { lock.withLock { value } }
}
