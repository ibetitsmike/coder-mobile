import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// `WorkspaceBuildLogSection.tsx`: which build a workspace card shows and how
/// its log and metadata load.
@MainActor
@Suite("Workspace build log store")
struct WorkspaceBuildLogStoreTests {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func append(_ entry: String) { lock.withLock { entries.append(entry) } }
        var all: [String] { lock.withLock { entries } }
    }

    private struct Failure: Error {}

    private static let agentID = "10000070-0000-4000-8000-000000000112"

    private func chat(workspaceID: String? = "ws-1", buildID: String? = nil, agentID: String? = nil) throws -> Chat {
        var object = try #require(JSONSerialization.jsonObject(with: Fixture.data("chat", "no-children")) as? [String: Any])
        object["workspace_id"] = workspaceID
        object["build_id"] = buildID
        object["agent_id"] = agentID
        return try WireJSON.decoder.decode(Chat.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func workspace(latestBuildID: String, status: WorkspaceStatus, overflowed: Bool = false) throws -> Workspace {
        var workspace = try WireJSON.decoder.decode(Workspace.self, from: Fixture.data("workspace-detail", "captured-local"))
        workspace.latestBuild.id = latestBuildID
        workspace.latestBuild.status = status
        workspace.latestBuild.job.logsOverflowed = overflowed
        return workspace
    }

    private func line(_ id: Int64, _ stage: String = "Planning infrastructure", _ output: String = "line") -> ProvisionerJobLog {
        try! WireJSON.decoder.decode(ProvisionerJobLog.self, from: JSONSerialization.data(withJSONObject: [
            "id": id, "created_at": "2026-11-21T10:00:0\(id % 10)Z", "log_source": "provisioner",
            "log_level": "info", "stage": stage, "output": output,
        ]))
    }

    private func store(
        chat: Chat?,
        workspace: Result<Workspace, Failure> = .failure(Failure()),
        build: Result<WorkspaceBuild, Failure> = .failure(Failure()),
        logs: Result<[ProvisionerJobLog], Failure> = .success([]),
        frames: [ProvisionerJobLog] = [],
        keepsLogStreamOpen: Bool = false,
        agentFrames: [[WorkspaceAgentLog]] = [],
        calls: Calls
    ) -> WorkspaceBuildLogStore {
        let frameData = frames.map { try! WireJSON.encoder.encode($0) }
        let agentFrameData = agentFrames.map { try! WireJSON.encoder.encode($0) }
        let service = WorkspaceBuildLogService(
            workspace: { id in calls.append("workspace \(id)"); return try workspace.get() },
            build: { id in calls.append("build \(id)"); return try build.get() },
            logs: { id in calls.append("logs \(id)"); return try logs.get() },
            watchLogs: { id, after in
                AsyncStream { continuation in
                    Task {
                        calls.append("watch \(id) after \(await after() ?? 0)")
                        for data in frameData {
                            continuation.yield(.frame(.text(String(decoding: data, as: UTF8.self))))
                        }
                        if !keepsLogStreamOpen { continuation.finish() }
                    }
                }
            },
            watchAgentLogs: { id, after in
                AsyncStream { continuation in
                    Task {
                        calls.append("watch agent \(id) after \(await after())")
                        for data in agentFrameData {
                            continuation.yield(.frame(.text(String(decoding: data, as: UTF8.self))))
                        }
                        continuation.finish()
                    }
                }
            }
        )
        return WorkspaceBuildLogStore(service: service) { chat }
    }

    @Test("A finished call shows its result's build; a running one the chat's, else the active latest build")
    func buildResolution() async throws {
        let calls = Calls()
        let finished = ToolBuildLog(buildID: "b-result", isRunning: false)
        let running = ToolBuildLog(buildID: nil, isRunning: true)

        let bound = store(chat: try chat(buildID: "b-chat"), calls: calls)
        #expect(bound.buildID(for: finished) == "b-result")
        #expect(bound.buildID(for: running) == "b-chat")

        let active = store(chat: try chat(), workspace: .success(try workspace(latestBuildID: "b-latest", status: .starting)), calls: calls)
        await active.follow(finished)
        #expect(active.buildID(for: running) == "b-latest")

        let idle = store(chat: try chat(), workspace: .success(try workspace(latestBuildID: "b-latest", status: .running)), calls: calls)
        await idle.follow(finished)
        #expect(idle.buildID(for: running) == nil)
    }

    @Test("A finished build's log and metadata are read once and kept")
    func finishedReadsOnce() async throws {
        let calls = Calls()
        let build = try workspace(latestBuildID: "b1", status: .running, overflowed: true).latestBuild
        let store = store(
            chat: try chat(workspaceID: nil), build: .success(build),
            logs: .success([line(3), line(1), line(2), line(1)]), calls: calls
        )
        let log = ToolBuildLog(buildID: "b1", isRunning: false)
        await store.follow(log)
        await store.follow(log)
        #expect(store.state("b1").logs.map(\.id) == [1, 2, 3])
        #expect(store.state("b1").logsLoad == .loaded)
        #expect(store.metadata("b1")?.job.logsOverflowed == true)
        #expect(calls.all.sorted() == ["build b1", "logs b1"])
    }

    @Test("The workspace's latest build is the metadata when it is the shown build")
    func metadataFromWorkspace() async throws {
        let calls = Calls()
        let store = store(
            chat: try chat(), workspace: .success(try workspace(latestBuildID: "b1", status: .running, overflowed: true)),
            calls: calls
        )
        await store.follow(ToolBuildLog(buildID: "b1", isRunning: false))
        #expect(store.metadata("b1")?.job.logsOverflowed == true)
        #expect(!calls.all.contains("build b1"))
    }

    @Test("Failed reads say so and are retried on the next follow")
    func finishedFailures() async throws {
        let calls = Calls()
        let store = store(chat: try chat(workspaceID: nil), logs: .failure(Failure()), calls: calls)
        let log = ToolBuildLog(buildID: "b1", isRunning: false)
        await store.follow(log)
        #expect(store.state("b1").logsLoad == .failed)
        #expect(store.metadataFailed("b1", isRunning: false))
        await store.follow(log)
        #expect(calls.all.filter { $0 == "logs b1" }.count == 2)
    }

    @Test("Log line times are HH:mm:ss.SSS in 24-hour time with a period, whatever the locale")
    func lineTime() throws {
        let time = try #require(Timestamp(rfc3339: "2026-11-21T22:00:36.111Z"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(time.date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: utc).hour()).contains("PM"))
        #expect(logLineTime(time.date, timeZone: utc) == "22:00:36.111")
        let morning = try #require(Timestamp(rfc3339: "2026-11-21T09:05:07.004Z"))
        #expect(logLineTime(morning.date, timeZone: utc) == "09:05:07.004")
    }

    @Test("A running call streams the whole log of the chat's build, skipping repeated lines")
    func runningStreams() async throws {
        let calls = Calls()
        let store = store(
            chat: try chat(workspaceID: nil, buildID: "b-chat"),
            frames: [line(1, "Setting up"), line(2, "Planning infrastructure"), line(2, "Planning infrastructure")],
            calls: calls
        )
        await store.follow(ToolBuildLog(buildID: nil, isRunning: true))
        #expect(store.state("b-chat").logs.map(\.id) == [1, 2])
        #expect(calls.all == ["watch b-chat after -1"])
    }

    @Test("Streamed lines land in id order without repeats, and a reconnect resumes after the last line")
    func runningStreamsInOrder() async throws {
        let calls = Calls()
        let store = store(
            chat: try chat(workspaceID: nil, buildID: "b-chat"),
            frames: [line(1), line(3), line(2), line(3), line(4)],
            calls: calls
        )
        let log = ToolBuildLog(buildID: nil, isRunning: true)
        await store.follow(log)
        #expect(store.state("b-chat").logs.map(\.id) == [1, 2, 3, 4])
        await store.follow(log)
        #expect(store.state("b-chat").logs.map(\.id) == [1, 2, 3, 4])
        #expect(calls.all == ["watch b-chat after -1", "watch b-chat after 4"])
    }

    @Test("Lines show while the stream stays open")
    func runningStreamsLive() async throws {
        let calls = Calls()
        let store = store(
            chat: try chat(workspaceID: nil, buildID: "b-chat"), frames: [line(1), line(2)],
            keepsLogStreamOpen: true, calls: calls
        )
        let follow = Task { await store.follow(ToolBuildLog(buildID: nil, isRunning: true)) }
        await waitUntil { store.state("b-chat").logs.count == 2 }
        #expect(store.state("b-chat").logs.map(\.id) == [1, 2])
        follow.cancel()
        await follow.value
    }

    private func agentLine(_ id: Int64, second: Int) -> WorkspaceAgentLog {
        try! WireJSON.decoder.decode(WorkspaceAgentLog.self, from: JSONSerialization.data(withJSONObject: [
            "id": id, "created_at": "2026-11-21T10:00:\(String(format: "%02d", second))Z", "output": "line \(id)",
            "level": "info", "source_id": "src",
        ]))
    }

    @Test("The agent section shows only for the running latest build, waiting for the agent while the call runs")
    func agentSection() async throws {
        let calls = Calls()
        let finished = ToolBuildLog(buildID: "b1", isRunning: false, showsAgentLogs: true)
        let running = ToolBuildLog(buildID: nil, isRunning: true, showsAgentLogs: true)
        let latest = try workspace(latestBuildID: "b1", status: .running)
        let agent = try #require(latest.latestBuild.resources.flatMap { $0.agents ?? [] }.first)

        let bound = store(chat: try chat(buildID: "b1", agentID: Self.agentID), workspace: .success(latest), calls: calls)
        await bound.follow(finished)
        #expect(bound.agentSection(for: finished) == .agent(agent))
        #expect(bound.agentSection(for: running) == .agent(agent))
        #expect(bound.agentSection(for: ToolBuildLog(buildID: "b-old", isRunning: false)) == .hidden)

        let unbound = store(chat: try chat(buildID: "b1", agentID: "other-agent"), workspace: .success(latest), calls: calls)
        await unbound.follow(finished)
        #expect(unbound.agentSection(for: finished) == .hidden)
        #expect(unbound.agentSection(for: running) == .waiting)

        let starting = store(
            chat: try chat(buildID: "b1", agentID: Self.agentID),
            workspace: .success(try workspace(latestBuildID: "b1", status: .starting)), calls: calls
        )
        await starting.follow(finished)
        #expect(starting.agentSection(for: running) == .hidden)
    }

    @Test("A watched workspace is used instead of a fetch")
    func watchedWorkspace() async throws {
        let calls = Calls()
        let store = store(chat: try chat(buildID: "b1", agentID: Self.agentID), calls: calls)
        let watched = try workspace(latestBuildID: "b1", status: .running)
        store.watchedWorkspace = { watched }
        await store.follow(ToolBuildLog(buildID: "b1", isRunning: false))
        #expect(store.workspace == watched)
        #expect(store.metadata("b1") == watched.latestBuild)
        #expect(!calls.all.contains("workspace ws-1"))
    }

    @Test("Agent startup lines stream from the start, ordered by time without repeats, and resume after the last line")
    func agentLogsStream() async throws {
        let calls = Calls()
        let store = store(
            chat: try chat(), agentFrames: [[agentLine(3, second: 5), agentLine(1, second: 1)], [agentLine(2, second: 3), agentLine(1, second: 1)]],
            calls: calls
        )
        await store.followAgent("a1")
        #expect(store.agentLogs["a1"]?.map(\.id) == [1, 2, 3])
        await store.followAgent("a1")
        #expect(calls.all == ["watch agent a1 after 0", "watch agent a1 after 3"])
    }
}
