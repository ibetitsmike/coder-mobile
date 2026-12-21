import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import Observation

/// The requests behind the workspace tool cards' build and agent startup logs.
public struct WorkspaceBuildLogService: Sendable {
    public var workspace: @Sendable (_ workspaceID: String) async throws -> Workspace
    public var build: @Sendable (_ buildID: String) async throws -> WorkspaceBuild
    public var logs: @Sendable (_ buildID: String) async throws -> [ProvisionerJobLog]
    public var watchLogs: @Sendable (_ buildID: String, _ after: @escaping @Sendable () async -> Int64?) -> AsyncStream<RealtimeEvent>
    public var watchAgentLogs: @Sendable (_ agentID: String, _ after: @escaping @Sendable () async -> Int64) -> AsyncStream<RealtimeEvent>

    public init(
        workspace: @escaping @Sendable (String) async throws -> Workspace,
        build: @escaping @Sendable (String) async throws -> WorkspaceBuild,
        logs: @escaping @Sendable (String) async throws -> [ProvisionerJobLog],
        watchLogs: @escaping @Sendable (String, @escaping @Sendable () async -> Int64?) -> AsyncStream<RealtimeEvent>,
        watchAgentLogs: @escaping @Sendable (String, @escaping @Sendable () async -> Int64) -> AsyncStream<RealtimeEvent> = { _, _ in
            AsyncStream { $0.finish() }
        }
    ) {
        self.workspace = workspace
        self.build = build
        self.logs = logs
        self.watchLogs = watchLogs
        self.watchAgentLogs = watchAgentLogs
    }

    public static func live(client: APIClient) -> WorkspaceBuildLogService {
        WorkspaceBuildLogService(
            workspace: { try await client.send(API.getWorkspace(workspaceID: $0)) },
            build: { try await client.send(API.getWorkspaceBuild(buildID: $0)) },
            logs: { try await client.send(API.getWorkspaceBuildLogs(buildID: $0)) },
            watchLogs: { buildID, after in
                ReconnectingSocket(client: client, makeRequest: {
                    API.watchBuildLogsByBuildID(buildID: buildID, after: await after())
                }).events()
            },
            watchAgentLogs: { agentID, after in
                ReconnectingSocket(client: client, makeRequest: {
                    API.watchWorkspaceAgentLogs(agentID: agentID, after: await after())
                }).events()
            }
        )
    }

    /// Every request fails; for screens without a deployment.
    public static let unavailable = WorkspaceBuildLogService(
        workspace: { _ in throw CancellationError() },
        build: { _ in throw CancellationError() },
        logs: { _ in throw CancellationError() },
        watchLogs: { _, _ in AsyncStream { $0.finish() } }
    )
}

/// `WorkspaceBuildLogSection` (`tools/WorkspaceBuildLogSection.tsx`) and
/// `WorkspaceAgentLogSection` (`tools/WorkspaceAgentLogSection.tsx`) state
/// for one chat, kept across cell reuse the way React Query caches it: a
/// running call streams the chat's build, a finished call reads its build's
/// log once, and the agent startup log streams while its section shows.
@MainActor
@Observable
public final class WorkspaceBuildLogStore {
    public enum Load: Equatable, Sendable {
        case idle
        case loading
        case loaded
        case failed
    }

    public struct Build: Equatable, Sendable {
        public var logs: [ProvisionerJobLog] = []
        /// The finished log's `GET`.
        public var logsLoad: Load = .idle
        /// `getWorkspaceBuild`, for `logs_overflowed`.
        public var build: WorkspaceBuild?
        public var buildLoad: Load = .idle
    }

    /// What `WorkspaceAgentLogSection` renders for a call.
    enum AgentSection: Equatable {
        case hidden
        /// "Waiting for workspace agent startup to complete…"
        case waiting
        case agent(WorkspaceAgent)
    }

    private(set) var builds: [String: Build] = [:]
    /// Agent startup lines by agent ID, ordered by time.
    private(set) var agentLogs: [String: [WorkspaceAgentLog]] = [:]
    private var fetchedWorkspace: Workspace?
    private(set) var workspaceLoad: Load = .idle

    /// The chat's workspace kept live by the workspace watch socket, when
    /// the screen runs one; the web's sections read that query too.
    @ObservationIgnored public var watchedWorkspace: @MainActor () -> Workspace? = { nil }

    var workspace: Workspace? { watchedWorkspace() ?? fetchedWorkspace }

