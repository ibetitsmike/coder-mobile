import CoderModels
import FileScripts
import Foundation

public struct FilesRequest: Identifiable {
    public let id = UUID()
    let model: FilesModel
    let isSupported: Bool

    init(model: FilesModel, isSupported: Bool) {
        self.model = model
        self.isSupported = isSupported
    }
}

extension WorkspaceActionsModel {
    public func openFiles(_ workspace: Workspace, agent: WorkspaceAgent) {
        guard let connector = fileConnector?() else { return }
        let script = try! FileScripts.browse()
        let changeScript = try! FileScripts.change()
        let workspaceFiles = WorkspaceFiles {
            FileSession(connector: connector, agentID: agent.id, script: script)
        }
        let changes = FileChanges {
            FileSession(connector: connector, agentID: agent.id, script: changeScript)
        }
        let service = service
        let beginBackgroundTask = backgroundTask
        let model = FilesModel(
            title: workspace.name,
            files: workspaceFiles,
            changes: changes,
            workspaceID: workspace.id,
            agentID: agent.id,
            agentName: agent.name,
            otherWorkspaceName: workspace.ownerID == currentUserID
                ? nil : workspace.deletionName(viewerID: currentUserID),
            backgroundTask: { beginBackgroundTask("Workspace files") },
            fileTransfers: fileTransfers,
            findBlock: { host in
                try await TransferBlock.find(
                    host: host,
                    templateID: workspace.templateID,
                    entitlements: service.entitlements,
                    template: service.template
                )
            }
        )
        files = FilesRequest(model: model, isSupported: agent.operatingSystem != "windows")
    }

    public var hasFiles: Bool { fileConnector != nil }
}
