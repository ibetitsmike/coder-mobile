import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

/// A server with several workspaces for batch runs. Builds become each
/// workspace's latest build; requests wait for permits while `hold()` is in
/// effect, and the most requests in flight at once is recorded.
final class Fleet: @unchecked Sendable {
    private let lock = NSLock()
    private var byID: [String: Workspace] = [:]
    private var order: [String]
    private var permits = Int.max
    private var current = 0
    private var peak = 0
    private var failingIDs: Set<String> = []
    private var heldPolls = false
    let log = CallLog()

    init(_ workspaces: [Workspace]) {
        order = workspaces.map(\.id)
        for workspace in workspaces { byID[workspace.id] = workspace }
    }

    var workspaces: [Workspace] { lock.withLock { order.compactMap { byID[$0] } } }
    var inFlight: Int { lock.withLock { current } }
    var maxInFlight: Int { lock.withLock { peak } }

    func hold() { lock.withLock { permits = 0 } }
    func allow(_ count: Int) { lock.withLock { permits += count } }
    func open() { lock.withLock { permits = .max } }
    func fail(_ ids: Set<String>) { lock.withLock { failingIDs = ids } }
    func holdPolls(_ held: Bool) { lock.withLock { heldPolls = held } }

    private func enter() { lock.withLock { current += 1; peak = max(peak, current) } }
    private func leave() { lock.withLock { current -= 1 } }
    private func takePermit() -> Bool {
        lock.withLock {
            guard permits > 0 else { return false }
            if permits != .max { permits -= 1 }
            return true
        }
    }
    private func isFailing(_ id: String) -> Bool { lock.withLock { failingIDs.contains(id) } }
    private var pollsHeld: Bool { lock.withLock { heldPolls } }
    func change<T>(_ id: String, _ body: (inout Workspace) -> T) -> T { lock.withLock { body(&byID[id]!) } }

    func request<T>(_ entry: String, _ id: String, _ body: (inout Workspace) -> T) async throws -> T {
        log.append(entry)
        enter()
        defer { leave() }
        while !takePermit() { try await Task.sleep(for: .milliseconds(1)) }
        if isFailing(id) {
            throw APIError.http(status: 500, response: APIErrorResponse(message: "Internal error.", detail: "boom \(id)"), body: nil)
        }
        return change(id, body)
    }

    func named(_ name: String) throws -> Workspace {
        guard let workspace = workspaces.first(where: { $0.name == name }) else { throw URLError(.fileDoesNotExist) }
        return workspace
    }

    func poll(_ name: String, _ number: Int) async throws -> WorkspaceBuild {
        log.append("poll \(name) \(number)")
        while pollsHeld { try await Task.sleep(for: .milliseconds(1)) }
        return build(from: try named(name), number: number, transition: .stop, job: .succeeded, offset: 0)
    }

    var service: WorkspacesService {
        var service = WorkspacesService(
            workspaces: { [self] _, _, offset in
                log.append("list")
                let all = workspaces
                return WorkspacesResponse(workspaces: offset == 0 ? all : [], count: all.count)
            },
            workspace: { [self] _, name in try named(name) }
        )
        service.start = { [self] id, version in
            try await request("start \(id) \(version)", id) { workspace in
                workspace.latestBuild = build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .start)
                workspace.latestBuild.status = .starting
                return workspace.latestBuild
            }
        }
        service.stop = { [self] id in
            try await request("stop \(id)", id) { workspace in
                workspace.latestBuild = build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .stop)
                workspace.latestBuild.status = .stopping
                return workspace.latestBuild
            }
        }
        service.delete = { [self] id, _ in
            try await request("delete \(id)", id) { workspace in
                workspace.latestBuild = build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .delete)
                workspace.latestBuild.status = .deleting
                return workspace.latestBuild
            }
        }
        service.changeVersion = { [self] id, version in
            try await request("change \(id) \(version)", id) { workspace in
                workspace.latestBuild = build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .start)
                workspace.latestBuild.status = .starting
                workspace.outdated = false
                return workspace.latestBuild
            }
        }
        service.setFavorite = { [self] id, favorite in
            try await request("favorite \(id) \(favorite)", id) { $0.favorite = favorite }
        }
        service.build = { [self] _, name, number in try await poll(name, number) }
        service.template = { id in
            Template(id: id, organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "active-version")
        }
        return service
    }
}

/// Background time the test takes back with `expire()`.
@MainActor
final class FakeBackgroundTime {
    private(set) var names: [String] = []
    private(set) var ended = 0
    private var onExpire: (@MainActor () -> Void)?

    var begin: WorkspaceBatchModel.BeginBackgroundTask {
        { [self] name, onExpire in
            names.append(name)
            self.onExpire = onExpire
            return { self.ended += 1 }
        }
    }

    func expire() { onExpire?() }
}

/// A workspace of the batch fixtures, owned by `batchOwner`.
func batchWorkspace(
    _ id: String,
    _ status: WorkspaceStatus,
    _ overrides: (inout Workspace) -> Void = { _ in }
) throws -> Workspace {
    try Fixture.workspace { workspace in
        workspace.id = id
        workspace.name = id
        workspace.ownerID = batchOwner
        workspace.latestBuild.status = status
        workspace.latestBuild.workspaceID = id
        workspace.latestBuild.workspaceName = id
        workspace.latestBuild.templateVersionID = "version-\(id)"
        workspace.outdated = false
        workspace.favorite = false
        workspace.dormantAt = nil
        workspace.templateRequireActiveVersion = false
        overrides(&workspace)
    }
}

let batchOwner = "batch-owner"

/// The list loaded from `fleet` and a batch over it; polling never fires.
@MainActor
func makeBatch(
    _ fleet: Fleet,
    store: WorkspaceSequenceStore = .memory(),
    background: FakeBackgroundTime? = nil,
    configure: (inout WorkspacesService) -> Void = { _ in }
) async -> WorkspaceBatchModel {
    var service = fleet.service
    configure(&service)
    let actions = makeActions(service, registry: WorkspaceSequenceRegistry(store: store), currentUserID: batchOwner)
    let list = WorkspacesListModel(
        cache: actions.cache, service: service, canUseAgents: false,
        sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
    )
    list.start()
    await until { list.workspaces?.count == fleet.workspaces.count }
    return WorkspaceBatchModel(list: list, actions: actions, beginBackgroundTask: (background ?? FakeBackgroundTime()).begin)
}