    @ObservationIgnored private let service: WorkspaceBuildLogService
    @ObservationIgnored private let chat: @MainActor () -> Chat?
    /// Streamed lines waiting for the next flush, by build ID.
    @ObservationIgnored private var pendingLogs: [String: [ProvisionerJobLog]] = [:]
    @ObservationIgnored private var flushes: [String: Task<Void, Never>] = [:]

    /// A reconnect replays the whole log at once, so streamed lines are
    /// applied once per display frame rather than once per line.
    private static let flushInterval: Duration = .milliseconds(16)

    public init(service: WorkspaceBuildLogService, chat: @escaping @MainActor () -> Chat?) {
        self.service = service
        self.chat = chat
    }

    var workspaceID: String? { nonEmpty(chat()?.workspaceID) }

    /// A running call shows the build the chat binding names, else the
    /// workspace's latest build while it is active; a finished call shows
    /// its result's build.
    func buildID(for log: ToolBuildLog) -> String? {
        guard log.isRunning else { return log.buildID }
        if let bound = nonEmpty(chat()?.buildID) { return bound }
        guard let latest = workspace?.latestBuild, Self.activeStatuses.contains(latest.status) else { return nil }
        return latest.id
    }

    /// `ACTIVE_BUILD_STATUSES` (`modules/workspaces/status.ts:8-14`).
    private static let activeStatuses: Set<WorkspaceStatus> = [.canceling, .deleting, .pending, .starting, .stopping]

    func state(_ buildID: String) -> Build { builds[buildID] ?? Build() }

    /// The agent section shows only while the call's build is the
    /// workspace's latest build and has started it; the chat's agent is
    /// looked up in that build.
    func agentSection(for log: ToolBuildLog) -> AgentSection {
        let callBuildID = log.isRunning ? nonEmpty(chat()?.buildID) : log.buildID
        guard let workspace, let callBuildID,
              workspace.latestBuild.id == callBuildID, workspace.latestBuild.status == .running else { return .hidden }
        let agentID = nonEmpty(chat()?.agentID)
        guard let agent = workspace.latestBuild.resources.lazy.flatMap({ $0.agents ?? [] }).first(where: { $0.id == agentID }) else {
            return log.isRunning ? .waiting : .hidden
        }
        return .agent(agent)
    }

    /// The build's metadata: the workspace's latest build when it is this
    /// one, else the build read by ID.
    func metadata(_ buildID: String) -> WorkspaceBuild? {
        if let latest = workspace?.latestBuild, latest.id == buildID { return latest }
        return builds[buildID]?.build
    }

    /// The metadata could not be read, so overflow is unknown.
    func metadataFailed(_ buildID: String, isRunning: Bool) -> Bool {
        guard metadata(buildID) == nil else { return false }
        return isRunning ? workspaceLoad == .failed : builds[buildID]?.buildLoad == .failed
    }

    /// Loads what the section shows and, while the call runs, streams its
    /// build's log until the task is cancelled.
    func follow(_ log: ToolBuildLog) async {
        if workspaceID != nil, workspaceLoad == .idle || (log.isRunning && buildID(for: log) == nil) {
            await loadWorkspace()
        }
        if log.isRunning {
            await streamWhileRunning(log)
        } else if let buildID = log.buildID {
            await loadFinished(buildID)
        }
    }

    private func loadWorkspace() async {
        guard let workspaceID, watchedWorkspace() == nil else { return }
        if fetchedWorkspace == nil { workspaceLoad = .loading }
        do {
            fetchedWorkspace = try await service.workspace(workspaceID)
            workspaceLoad = .loaded
        } catch is CancellationError {
            if fetchedWorkspace == nil { workspaceLoad = .idle }
        } catch {
            if fetchedWorkspace == nil { workspaceLoad = .failed }
        }
    }

