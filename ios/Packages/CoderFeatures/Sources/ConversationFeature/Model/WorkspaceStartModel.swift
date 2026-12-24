import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// Whether a workspace takes a file now. A stopped one does not: the
/// composer offers to start it and uploads once an agent connects, whoever
/// started it.
@MainActor
@Observable
public final class WorkspaceStartModel {
    public enum Readiness: Hashable, Sendable {
        /// Files can go in, or only the server can tell why not.
        case ready
        case starting
        /// `updates` when the start moves to the template's active version.
        case stopped(error: String?, updates: Bool)
    }

    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let workspace: @MainActor () -> Workspace?
    @ObservationIgnored private let startBuild: @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> WorkspaceBuild
    /// The workspace whose start request is in flight.
    private var requested: String?
    /// The build this model started. The workspace's own record lags it.
    private var started: WorkspaceBuild?
    private var failure: (workspaceID: String, message: String)?

    init(
        cache: QueryCache,
        workspace: @escaping @MainActor () -> Workspace?,
        startBuild: @escaping @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> WorkspaceBuild
    ) {
        self.cache = cache
        self.workspace = workspace
        self.startBuild = startBuild
    }

    public var readiness: Readiness {
        guard let workspace = workspace(), workspace.dormantAt == nil else { return .ready }
        if requested == workspace.id { return .starting }
        let build = workspace.latestBuild
        let own = started.flatMap { $0.workspaceID == workspace.id ? $0 : nil }
        if let own, build.buildNumber < own.buildNumber { return .starting }
        switch build.status {
        case .running:
            let agents = build.resources.flatMap { $0.agents ?? [] }.filter { $0.parentID == nil }
            // An agent that timed out or dropped may never return, so it
            // does not hold the message back.
            let isWaiting = !agents.contains { $0.status == .connected } && agents.contains { $0.status == .connecting }
            return isWaiting ? .starting : .ready
        case .starting:
            return .starting
        case .pending where build.transition == .start:
            return .starting
        case .stopped, .stopping, .pending, .canceling, .canceled, .failed:
            var error = failure.flatMap { $0.workspaceID == workspace.id ? $0.message : nil }
            if own?.id == build.id, build.status == .failed {
                error = nonEmpty(build.job.error) ?? L10n.string("composer.workspace.startFailed")
            }
            return .stopped(error: error, updates: Self.updates(workspace))
        case .deleting, .deleted, .unknown:
            return .ready
        }
    }

    private static func updates(_ workspace: Workspace) -> Bool {
        workspace.templateRequireActiveVersion && workspace.outdated
    }

    /// Reads as starting at once; the task ends when the request does.
    @discardableResult
    public func start() -> Task<Void, Never>? {
        guard case .stopped = readiness, let workspace = workspace() else { return nil }
        requested = workspace.id
        failure = nil
        return Task {
            defer { requested = nil }
            do {
                let version = Self.updates(workspace) ? workspace.templateActiveVersionID : workspace.latestBuild.templateVersionID
                let build = try await startBuild(workspace.id, version)
                started = build
                cache.updateWorkspaceBuild(build)
                cache.invalidateWorkspaceListQueries()
            } catch {
                failure = (workspace.id, errorMessage(error, fallback: L10n.string("composer.workspace.startFailed")))
            }
        }
    }
}
