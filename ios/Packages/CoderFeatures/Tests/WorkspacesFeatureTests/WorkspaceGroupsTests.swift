@testable import WorkspacesFeature
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing

@MainActor
@Suite("Workspace groups of the phone (DECISIONS O19)")
struct WorkspaceGroupsTests {
    @Test("Running, Failed, Stopped in that order; what neither runs nor failed is Stopped")
    func order() throws {
        let statuses: [WorkspaceStatus] = [.stopped, .deleting, .running, .failed, .starting, .canceled, .pending, .stopping]
        let workspaces = try statuses.map { status in
            try Fixture.workspace {
                $0.id = "\(status)"
                $0.latestBuild.status = status
            }
        }
        let groups = WorkspacesListModel.groups(workspaces)
        #expect(groups.map(\.segment) == [.running, .failed, .stopped])
        #expect(groups.map { $0.workspaces.map(\.id) } == [
            ["running", "starting", "pending"], ["failed"], ["stopped", "deleting", "canceled", "stopping"],
        ])
        #expect(WorkspacesListModel.groups([workspaces[3]]).map(\.segment) == [.failed])
        // The arrow keys follow the groups on screen, and the answer's order without them.
        #expect(WorkspacesListModel.inShownOrder(workspaces, isGrouped: true).map(\.id) == groups.flatMap { $0.workspaces.map(\.id) })
        #expect(WorkspacesListModel.inShownOrder(workspaces, isGrouped: false).map(\.id) == workspaces.map(\.id))
    }
}
