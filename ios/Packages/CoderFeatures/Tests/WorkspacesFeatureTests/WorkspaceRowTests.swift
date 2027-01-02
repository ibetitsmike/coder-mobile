import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import WorkspacesFeature

@Suite("The row of a workspace")
struct WorkspaceRowTests {
    private func age(_ status: WorkspaceStatus, hours: Double) throws -> String? {
        let workspace = try Fixture.workspace { $0.latestBuild.status = status }
        return workspaceRowAge(workspace, now: workspace.lastUsedAt.date.addingTimeInterval(hours * 3_600))
    }

    @Test("Only a workspace that does not run says when it was used")
    func lastUse() throws {
        #expect(try age(.stopped, hours: 5) == "5hr")
        #expect(try age(.failed, hours: 72) == "3d")
        for status in [WorkspaceStatus.running, .starting, .stopping] { #expect(try age(status, hours: 5) == nil) }
        #expect(try age(.stopped, hours: 24 * 366 * 200) == "Never")
    }

    @Test("Dormant goes before outdated")
    func notes() throws {
        #expect(WorkspaceRowNote(try Fixture.workspace { $0.outdated = true }) == .outdated)
        #expect(WorkspaceRowNote(try Fixture.workspace { $0.outdated = false }) == nil)
        #expect(WorkspaceRowNote(try Fixture.workspace { $0.outdated = true; $0.dormantAt = $0.lastUsedAt }) == .dormancy(.dormant))
    }
}
