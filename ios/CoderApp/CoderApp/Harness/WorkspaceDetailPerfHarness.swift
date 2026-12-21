#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI
import WorkspacesFeature

/// `Debug-WorkspaceDetailPerf`: one workspace's detail screen while the
/// harness drives its watch socket through a stopped workspace, a running
/// one whose startup script failed so its timings never arrive, a start
/// build whose log replays 5000 lines at once and then streams 100 lines a
/// second, and that build finishing. Each second it prints the main
/// thread's frames and busy time (`Probe ws ...`) and the probed spans,
/// counts and requests (`StreamSpans ...`, `req.<endpoint>`).
///
/// Phases: `load`, `stopped`, `running`, `burst`, `stream`, `buildIdle`,
/// `done`.
@MainActor
enum WorkspaceDetailPerfHarness {
    nonisolated static let name = "coder-dev-jordan"
    nonisolated static let stages = ["Setting up", "Parsing template parameters", "Detecting persistent resources", "Planning infrastructure", "Starting workspace"]

    /// Hands each socket connection's continuation to the phase script.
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

        func send(_ texts: [String]) {
            lock.withLock {
                if let continuation {
                    for text in texts { continuation.yield(.frame(.text(text))) }
                } else {
                    pending += texts
                }
            }
        }
    }

    /// The workspace the fetch returns and the build's full log.
    final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var workspaceValue: Workspace
        private var logsValue: [ProvisionerJobLog] = []

        init(_ workspace: Workspace) { workspaceValue = workspace }

        var workspace: Workspace {
            get { lock.withLock { workspaceValue } }
            set { lock.withLock { workspaceValue = newValue } }
        }

        var logs: [ProvisionerJobLog] {
            get { lock.withLock { logsValue } }
            set { lock.withLock { logsValue = newValue } }
        }
    }

    enum State {
        case stopped
        /// Running; the startup scripts failed, so the timings never list them.
        case startError
        case building
        case built
    }

    nonisolated static func buildID(_ n: Int) -> String { "6f1c2a0e-0000-4000-8000-0000000009b\(n)" }

    nonisolated static func workspace(_ base: Workspace, _ state: State, now: Date) -> Workspace {
        var workspace = base
        var build = workspace.latestBuild
        let script = WorkspacesHarnessScripts.runOnStart
        switch state {
        case .stopped:
            build.id = buildID(1)
            build.buildNumber = 1
            build.transition = .stop
            build.status = .stopped
            build.job.status = .succeeded
            build.job.startedAt = Timestamp(date: now.addingTimeInterval(-3700))
            build.job.completedAt = Timestamp(date: now.addingTimeInterval(-3600))
            build.deadline = nil
        case .startError:
            build.id = buildID(2)
            build.buildNumber = 2
            build.transition = .start
            build.status = .running
            build.job.status = .succeeded
            build.job.startedAt = Timestamp(date: now.addingTimeInterval(-120))
            build.job.completedAt = Timestamp(date: now.addingTimeInterval(-60))
            build.deadline = Timestamp(date: now.addingTimeInterval(2 * 3600))
        case .building:
            build.id = buildID(3)
            build.buildNumber = 3
            build.transition = .start
            build.status = .starting
            build.job.status = .running
            build.job.startedAt = Timestamp(date: now)
            build.job.completedAt = nil
            build.deadline = nil
        case .built:
            build.id = buildID(3)
            build.buildNumber = 3
            build.transition = .start
            build.status = .running
            build.job.status = .succeeded
            build.job.completedAt = Timestamp(date: now)
            build.deadline = Timestamp(date: now.addingTimeInterval(8 * 3600))
        }
        build.resources = build.resources.map { resource in
            var resource = resource
            if state == .stopped {
                resource.agents = nil
            } else {
                resource.agents = resource.agents?.map { agent in
                    var agent = agent
                    agent.status = state == .building ? .connecting : .connected
                    agent.lifecycleState = switch state {
                    case .building: .created
                    case .startError: .startError
                    default: .ready
                    }
                    agent.scripts = script
                    return agent
                }
            }
            return resource
        }
        workspace.latestBuild = build
        return workspace
    }

    nonisolated static func watchFrame(_ workspace: Workspace) -> String {
        let data = String(decoding: try! WireJSON.encoder.encode(workspace), as: UTF8.self)
        return "{\"type\":\"data\",\"data\":\(data)}"
    }

    /// Terraform-like lines spread over the stages, 20 a second.
    nonisolated static func logs(_ range: Range<Int>, start: Date, template: ProvisionerJobLog) -> [ProvisionerJobLog] {
        range.map { n in
            var line = template
            line.id = Int64(n + 1)
            line.createdAt = Timestamp(date: start.addingTimeInterval(Double(n) / 20))
            line.stage = stages[min(n / 1250, stages.count - 1)]
            line.logLevel = n % 97 == 0 ? .warn : .info
            line.output = "docker_container.workspace[0]: Still creating... [\(n / 20)s elapsed] module.code-server.coder_script.code_server[\(n % 7)]"
            return line
        }
    }

    nonisolated static func frames(_ lines: [ProvisionerJobLog]) -> [String] {
        lines.map { String(decoding: try! WireJSON.encoder.encode($0), as: UTF8.self) }
    }
}

