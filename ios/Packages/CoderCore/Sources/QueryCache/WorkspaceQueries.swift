import CoderModels
import Foundation

// The cache writes of `site/src/api/queries/workspaces.ts` (docs/08 section 3.3).
extension QueryCache {
    /// `invalidateWorkspaceListQueries` (`queries/workspaces.ts:253-258`).
    public func invalidateWorkspaceListQueries() { invalidate(.workspaceLists) }

    /// `updateWorkspaceBuild` (`queries/workspaces.ts:456-483`): a build the
    /// server returned replaces `latest_build` of the cached workspace when it
    /// is newer than what the watch stream may have written, then the build
    /// history refetches.
    public func updateWorkspaceBuild(_ build: WorkspaceBuild) {
        let key = QueryKey.workspaceByOwnerAndName(owner: build.workspaceOwnerName, name: build.workspaceName)
        guard let previous = data(key, as: Workspace.self) else { return }
        if build.updatedAt > previous.latestBuild.updatedAt {
            setData(key, as: Workspace.self) { current in
                guard var workspace = current else { return nil }
                workspace.latestBuild = build
                return workspace
            }
        }
        invalidate(.workspaceBuilds(workspaceID: build.workspaceID))
    }

    /// `setOptimisticWorkspaceListBuildStatus` (`queries/workspaces.ts:266-298`):
    /// patches the row in every cached list and returns the rollback.
    public func setOptimisticWorkspaceListBuildStatus(
        workspaceID: String,
        status: WorkspaceStatus,
        transition: WorkspaceTransition
    ) -> () -> Void {
        typealias Pages = InfiniteData<WorkspacesResponse>
        func patched(_ page: WorkspacesResponse) -> WorkspacesResponse {
            var page = page
            page.workspaces = page.workspaces.map { workspace in
                guard workspace.id == workspaceID else { return workspace }
                var patched = workspace
                patched.latestBuild.status = status
                patched.latestBuild.transition = transition
                return patched
            }
            return page
        }
        var previousPages: [(QueryKey, Pages)] = []
        var previousLists: [(QueryKey, WorkspacesResponse)] = []
        for key in keys(matching: .workspaceLists) {
            if let data = data(key, as: Pages.self) {
                previousPages.append((key, data))
                var next = data
                next.pages = data.pages.map(patched)
                setData(key, as: Pages.self) { _ in next }
            } else if let data = data(key, as: WorkspacesResponse.self) {
                previousLists.append((key, data))
                setData(key, as: WorkspacesResponse.self) { _ in patched(data) }
            }
        }
        return { [weak self] in
            for (key, data) in previousPages {
                self?.setData(key, as: Pages.self) { _ in data }
            }
            for (key, data) in previousLists {
                self?.setData(key, as: WorkspacesResponse.self) { _ in data }
            }
        }
    }

    /// Writes a workspace the server returned into the page's key, as the
    /// watch stream (`WorkspacePage.tsx:55-58`) and `activate` (`queries/workspaces.ts:442-454`) do.
    public func setWorkspace(_ workspace: Workspace) {
        setData(.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name), as: Workspace.self) { _ in workspace }
    }
}
