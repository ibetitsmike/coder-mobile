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
    /// patches the row in every cached list and returns the rollback, which
    /// leaves the other rows and whatever loaded meanwhile alone.
    public func setOptimisticWorkspaceListBuildStatus(
        workspaceID: String,
        status: WorkspaceStatus,
        transition: WorkspaceTransition
    ) -> () -> Void {
        typealias Pages = InfiniteData<WorkspacesResponse>
        /// Changes the row in one cached list and returns it as it was.
        func patch(_ key: QueryKey, _ change: (inout Workspace) -> Void) -> Workspace? {
            var original: Workspace?
            func patched(_ page: WorkspacesResponse) -> WorkspacesResponse {
                var page = page
                for index in page.workspaces.indices where page.workspaces[index].id == workspaceID {
                    original = original ?? page.workspaces[index]
                    change(&page.workspaces[index])
                }
                return page
            }
            if let data = data(key, as: Pages.self) {
                let next = Pages(pages: data.pages.map(patched), pageParams: data.pageParams)
                if original != nil { setData(key, as: Pages.self) { _ in next } }
            } else if let data = data(key, as: WorkspacesResponse.self) {
                let next = patched(data)
                if original != nil { setData(key, as: WorkspacesResponse.self) { _ in next } }
            }
            return original
        }
        let originals = keys(matching: .workspaceLists).compactMap { key in
            patch(key) { workspace in
                workspace.latestBuild.status = status
                workspace.latestBuild.transition = transition
            }.map { (key, $0.latestBuild) }
        }
        return {
            for (key, build) in originals {
                _ = patch(key) { workspace in
                    // A list that loaded since then knows better.
                    guard workspace.latestBuild.id == build.id, workspace.latestBuild.status == status,
                          workspace.latestBuild.transition == transition else { return }
                    workspace.latestBuild.status = build.status
                    workspace.latestBuild.transition = build.transition
                }
            }
        }
    }

    /// Writes a workspace the server returned into the page's key, as the
    /// watch stream (`WorkspacePage.tsx:55-58`) and `activate` (`queries/workspaces.ts:442-454`) do.
    public func setWorkspace(_ workspace: Workspace) {
        setData(.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name), as: Workspace.self) { _ in workspace }
    }

    /// Changes the page's workspace where it stands, so that a build the watch
    /// stream wrote stays. Falls back to `workspace` when nothing is cached.
    public func patchWorkspace(_ workspace: Workspace, _ change: (inout Workspace) -> Void) {
        setData(.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name), as: Workspace.self) { current in
            var next = current.flatMap { $0.id == workspace.id ? $0 : nil } ?? workspace
            change(&next)
            return next
        }
    }
}