/// Two `run_on_start` scripts, for the timings refetch.
enum WorkspacesHarnessScripts {
    nonisolated static let runOnStart: [WorkspaceAgentScript] = (1...2).map { n in
        let object: [String: Any] = [
            "id": "6f1c2a0e-0000-4000-8000-0000000009c\(n)",
            "log_source_id": "6f1c2a0e-0000-4000-8000-0000000009d\(n)",
            "log_path": "",
            "script": "./startup\(n).sh",
            "cron": "",
            "run_on_start": true,
            "run_on_stop": false,
            "start_blocks_login": false,
            "timeout": 0,
            "display_name": "Startup \(n)",
            "resource_address": "",
        ]
        return try! WireJSON.decoder.decode(WorkspaceAgentScript.self, from: JSONSerialization.data(withJSONObject: object))
    }
}

struct HarnessWorkspaceDetailPerf: View {
    @State private var actions: WorkspaceActionsModel
    @State private var path: [String] = []
    private let service: WorkspacesService
    private let server: WorkspaceDetailPerfHarness.Server
    private let watch: WorkspaceDetailPerfHarness.Socket
    private let buildLogs: WorkspaceDetailPerfHarness.Socket
    private let base: Workspace

    init() {
        var service = WorkspacesHarness.service(now: .now)
        let base = AgentsHarness.decode(
            Workspace.self,
            WorkspacesHarness.sampleWorkspaces(now: .now).first { $0["name"] as? String == WorkspaceDetailPerfHarness.name }!
        )
        let server = WorkspaceDetailPerfHarness.Server(WorkspaceDetailPerfHarness.workspace(base, .stopped, now: .now))
        let watch = WorkspaceDetailPerfHarness.Socket()
        let buildLogs = WorkspaceDetailPerfHarness.Socket()
        let ports = service.listeningPorts
        let template = service.template
        let permissions = service.permissions
        let chats = service.chatsByWorkspace
        let chat = service.chat
        service.workspace = { _, _ in
            StreamPerfSpans.count("req.workspace")
            return server.workspace
        }
        service.watchWorkspace = { _ in
            StreamPerfSpans.count("req.watchWorkspace")
            return watch.connect()
        }
        service.watchBuildLogs = { _, _ in
            StreamPerfSpans.count("req.watchBuildLogs")
            return buildLogs.connect()
        }
        service.buildLogs = { _ in
            StreamPerfSpans.count("req.buildLogs")
            return server.logs
        }
        service.timings = { _ in
            StreamPerfSpans.count("req.timings")
            return WorkspaceBuildTimings()
        }
        service.listeningPorts = {
            StreamPerfSpans.count("req.ports")
            return try await ports($0)
        }
        service.template = {
            StreamPerfSpans.count("req.template")
            return try await template($0)
        }
        service.permissions = {
            StreamPerfSpans.count("req.permissions")
            return try await permissions($0)
        }
        service.chatsByWorkspace = {
            StreamPerfSpans.count("req.chatsByWorkspace")
            return try await chats($0)
        }
        service.chat = {
            StreamPerfSpans.count("req.chat")
            return try await chat($0)
        }
        service.regions = {
            StreamPerfSpans.count("req.regions")
            return RegionsResponse(regions: [])
        }
        let cache = QueryCache()
        _actions = State(initialValue: WorkspaceActionsModel(
            cache: cache,
            service: service,
            deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false,
            currentUserID: AgentsHarness.userID,
            terminalService: PanelHarness.sampleTerminal
        ))
        self.service = service
        self.server = server
        self.watch = watch
        self.buildLogs = buildLogs
        self.base = base
    }

