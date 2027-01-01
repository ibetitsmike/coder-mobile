import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import PortsFeature
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Workspace offline")
struct WorkspaceOfflineTests {
    func harness(_ workspace: Workspace, service: WorkspacesService) -> (WorkspaceActionsModel, WorkspaceDetailModel) {
        let actions = WorkspaceActionsModel(
            cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false, sleep: { _ in }
        )
        let detail = WorkspaceDetailModel(
            ownerName: workspace.ownerName, workspaceName: workspace.name, actions: actions, service: service, canUseAgents: false, portPreferences: .inMemory()
        )
        return (actions, detail)
    }

    @Test("Offline offers no actions")
    func offlineOffersNoActions() throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = .running }
        let (actions, _) = harness(workspace, service: stubService(workspace, log: CallLog()))
        #expect(!actions.items(for: workspace, surface: .list).isEmpty)
        #expect(!actions.items(for: workspace, surface: .detail).isEmpty)
        #expect(actions.canDelete(workspace))
        actions.isServerUnreachable = { true }
        #expect(actions.items(for: workspace, surface: .list).isEmpty)
        #expect(actions.items(for: workspace, surface: .detail).isEmpty)
        #expect(actions.inlineAction(for: workspace) == nil)
        #expect(!actions.canDelete(workspace))
    }

    @Test("An open question sends nothing")
    func anOpenQuestionSendsNothing() throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = .running }
        let log = CallLog()
        let (actions, _) = harness(workspace, service: stubService(workspace, log: log))
        actions.perform(.stop, on: workspace, surface: .list)
        let confirmation = try #require(actions.confirmation)
        #expect(log.calls.isEmpty)
        actions.isServerUnreachable = { true }
        actions.confirm(confirmation)
        #expect(log.calls.isEmpty)
        #expect(actions.toast?.text == "You're offline")
        #expect(actions.toast?.style == .error)
    }

    @Test("Offline the page shows the list's row")
    func offlineThePageShowsTheListsRow() async throws {
        let workspace = try Fixture.workspace()
        let confirmedAt = Date(timeIntervalSince1970: 1)
        let service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in throw APIError.transport(code: -1009, description: "") }
        )
        let (actions, detail) = harness(workspace, service: service)
        actions.isServerUnreachable = { true }
        actions.listed = { _, _ in (workspace: workspace, confirmedAt: confirmedAt) }
        detail.start()
        detail.showListed()
        await until { detail.workspace != nil }
        #expect(detail.workspace?.id == workspace.id)
        #expect(detail.shownConfirmedAt == confirmedAt)
        detail.stop()
        let reopened = WorkspaceDetailModel(
            ownerName: workspace.ownerName, workspaceName: workspace.name, actions: actions, service: service, canUseAgents: false, portPreferences: .inMemory()
        )
        reopened.start()
        #expect(reopened.shownConfirmedAt == confirmedAt)
    }

    @Test("Online the page does not take the row")
    func onlineThePageDoesNotTakeTheRow() async throws {
        let workspace = try Fixture.workspace()
        let service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in
                try await Task.sleep(for: .seconds(3600))
                return workspace
            }
        )
        let (actions, detail) = harness(workspace, service: service)
        actions.isServerUnreachable = { false }
        actions.listed = { _, _ in (workspace: workspace, confirmedAt: Date(timeIntervalSince1970: 1)) }
        detail.start()
        detail.showListed()
        #expect(detail.workspace == nil)
        detail.cache.cancel(.key(detail.key))
        detail.stop()
    }

    @Test("An answer replaces the row")
    func anAnswerReplacesTheRow() async throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = .running }
        let server = ServerWorkspace(workspace)
        let service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in
                if server.workspace.latestBuild.status == .running {
                    throw APIError.transport(code: -1009, description: "")
                }
                return server.workspace
            }
        )
        let (actions, detail) = harness(workspace, service: service)
        let confirmedAt = Date(timeIntervalSince1970: 1)
        actions.isServerUnreachable = { true }
        actions.listed = { _, _ in (workspace: workspace, confirmedAt: confirmedAt) }
        detail.start()
        detail.showListed()
        #expect(detail.workspace?.id == workspace.id)
        var stopped = workspace
        stopped.latestBuild.status = .stopped
        server.record(stopped.latestBuild)
        await detail.refresh()
        #expect(detail.workspace?.latestBuild.status == .stopped)
        #expect(detail.shownConfirmedAt != confirmedAt)
    }
}
