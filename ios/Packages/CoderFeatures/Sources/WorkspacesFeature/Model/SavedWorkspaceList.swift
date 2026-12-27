import CoderAuth
import CoderModels
import Foundation

/// The user's own workspaces on the phone (DECISIONS.md P82), with only the fields that the app shows.
public actor SavedWorkspaceList {
    public struct Page: Equatable, Sendable { public let response: WorkspacesResponse; public let confirmedAt: Date }

    private let copies: SavedCopies
    private let now: @Sendable () -> Date
    private var lastWrite: Date?

    public init(copies: SavedCopies, now: @escaping @Sendable () -> Date = { .now }) {
        self.copies = copies
        self.now = now
    }

    public func save(_ response: WorkspacesResponse) async {
        if let lastWrite, now().timeIntervalSince(lastWrite) < 60 { return }
        var response = response
        response.workspaces = response.workspaces.map { $0.withoutHiddenFields }
        guard let data = try? WireJSON.encoder.encode(response) else { return }
        if await copies.write("workspaces", data) {
            lastWrite = now()
        }
    }

    public func load() async -> Page? {
        await copies.opened()
        guard let copy = await copies.read("workspaces") else { return nil }
        guard let response = try? WireJSON.decoder.decode(WorkspacesResponse.self, from: copy.data) else {
            await copies.delete("workspaces")
            return nil
        }
        return Page(response: response, confirmedAt: copy.confirmedAt)
    }
}

extension Workspace {
    var withoutHiddenFields: Workspace {
        var workspace = self
        workspace.latestAppStatus = nil
        workspace.sharedWith = nil
        var build = workspace.latestBuild
        build.matchedProvisioners = nil
        var job = build.job
        job.tags = [:]
        job.fileID = ""
        job.workerID = nil
        job.workerName = nil
        job.availableWorkers = nil
        build.job = job
        build.resources = build.resources.map { resource in
            var resource = resource
            resource.metadata = nil
            resource.agents = resource.agents?.map { agent in
                var agent = agent
                agent.environmentVariables = [:]
                agent.scripts = []
                agent.metadata = nil
                agent.apps = []
                agent.logSources = []
                agent.displayApps = []
                agent.directory = nil
                agent.expandedDirectory = nil
                agent.instanceID = nil
                agent.latency = nil
                agent.troubleshootingURL = ""
                return agent
            }
            return resource
        }
        workspace.latestBuild = build
        return workspace
    }
}
