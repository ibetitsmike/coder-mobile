#if DEBUG
import CoderAPI
import CoderModels
import Foundation
import WorkspacesFeature

/// The Workspaces list's Select mode on `WorkspacesHarness` data:
/// quota-api, legacy-auth and scratch are outdated, and each scenario
/// checks rows and runs an action once the list has loaded.
struct HarnessBatch {
    enum Scenario {
        /// Select mode offered, not begun.
        case entry
        /// coder-dev-jordan checked from its row.
        case select
        case selectAll
        /// Stop asking for the running workspaces.
        case stopConfirm
        case deleteReview, deleteResources, deleteRetry, deleteCancel
        /// Every row: docs-preview is still starting, so Update waits.
        case updateReview
        /// Ready, up-to-date and dormant rows with the running warning
        /// acknowledged.
        case updateRunningAck
        case upToDate
        /// An update of three: one done, one waiting for quota-api's stop.
        case running
        /// An update of three: one done, one failed, one kept for the
        /// next resume.
        case partial
    }

    var scenario: Scenario

    private static let outdated: Set<String> = ["quota-api", "legacy-auth", "scratch"]

    func apply(to service: inout WorkspacesService) {
        let removed = LockedValue(Set<String>())
        let failsOnce = LockedValue(scenario == .deleteRetry)
        let workspaces = service.workspaces
        let workspace = service.workspace
        let edit: @Sendable (Workspace) -> Workspace = { value in
            var value = value
            if Self.outdated.contains(value.name) { value.outdated = true }
            return value
        }
        service.workspaces = { q, limit, offset in
            var page = try await workspaces(q, limit, offset)
            let deleted = removed.value
            let original = page.workspaces.count
            page.workspaces = page.workspaces.filter { !deleted.contains($0.id) }.map(edit)
            page.count -= original - page.workspaces.count
            return page
        }
        service.workspace = { owner, name in edit(try await workspace(owner, name)) }
        let lookup: @Sendable (String) async throws -> Workspace = { id in
            guard let match = try await workspaces("owner:me", 25, 0).workspaces.first(where: { $0.id == id }) else {
                throw APIError.http(status: 404, response: APIErrorResponse(message: "Resource not found."), body: nil)
            }
            return edit(match)
        }
        let scenario = scenario
        let next: @Sendable (Workspace, WorkspaceTransition) -> WorkspaceBuild = { workspace, transition in
            var build = workspace.latestBuild
            build.buildNumber += 1
            build.transition = transition
            build.status = transition == .stop ? .stopping : .starting
            build.job.status = .running
            build.createdAt = Timestamp(date: .now)
            build.updatedAt = Timestamp(date: .now)
            return build
        }
        service.start = { id, _ in
            try await Task.sleep(for: .milliseconds(300))
            return next(try await lookup(id), .start)
        }
        service.stop = { id in
            let workspace = try await lookup(id)
            if scenario == .partial, workspace.name == "quota-api" {
                throw APIError.transport(code: NSURLErrorNotConnectedToInternet, description: "The Internet connection appears to be offline.")
            }
            try await Task.sleep(for: .milliseconds(300))
            return next(workspace, .stop)
        }
        service.delete = { id, _ in
            let workspace = try await lookup(id)
            if workspace.name == "quota-api", failsOnce.withLock({ fail in
                defer { fail = false }
                return fail
            }) {
                throw APIError.http(status: 403, response: APIErrorResponse(message: "Forbidden."), body: nil)
            }
            try await Task.sleep(for: scenario == .deleteCancel ? .seconds(7) : .milliseconds(400))
            _ = removed.withLock { $0.insert(id) }
            var build = next(workspace, .delete)
            build.status = .deleting
            return build
        }
        // The stop never finishes while the batch runs.
        service.build = { _, _, _ in
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        }
        service.changeVersion = { id, _ in
            let workspace = try await lookup(id)
            switch (scenario, workspace.name) {
            case (.running, "gpu-sandbox"):
                try await Task.sleep(for: .seconds(3600))
            case (.partial, "legacy-auth"):
                throw APIError.http(
                    status: 500,
                    response: APIErrorResponse(message: "Internal error creating workspace build.", detail: "provisioner job queue is full"),
                    body: nil
                )
            default:
                try await Task.sleep(for: .milliseconds(300))
            }
            return next(workspace, .start)
        }
        service.setFavorite = { _, _ in try await Task.sleep(for: .milliseconds(300)) }
        service.templateVersion = { id in TemplateVersion(id: id, name: "v12", message: "") }
    }

    @MainActor
    func run(_ batch: WorkspaceBatchModel) async {
        for _ in 0..<100 where batch.list.workspaces == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(300))
        let ids = Dictionary(uniqueKeysWithValues: (batch.list.workspaces ?? []).map { ($0.name, $0.id) })
        func check(_ names: [String]) {
            batch.begin()
            batch.setSelection(Set(names.compactMap { ids[$0] }))
        }
        switch scenario {
        case .entry:
            break
        case .select:
            batch.begin(selecting: ids["coder-dev-jordan"])
        case .selectAll:
            batch.begin()
            batch.toggleSelectAll()
        case .deleteReview, .deleteResources, .deleteRetry:
            check(["coder-dev-jordan", "quota-api", "docs-preview"])
            batch.perform(.delete)
            if scenario == .deleteResources {
                if let warning = batch.deleteReview { batch.proceedDelete(warning) }
                if let names = batch.deleteReview { batch.proceedDelete(names) }
            }
        case .deleteCancel:
            batch.begin()
            batch.toggleSelectAll()
            batch.perform(.delete)
        case .stopConfirm:
            batch.begin()
            batch.toggleSelectAll()
            batch.perform(.stop)
        case .updateReview:
            batch.begin()
            batch.toggleSelectAll()
            batch.perform(.update)
        case .updateRunningAck:
            check(["coder-dev-jordan", "quota-api", "gpu-sandbox", "scratch"])
            batch.perform(.update)
            batch.acknowledgesRisks = true
        case .upToDate:
            check(["coder-dev-jordan"])
            batch.perform(.update)
        case .running, .partial:
            check(["quota-api", "gpu-sandbox", "legacy-auth"])
            batch.perform(.update)
            batch.acknowledgesRisks = true
            batch.confirmUpdate()
        }
    }
}
#endif
