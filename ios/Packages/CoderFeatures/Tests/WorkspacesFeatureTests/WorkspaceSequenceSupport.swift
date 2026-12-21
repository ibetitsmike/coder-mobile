import Foundation
import QueryCache
@testable import WorkspacesFeature

@MainActor
func makeActions(_ service: WorkspacesService, registry: WorkspaceSequenceRegistry, currentUserID: String = "") -> WorkspaceActionsModel {
    WorkspaceActionsModel(
        cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false,
        currentUserID: currentUserID, registry: registry, sleep: { _ in }
    )
}

func requestedAfter(_ entry: PendingWorkspaceSequence?) -> Int? {
    entry?.afterBuildNumber
}
