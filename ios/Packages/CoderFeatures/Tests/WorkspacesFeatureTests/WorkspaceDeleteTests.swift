import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Delete one workspace")
struct WorkspaceDeleteTests {
    private let cache = QueryCache()
    private let log = CallLog()

    private func model(_ workspace: Workspace, edit: (inout WorkspacesService) -> Void = { _ in }) -> WorkspaceActionsModel {
        var service = stubService(workspace, log: log)
        edit(&service)
        return WorkspaceActionsModel(
            cache: cache, service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false,
            currentUserID: workspace.ownerID, sleep: { _ in }
        )
    }

    private func settle(_ actions: WorkspaceActionsModel, _ workspace: Workspace) async throws {
        for _ in 0..<400 where actions.inFlight[workspace.id] != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(actions.inFlight[workspace.id] == nil)
    }

    private func allowOrphan(_ workspace: Workspace, _ allowed: Bool = true) {
        cache.setData(.workspacePermissions(workspaceID: workspace.id), as: AuthorizationResponse.self) { _ in
            [AuthorizationRequest.WorkspacePermission.deleteFailedWorkspace: allowed]
        }
    }

    @Test("Offered without an active build, also when dormant", arguments: [
        (.running, true), (.stopped, true), (.failed, true), (.canceled, true), (.pending, false), (.starting, false),
        (.stopping, false), (.canceling, false), (.deleting, false), (.deleted, false),
    ] as [(WorkspaceStatus, Bool)])
    func offered(status: WorkspaceStatus, expected: Bool) throws {
        for dormant in [false, true] {
            let workspace = try Fixture.workspace {
                $0.latestBuild.status = status
                $0.dormantAt = dormant ? $0.createdAt : nil
            }
            let actions = model(workspace)
            #expect(actions.canDelete(workspace) == expected)
            actions.perform(.delete, on: workspace, surface: .list)
            #expect((actions.deletePrompt != nil) == expected)
        }
    }

    @Test("Only the exact name sends the build, which shows at once", arguments: [WorkspaceActionSurface.list, .detail])
    func typedName(surface: WorkspaceActionSurface) async throws {
        let workspace = try Fixture.workspace()
        cache.setWorkspace(workspace)
        let actions = model(workspace)
        actions.perform(.delete, on: workspace, surface: surface)
        let prompt = try #require(actions.deletePrompt)
        for wrong in ["", workspace.name + " ", workspace.name.uppercased()] {
            actions.confirmDelete(prompt, typedName: wrong, orphan: false)
        }
        #expect(actions.deletePrompt == prompt)
        #expect(log.calls.isEmpty)

        actions.confirmDelete(prompt, typedName: workspace.name, orphan: false)
        #expect(actions.deletePrompt == nil)
        #expect(!actions.canDelete(workspace))
        actions.confirmDelete(prompt, typedName: workspace.name, orphan: false)
        try await settle(actions, workspace)
        #expect(log.calls == ["delete \(workspace.id) orphan=false"])
        let key = QueryKey.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name)
        #expect(cache.data(key, as: Workspace.self)?.latestBuild.transition == .delete)
    }

    @Test("Another user's workspace needs its owner's name too")
    func otherOwner() async throws {
        let workspace = try Fixture.workspace()
        cache.setWorkspace(workspace)
        let actions = model(workspace)
        actions.currentUserID = "someone-else"
        actions.perform(.delete, on: workspace, surface: .list)
        let prompt = try #require(actions.deletePrompt)
        actions.confirmDelete(prompt, typedName: workspace.name, orphan: false)
        #expect(actions.deletePrompt == prompt)
        actions.confirmDelete(prompt, typedName: "\(workspace.ownerName)/\(workspace.name)", orphan: false)
        #expect(actions.deletePrompt == nil)
        try await settle(actions, workspace)
        #expect(log.calls == ["delete \(workspace.id) orphan=false"])
    }

    @Test("Orphan needs a failed or canceled build and deleteFailedWorkspace", arguments: [
        (.failed, true, true), (.canceled, true, true), (.failed, false, false), (.stopped, true, false),
    ] as [(WorkspaceStatus, Bool, Bool)])
    func orphan(status: WorkspaceStatus, allowed: Bool, expected: Bool) async throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = status }
        let actions = model(workspace)
        #expect(!actions.canOrphan(workspace))
        allowOrphan(workspace, allowed)
        #expect(actions.canOrphan(workspace) == expected)
        actions.perform(.delete, on: workspace, surface: .list)
        actions.confirmDelete(try #require(actions.deletePrompt), typedName: workspace.name, orphan: true)
        try await settle(actions, workspace)
        #expect(log.calls == ["delete \(workspace.id) orphan=\(expected)"])
    }

    @Test("A row's dialog loads the permissions only when orphaning is possible")
    func loadsPermissions() async throws {
        let failed = try Fixture.workspace { $0.latestBuild.status = .failed }
        let log = log
        let actions = model(failed) { service in
            service.permissions = { _ in
                log.append("permissions")
                return [AuthorizationRequest.WorkspacePermission.deleteFailedWorkspace: true]
            }
        }
        var stopped = failed
        stopped.latestBuild.status = .stopped
        await actions.observeDeletePermissions(stopped)
        #expect(log.calls.isEmpty)

        let task = Task { await actions.observeDeletePermissions(failed) }
        defer { task.cancel() }
        for _ in 0..<400 where !actions.canOrphan(failed) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(actions.canOrphan(failed))
        #expect(log.calls == ["permissions"])
    }

    @Test("A 400 opens the delete error dialog, anything else toasts, and Delete is offered again")
    func failures() async throws {
        let workspace = try Fixture.workspace()
        for status in [400, 403] {
            let actions = model(workspace) { service in
                service.delete = { _, _ in
                    throw APIError.http(status: status, response: APIErrorResponse(message: "Refused.", detail: "why"), body: nil)
                }
            }
            actions.perform(.delete, on: workspace, surface: .list)
            actions.confirmDelete(try #require(actions.deletePrompt), typedName: workspace.name, orphan: false)
            try await settle(actions, workspace)
            #expect(actions.canDelete(workspace))
            if status == 400 {
                #expect(actions.buildError?.title == "Error deleting workspace")
                #expect(actions.buildError?.lines == ["Message: Refused."])
                #expect(actions.toast == nil)
            } else {
                #expect(actions.buildError == nil)
                #expect(actions.toast?.text == "Refused.")
            }
        }

        let offline = model(workspace) { $0.delete = { _, _ in throw CocoaError(.fileNoSuchFile) } }
        offline.perform(.delete, on: workspace, surface: .detail)
        offline.confirmDelete(try #require(offline.deletePrompt), typedName: workspace.name, orphan: false)
        try await settle(offline, workspace)
        #expect(offline.toast?.text == "Failed to delete workspace \"\(workspace.name)\".")
    }
}