    /// Waits for the chat to name a build, checking the workspace every
    /// five seconds, then streams it. `after: -1` reads the whole log
    /// (`useWorkspaceBuildLogs.ts:23-25`); a reconnect resumes after the
    /// last line.
    private func streamWhileRunning(_ log: ToolBuildLog) async {
        var buildID = buildID(for: log)
        while buildID == nil {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if workspaceID != nil { await loadWorkspace() }
            buildID = self.buildID(for: log)
        }
        guard let buildID else { return }
        let lastID = LastLogID(builds[buildID]?.logs.last?.id)
        let events = service.watchLogs(buildID) { lastID.get() ?? -1 }
        for await event in events {
            #if DEBUG
            let span = StreamPerfSpans.begin()
            defer { StreamPerfSpans.end("buildLog.frame", span) }
            #endif
            guard case .frame(let frame) = event,
                  let line = try? WireJSON.decoder.decode(ProvisionerJobLog.self, from: frame.data) else { continue }
            enqueue(line, to: buildID)
            lastID.set(max(lastID.get() ?? line.id, line.id))
        }
        flush(buildID)
    }

    private func enqueue(_ line: ProvisionerJobLog, to buildID: String) {
        pendingLogs[buildID, default: []].append(line)
        guard flushes[buildID] == nil else { return }
        flushes[buildID] = Task { [weak self] in
            try? await Task.sleep(for: Self.flushInterval)
            self?.flush(buildID)
        }
    }

    private func flush(_ buildID: String) {
        flushes.removeValue(forKey: buildID)?.cancel()
        guard let lines = pendingLogs.removeValue(forKey: buildID) else { return }
        append(lines, to: buildID)
    }

    private func loadFinished(_ buildID: String) async {
        var state = state(buildID)
        let needsLogs = state.logsLoad == .idle || state.logsLoad == .failed
        let needsBuild = metadata(buildID) == nil && (state.buildLoad == .idle || state.buildLoad == .failed)
        if needsLogs { state.logsLoad = .loading }
        if needsBuild { state.buildLoad = .loading }
        builds[buildID] = state
        async let logs: Load? = needsLogs ? readLogs(buildID) : nil
        async let build: Load? = needsBuild ? readBuild(buildID) : nil
        let (logsResult, buildResult) = await (logs, build)
        if let logsResult { builds[buildID, default: Build()].logsLoad = logsResult }
        if let buildResult { builds[buildID, default: Build()].buildLoad = buildResult }
    }

    private func readLogs(_ buildID: String) async -> Load {
        do {
            append(try await service.logs(buildID), to: buildID)
            return .loaded
        } catch is CancellationError {
            return .idle
        } catch {
            return .failed
        }
    }

    private func readBuild(_ buildID: String) async -> Load {
        do {
            builds[buildID, default: Build()].build = try await service.build(buildID)
            return .loaded
        } catch is CancellationError {
            return .idle
        } catch {
            return .failed
        }
    }

    /// Streams the agent's startup log until the task is cancelled. The
    /// first connection reads it from the start (`useAgentLogs.ts`); a
    /// reconnect or a reused cell resumes after the last line.
    func followAgent(_ agentID: String) async {
        let lastID = LastLogID(agentLogs[agentID]?.map(\.id).max())
        let events = service.watchAgentLogs(agentID) { lastID.get() ?? 0 }
        for await event in events {
            guard case .frame(let frame) = event,
                  let lines = try? WireJSON.decoder.decode([WorkspaceAgentLog].self, from: frame.data) else { continue }
            appendAgent(lines, to: agentID)
            lastID.set(agentLogs[agentID]?.map(\.id).max())
        }
    }

    private func appendAgent(_ incoming: [WorkspaceAgentLog], to agentID: String) {
        var lines = agentLogs[agentID] ?? []
        var known = Set(lines.map(\.id))
        let fresh = incoming.filter { known.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        lines = (lines + fresh).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        agentLogs[agentID] = lines
    }

    private func append(_ incoming: [ProvisionerJobLog], to buildID: String) {
        var state = state(buildID)
        var seen = Set<Int64>()
        let batch = incoming.filter { seen.insert($0.id).inserted }.sorted { $0.id < $1.id }
        guard let first = batch.first else { return }
        if first.id > state.logs.last?.id ?? .min {
            // The stream's usual case: every line is newer than the last.
            state.logs += batch
        } else {
            var known = Set(state.logs.map(\.id))
            let fresh = batch.filter { known.insert($0.id).inserted }
            guard !fresh.isEmpty else { return }
            state.logs = (state.logs + fresh).sorted { $0.id < $1.id }
        }
        builds[buildID] = state
    }
}

/// The last log ID, read by the reconnect request off the main actor.
private final class LastLogID: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64?

    init(_ value: Int64?) { self.value = value }

    func get() -> Int64? { lock.withLock { value } }
    func set(_ newValue: Int64?) { lock.withLock { value = newValue } }
}
