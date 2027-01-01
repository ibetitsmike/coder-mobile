import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import PortsFeature
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Workspace build failed alert (Workspace.tsx:191-193, WorkspaceBuildFailedAlert.tsx)")
struct BuildFailedAlertTests {
    private func detail(_ workspace: Workspace, service: WorkspacesService) -> WorkspaceDetailModel {
        let cache = QueryCache()
        let actions = WorkspaceActionsModel(cache: cache, service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false, sleep: { _ in })
        let model = WorkspaceDetailModel(ownerName: workspace.ownerName, workspaceName: workspace.name, actions: actions, service: service, canUseAgents: true, portPreferences: .inMemory())
        cache.setData(model.key, as: Workspace.self) { _ in workspace }
        return model
    }

    private func service(log: CallLog = CallLog(), fails: Bool = false) throws -> WorkspacesService {
        let workspace = try Fixture.workspace()
        return WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in workspace },
            reportBuildDebugClick: { buildID, clickID in
                log.append("\(buildID) \(clickID)")
                if fails { throw URLError(.badServerResponse) }
            }
        )
    }

    @Test("The alert follows job.error alone: any non-empty error, whatever the build status")
    func condition() throws {
        let service = try service()
        let cases: [(String?, WorkspaceStatus, String?)] = [
            (nil, .failed, nil),
            ("", .failed, nil),
            ("terraform plan: exit status 1", .failed, "terraform plan: exit status 1"),
            ("canceled", .canceled, "canceled"),
            ("left over", .running, "left over"),
        ]
        for (error, status, expected) in cases {
            let workspace = try Fixture.workspace {
                $0.latestBuild.job.error = error
                $0.latestBuild.status = status
            }
            #expect(detail(workspace, service: service).buildError == expected)
        }
    }

    @Test("Debug with Coder Agents needs the experiment and the chat create permission")
    func gate() {
        #expect(WorkspaceDetailModel.canDebugBuilds(experiments: [.enableAIWorkspaceDebug], canCreateChat: true))
        #expect(!WorkspaceDetailModel.canDebugBuilds(experiments: [.enableAIWorkspaceDebug], canCreateChat: false))
        #expect(!WorkspaceDetailModel.canDebugBuilds(experiments: [.enableAIWorkspaceDebug], canCreateChat: nil))
        #expect(!WorkspaceDetailModel.canDebugBuilds(experiments: [.chatVirtualDesktop], canCreateChat: true))
        #expect(!WorkspaceDetailModel.canDebugBuilds(experiments: [], canCreateChat: true))
    }

    @Test("Each tap posts its own lowercase click ID for the build, and a failure stays silent")
    func clickTelemetry() async throws {
        let log = CallLog()
        let workspace = try Fixture.workspace { $0.latestBuild.job.error = "boom" }
        let model = detail(workspace, service: try service(log: log, fails: true))
        model.reportDebugClick(workspace.latestBuild)
        model.reportDebugClick(workspace.latestBuild)
        await until { log.calls.count == 2 }
        let ids = log.calls.map { $0.split(separator: " ") }
        #expect(ids.allSatisfy { $0.first.map(String.init) == workspace.latestBuild.id })
        let clickIDs = ids.compactMap { $0.last.map(String.init) }
        #expect(Set(clickIDs).count == 2)
        #expect(clickIDs.allSatisfy { UUID(uuidString: $0) != nil && $0 == $0.lowercased() })
        #expect(model.actions.toast == nil)
    }
}
