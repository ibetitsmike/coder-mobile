import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import QueryCache

@MainActor
@Suite("Workspace cache writes")
struct WorkspaceQueriesTests {
    func workspaces() throws -> WorkspacesResponse {
        try Fixture.decode(WorkspacesResponse.self, "workspaces-owner-me", "captured-local")
    }

    @Test("a newer returned build replaces latest_build; an older one does not")
    func updateWorkspaceBuild() throws {
        let cache = QueryCache()
        let workspace = try workspaces().workspaces[0]
        let key = QueryKey.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name)
        cache.setData(key, as: Workspace.self) { _ in workspace }

        var older = workspace.latestBuild
        older.id = "older"
        older.updatedAt = Timestamp(date: workspace.latestBuild.updatedAt.date.addingTimeInterval(-60))
        cache.updateWorkspaceBuild(older)
        #expect(cache.data(key, as: Workspace.self)?.latestBuild.id == workspace.latestBuild.id)

        var newer = workspace.latestBuild
        newer.id = "newer"
        newer.status = .stopping
        newer.updatedAt = Timestamp(date: workspace.latestBuild.updatedAt.date.addingTimeInterval(60))
        cache.updateWorkspaceBuild(newer)
        #expect(cache.data(key, as: Workspace.self)?.latestBuild.id == "newer")
        #expect(cache.data(key, as: Workspace.self)?.latestBuild.status == .stopping)
    }

    @Test("optimistic list status patches every list and rolls back")
    func optimisticListStatus() throws {
        let cache = QueryCache()
        let response = try workspaces()
        let target = response.workspaces[1]
        let pages = InfiniteData(pages: [response], pageParams: [0])
        cache.setData(.workspaces(q: "user:me"), as: InfiniteData<WorkspacesResponse>.self) { _ in pages }
        cache.setData(.workspaces(q: "status:running"), as: InfiniteData<WorkspacesResponse>.self) { _ in pages }
        cache.setData(.workspacesAll(q: "owner:me"), as: WorkspacesResponse.self) { _ in response }
        func rows() -> [Workspace?] {
            cache.keys(matching: .workspaceLists).map { key in
                let list = cache.data(key, as: InfiniteData<WorkspacesResponse>.self)?.pages[0]
                    ?? cache.data(key, as: WorkspacesResponse.self)
                return list?.workspaces.first { $0.id == target.id }
            }
        }

        let rollback = cache.setOptimisticWorkspaceListBuildStatus(workspaceID: target.id, status: .stopping, transition: .stop)
        #expect(rows().count == 3)
        for row in rows() {
            #expect(row?.latestBuild.status == .stopping)
            #expect(row?.latestBuild.transition == .stop)
        }
        rollback()
        for row in rows() {
            #expect(row?.latestBuild.status == target.latestBuild.status)
        }
    }

    @Test("the unpaged list and the tab's pages of the same q are separate entries")
    func unpagedListKeepsItsOwnEntry() throws {
        let cache = QueryCache()
        let response = try workspaces()
        let first = WorkspacesResponse(workspaces: Array(response.workspaces.prefix(1)), count: response.count)
        cache.setData(.workspaces(q: "owner:me"), as: InfiniteData<WorkspacesResponse>.self) { _ in
            InfiniteData(pages: [first], pageParams: [0])
        }
        cache.setData(.workspacesAll(q: "owner:me"), as: WorkspacesResponse.self) { _ in response }
        #expect(cache.data(.workspaces(q: "owner:me"), as: InfiniteData<WorkspacesResponse>.self)?.pages[0] == first)
        #expect(cache.data(.workspacesAll(q: "owner:me"), as: WorkspacesResponse.self) == response)
    }

    @Test("invalidating the workspace lists refetches the observed unpaged list")
    func invalidationReachesUnpagedList() async throws {
        let cache = QueryCache()
        let response = try workspaces()
        let log = FetchLog()
        let key = QueryKey.workspacesAll(q: "owner:me")
        cache.observe(QueryDefinition(key: key) {
            try await log.record(0)
            return response
        })
        await waitForCalls(log, 1)
        await settle(cache, key)
        cache.invalidateWorkspaceListQueries()
        await waitForCalls(log, 2)
        #expect(log.count == 2)
    }
}
