import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

/// Restart sequences that meet the network, other clients and replaced
/// sessions (state machine audit queue #6, findings 1 to 5).
@MainActor
@Suite("Restart sequences across failures and sessions")
struct WorkspaceSequenceTests {
    let offline = APIError.transport(code: NSURLErrorNotConnectedToInternet, description: "The Internet connection appears to be offline.")

    func restart(_ actions: WorkspaceActionsModel, _ workspace: Workspace) throws {
        actions.perform(.restart, on: workspace, surface: .list)
        actions.confirm(try #require(actions.confirmation))
    }

    @Test("A poll that fails offline keeps the restart for the next foreground")
    func pollOffline() async throws {
        let workspace = try Fixture.workspace()
        let stopNumber = workspace.latestBuild.buildNumber + 1
        let log = CallLog(), store = WorkspaceSequenceStore.memory(), isOffline = Flag(true)
        var stub = stubService(workspace, log: log)
        let poll = stub.build
        stub.build = { [offline] owner, name, number in
            if isOffline.value {
                log.append("poll \(number)")
                throw offline
            }
            return try await poll(owner, name, number)
        }
        let actions = makeActions(stub, registry: WorkspaceSequenceRegistry(store: store))
        try restart(actions, workspace)
        await until { actions.sequences.isEmpty && log.calls.count == 2 }
        #expect(actions.toast == nil)
        #expect(store.load().first?.stopBuildNumber == stopNumber)

        isOffline.value = false
        actions.resumePendingSequences()
        await until { actions.sequences.isEmpty && log.calls.contains("start \(workspace.latestBuild.templateVersionID)") }
        #expect(store.load().isEmpty)
        #expect(actions.toast == nil)
    }

    @Test("A start that fails offline keeps the restart and does not say \"still stopped\"")
    func startOffline() async throws {
        let workspace = try Fixture.workspace()
        let store = WorkspaceSequenceStore.memory()
        var stub = stubService(workspace, log: CallLog())
        stub.start = { [offline] _, _ in throw offline }
        let actions = makeActions(stub, registry: WorkspaceSequenceRegistry(store: store))
        try restart(actions, workspace)
        await until { actions.sequences.isEmpty }
        #expect(actions.toast == nil)
        #expect(store.load().first?.stopBuildNumber == workspace.latestBuild.buildNumber + 1)
    }

    @Test("A stop whose reply was lost resumes when the server's latest build is this user's stop")
    func lostStopReply() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog(), store = WorkspaceSequenceStore.memory(), server = ServerWorkspace(workspace)
        var stub = stubService(workspace, log: log, server: server)
        let stop = stub.stop
        stub.stop = { [offline] id in
            _ = try await stop(id)
            throw offline
        }
        let actions = makeActions(stub, registry: WorkspaceSequenceRegistry(store: store), currentUserID: workspace.latestBuild.initiatorID)
        try restart(actions, workspace)
        await until { actions.sequences.isEmpty && !log.calls.isEmpty }
        #expect(actions.toast == nil)
        #expect(requestedAfter(store.load().first) == workspace.latestBuild.buildNumber)

        actions.resumePendingSequences()
        await until { actions.sequences.isEmpty && log.calls.contains("start \(workspace.latestBuild.templateVersionID)") }
        #expect(log.calls.prefix(3) == ["stop \(workspace.id)", "poll \(workspace.latestBuild.buildNumber + 1)", "start \(workspace.latestBuild.templateVersionID)"])
        #expect(store.load().isEmpty)
    }

