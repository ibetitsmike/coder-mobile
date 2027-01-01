import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import PortsFeature
import Testing
@testable import WorkspacesFeature

/// The list and detail models wait on observed cache state, so a load that
/// lands after the wait started still wakes them, and a released model does
/// not stay alive behind its wait.
@MainActor
@Suite("Workspace waits")
struct WorkspaceObservationTests {
    func list(workspace: Workspace, gate: AsyncStream<Void>, log: CallLog) -> WorkspacesListModel {
        let service = WorkspacesService(
            workspaces: { _, _, _ in
                for await _ in gate { break }
                return WorkspacesResponse(workspaces: [workspace], count: 1)
            },
            workspace: { _, _ in workspace },
            chatsByWorkspace: { ids in
                log.append("chats \(ids.count)")
                return [workspace.id: "chat-1"]
            }
        )
        // Polling ends at once, so only the first load's wait remains.
        return WorkspacesListModel(cache: QueryCache(), service: service, canUseAgents: true, sleep: { _ in throw CancellationError() })
    }

    func detail(_ service: WorkspacesService) -> WorkspaceDetailModel {
        let actions = WorkspaceActionsModel(cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false, sleep: { _ in })
        return WorkspaceDetailModel(
            ownerName: "jordan", workspaceName: "dev", actions: actions, service: service, canUseAgents: false, portPreferences: .inMemory(),
            sleep: { duration in if duration > .seconds(1) { try await Task.sleep(for: .seconds(3600)) } }
        )
    }

    @Test("The list's first load that lands after the wait started tallies and looks up chats")
    func listFirstLoadLate() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let log = CallLog()
        let model = list(workspace: try Fixture.workspace(), gate: gate, log: log)
        model.start()
        await until { model.listState.isLoading }
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.unfilteredTally == nil)
        open.yield()
        await until { model.unfilteredTally?.all == 1 && log.calls == ["chats 1"] }
    }

    @Test("A list released while its first load is pending deinitializes without stop")
    func listReleased() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        weak var released: WorkspacesListModel?
        do {
            let model = list(workspace: try Fixture.workspace(), gate: gate, log: CallLog())
            model.start()
            await until { model.listState.isLoading }
            // The wait task starts on the main actor after this test yields.
            try await Task.sleep(for: .milliseconds(20))
            released = model
        }
        await until { released == nil }
    }

    @Test("The detail loads its dependents once the workspace lands after the wait started")
    func detailLate() async throws {
        let workspace = try Fixture.workspace()
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in
            for await _ in gate { break }
            return workspace
        })
        service.permissions = { _ in ["updateWorkspace": true] }
        let model = detail(service)
        model.start()
        await until { model.state.isFetching }
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.permissions == nil)
        open.yield()
        await until { model.permissions != nil }
    }

    @Test("A failed workspace fetch loads the dependents once after a later refetch succeeds")
    func detailErrorThenRefetch() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in
            log.append("workspace")
            if log.calls.count == 1 { throw URLError(.timedOut) }
            return workspace
        })
        service.template = { id in
            log.append("template")
            return Template(id: id, organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "v")
        }
        let model = detail(service)
        model.start()
        await until { model.state.error != nil && !model.state.isFetching }
        #expect(log.calls == ["workspace"])
        await model.cache.refetch(model.key)
        await until { log.calls.contains("template") }
        await model.cache.refetch(model.key)
        await until { log.calls.filter { $0 == "workspace" }.count == 3 }
        #expect(log.calls.filter { $0 == "template" }.count == 1)
        model.stop()
    }

    @Test("The detail's chat comes from the shared lookup and leaves with it; stop releases both queries")
    func detailChatFromSharedLookup() async throws {
        let workspace = try Fixture.workspace()
        let chat = try Fixture.decode(Chat.self, "chat", "no-children")
        let log = CallLog()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in workspace })
        service.chatsByWorkspace = { ids in
            log.append("lookup")
            return [ids[0]: chat.id]
        }
        service.chat = { _ in
            log.append("chat")
            return chat
        }
        let actions = WorkspaceActionsModel(cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false, sleep: { _ in })
        let model = WorkspaceDetailModel(
            ownerName: "jordan", workspaceName: "dev", actions: actions, service: service, canUseAgents: true, portPreferences: .inMemory(),
            sleep: { duration in if duration > .seconds(1) { try await Task.sleep(for: .seconds(3600)) } }
        )
        model.start()
        await until { model.chat?.id == chat.id }

        // Archiving the chat elsewhere drops it from the shared lookup.
        model.cache.removeChatFromChatsByWorkspace(chat.id)
        #expect(model.chat == nil)

        model.stop()
        let calls = log.calls
        model.cache.refetchOnForeground()
        try await Task.sleep(for: .milliseconds(50))
        #expect(log.calls == calls)
    }

    @Test("A detail released while its workspace is pending deinitializes without stop")
    func detailReleased() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in
            for await _ in gate { break }
            throw CancellationError()
        })
        weak var released: WorkspaceDetailModel?
        do {
            let model = detail(service)
            model.start()
            await until { model.state.isFetching }
            // The wait task starts on the main actor after this test yields.
            try await Task.sleep(for: .milliseconds(20))
            released = model
        }
        await until { released == nil }
    }

    @Test("A detail that goes away without stop leaves nothing observed")
    func detailReleasesObservations() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in
            log.append("workspace")
            return workspace
        })
        service.watchWorkspace = { _ in AsyncStream { _ in } }
        service.listeningPorts = { _ in
            log.append("ports")
            throw URLError(.timedOut)
        }
        weak var released: WorkspaceDetailModel?
        let cache: QueryCache
        do {
            let model = detail(service)
            cache = model.cache
            model.start()
            // The socket stays open and the ports wait for their next poll.
            await until { log.calls.contains("ports") }
            try await Task.sleep(for: .milliseconds(20))
            released = model
        }
        await until { released == nil }
        let calls = log.calls
        cache.invalidate(.key(.workspaceByOwnerAndName(owner: "jordan", name: "dev")))
        try await Task.sleep(for: .milliseconds(50))
        #expect(log.calls == calls)
    }
}