    var body: some View {
        TabView(selection: .constant(1)) {
            Tab("Agents", image: "coder.agents", value: 0) { Color.clear }
            Tab("Workspaces", systemImage: "display", value: 1) {
                NavigationStack(path: $path) {
                    Color.clear
                        .navigationDestination(for: String.self) { name in
                            HarnessWorkspaceDetail(name: name, actions: actions, service: service)
                        }
                }
                .workspaceActionsPresentations(actions)
            }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) { Color.clear }
        }
        .task { await run() }
    }

    // MARK: The phase script

    @State private var phase = "load"
    @State private var second = 0
    @State private var windowStart = CACurrentMediaTime()

    private func run() async {
        let start = Date.now.addingTimeInterval(-300)
        let template = AgentsHarness.decode(ProvisionerJobLog.self, [
            "id": 1, "created_at": AgentsHarness.stamp(start), "log_source": "provisioner",
            "log_level": "info", "stage": "", "output": "",
        ])
        let (burst, stream) = await Task.detached {
            let burst = WorkspaceDetailPerfHarness.logs(0..<5000, start: start, template: template)
            let stream = WorkspaceDetailPerfHarness.logs(5000..<6000, start: start, template: template)
            return (burst, stream)
        }.value
        let (burstFrames, streamFrames) = await Task.detached {
            (WorkspaceDetailPerfHarness.frames(burst), WorkspaceDetailPerfHarness.frames(stream))
        }.value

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

        try? await Task.sleep(for: .seconds(0.5))
        path = [WorkspaceDetailPerfHarness.name]
        try? await Task.sleep(for: .seconds(2.5))

        phase = "stopped"
        try? await Task.sleep(for: .seconds(8))

        if stopAfter == phase { return await finish() }
        phase = "running"
        push(.startError)
        try? await Task.sleep(for: .seconds(8))

        if stopAfter == phase { return await finish() }
        phase = "burst"
        newWindow()
        server.logs = burst
        push(.building)
        buildLogs.send(burstFrames)
        try? await Task.sleep(for: .seconds(4))

        phase = "stream"
        for tick in 0..<100 {
            let lines = Array(streamFrames[(tick * 10)..<(tick * 10 + 10)])
            server.logs = burst + stream[0..<(tick * 10 + 10)]
            buildLogs.send(lines)
            try? await Task.sleep(for: .milliseconds(100))
        }

        phase = "buildIdle"
        try? await Task.sleep(for: .seconds(6))

        if stopAfter == phase { return await finish() }
        phase = "done"
        newWindow()
        push(.built)
        try? await Task.sleep(for: .seconds(6))

        await finish()
    }

    private func push(_ state: WorkspaceDetailPerfHarness.State) {
        let next = WorkspaceDetailPerfHarness.workspace(base, state, now: .now)
        server.workspace = next
        watch.send([WorkspaceDetailPerfHarness.watchFrame(next)])
    }

    /// `-CoderWorkspacePerfStopAfter <phase>` ends the run after that phase.
    private var stopAfter: String? { UserDefaults.standard.string(forKey: "CoderWorkspacePerfStopAfter") }

    private func finish() async {
        phase = "end"
        try? await Task.sleep(for: .seconds(1.1))
        print("Probe done")
    }

    /// Ends the current window and starts the next, so an action taken
    /// right after it is the window's first event.
    private func newWindow() {
        second += 1
        TranscriptPerfProbe.shared.end("ws t=\(second) phase=\(phase)")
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
}
#endif