    @Test("A stop that never reached the server, or another user's stop, ends the restart on resume", arguments: [false, true])
    func stopNotOurs(otherUsersStop: Bool) async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog(), store = WorkspaceSequenceStore.memory(), server = ServerWorkspace(workspace)
        var stub = stubService(workspace, log: log, server: server)
        stub.stop = { [offline] id in
            log.append("stop \(id)")
            if otherUsersStop {
                var other = build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .stop)
                other.initiatorID = "someone-else"
                server.record(other)
            }
            throw offline
        }
        let actions = makeActions(stub, registry: WorkspaceSequenceRegistry(store: store), currentUserID: workspace.latestBuild.initiatorID)
        try restart(actions, workspace)
        await until { actions.sequences.isEmpty && !log.calls.isEmpty }
        #expect(actions.toast == nil)
        #expect(!store.load().isEmpty)

        actions.resumePendingSequences()
        await until { actions.sequences.isEmpty && store.load().isEmpty }
        #expect(log.calls == ["stop \(workspace.id)"])
        #expect(actions.toast == nil)
    }

    @Test("A workspace started by someone else after the stop is not started again")
    func startedByAnotherClient() async throws {
        let workspace = try Fixture.workspace()
        let stopNumber = workspace.latestBuild.buildNumber + 1
        let log = CallLog(), store = WorkspaceSequenceStore.memory(), server = ServerWorkspace(workspace)
        var stub = stubService(workspace, log: log, server: server)
        let poll = stub.build
        stub.build = { owner, name, number in
            server.record(build(from: workspace, number: stopNumber + 1, transition: .start, job: .running))
            return try await poll(owner, name, number)
        }
        let actions = makeActions(stub, registry: WorkspaceSequenceRegistry(store: store))
        try restart(actions, workspace)
        await until { actions.sequences.isEmpty && !log.calls.isEmpty }
        #expect(log.calls == ["stop \(workspace.id)", "poll \(stopNumber)"])
        #expect(store.load().isEmpty)
        #expect(actions.toast == nil)
    }

    @Test("A 409 on the start ends the restart silently")
    func startConflict() async throws {
        let workspace = try Fixture.workspace()
        let store = WorkspaceSequenceStore.memory()
        var stub = stubService(workspace, log: CallLog())
        stub.start = { _, _ in
            throw APIError.http(status: 409, response: APIErrorResponse(message: "A workspace build is already active."), body: nil)
        }
        let actions = makeActions(stub, registry: WorkspaceSequenceRegistry(store: store))
        try restart(actions, workspace)
        await until { actions.sequences.isEmpty && store.load().isEmpty }
        #expect(actions.toast == nil)
    }

    @Test("A second model of the deployment shows the running restart and does not resume it")
    func sharedRegistry() async throws {
        let workspace = try Fixture.workspace()
        let firstLog = CallLog(), secondLog = CallLog(), server = ServerWorkspace(workspace)
        let registry = WorkspaceSequenceRegistry(store: .memory())
        var first = stubService(workspace, log: firstLog, server: server)
        let gate = AsyncStream<Void>.makeStream()
        let poll = first.build
        first.build = { owner, name, number in
            for await _ in gate.stream { break }
            return try await poll(owner, name, number)
        }
        let old = makeActions(first, registry: registry)
        try restart(old, workspace)
        await until { firstLog.calls == ["stop \(workspace.id)"] }

        let new = makeActions(stubService(workspace, log: secondLog, server: server), registry: registry)
        new.resumePendingSequences()
        #expect(new.sequences[workspace.id] == .restart)

        gate.continuation.finish()
        await until { new.sequences.isEmpty }
        #expect(firstLog.calls.filter { $0.hasPrefix("start") }.count == 1)
        #expect(secondLog.calls.isEmpty)
    }

    @Test("A replaced session's failing restart is continued by the new session")
    func handOff() async throws {
        let workspace = try Fixture.workspace()
        let oldLog = CallLog(), newLog = CallLog(), server = ServerWorkspace(workspace)
        let store = WorkspaceSequenceStore.memory()
        let registry = WorkspaceSequenceRegistry(store: store)
        var retired = stubService(workspace, log: oldLog, server: server)
        let gate = AsyncStream<Void>.makeStream()
        retired.build = { _, _, number in
            oldLog.append("poll \(number)")
            for await _ in gate.stream { break }
            throw APIError.unauthenticated
        }
        let old = makeActions(retired, registry: registry)
        try restart(old, workspace)
        await until { oldLog.calls.count == 2 }

        let new = makeActions(stubService(workspace, log: newLog, server: server), registry: registry)
        gate.continuation.finish()
        await until { newLog.calls.contains("start \(workspace.latestBuild.templateVersionID)") && new.sequences.isEmpty }
        #expect(newLog.calls.prefix(2) == ["poll \(workspace.latestBuild.buildNumber + 1)", "start \(workspace.latestBuild.templateVersionID)"])
        #expect(old.toast == nil)
        #expect(store.load().isEmpty)
    }

    @Test("Cancel is offered and runs while a restart waits on its stop")
    func cancelDuringRestart() async throws {
        let workspace = try Fixture.workspace { $0.templateAllowUserCancelWorkspaceJobs = true }
        let log = CallLog()
        var stub = stubService(workspace, log: log)
        let gate = AsyncStream<Void>.makeStream()
        let poll = stub.build
        stub.build = { owner, name, number in
            for await _ in gate.stream { break }
            return try await poll(owner, name, number)
        }
        let actions = makeActions(stub, registry: WorkspaceSequenceRegistry(store: .memory()))
        try restart(actions, workspace)
        await until { log.calls == ["stop \(workspace.id)"] }
        var stopping = workspace
        stopping.latestBuild.status = .stopping

        let items = actions.items(for: stopping, surface: .detail)
        #expect(items.map(\.label) == ["Restarting…", "Cancel"])
        #expect(items.map(\.disabled) == [true, false])
        actions.perform(.cancel, on: stopping, surface: .detail)
        actions.confirm(try #require(actions.confirmation))
        await until { log.calls.contains("cancel \(stopping.latestBuild.id) nil") }
        gate.continuation.finish()
        await until { actions.sequences.isEmpty }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Bool

    init(_ value: Bool) { storage = value }

    var value: Bool {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
}
