import CoderModels
@testable import PanelFeature
import Testing

@MainActor
struct PanelPagesTests {
    @Test func choosingTheShownTabAgainLeavesItsPage() {
        let (model, _) = makePanel(runsWatch: false)
        model.choose(.summary)
        model.overviewPage = .branches
        model.choose(.summary)
        #expect(model.overviewPage == nil)
        model.choose(.git)
        model.git.openFile = "runner.go"
        model.choose(.git)
        #expect(model.git.openFile == nil)
    }

    @Test func anotherTabKeepsThePages() {
        let (model, _) = makePanel(runsWatch: false)
        model.choose(.summary)
        model.overviewPage = .subagents
        model.choose(.git)
        model.git.openFile = "runner.go"
        model.choose(.summary)
        #expect(model.overviewPage == .subagents)
        #expect(model.git.openFile == "runner.go")
        model.leavePages()
        #expect(model.overviewPage == nil)
        #expect(model.git.openFile == nil)
    }

    @Test func aRowOfOverviewOpensTheListOfItsView() {
        let refs = [
            diffStatus(branch: "one", prNumber: 1, state: "open", extra: ["additions": 42, "deletions": 7]),
            diffStatus(branch: "two", prNumber: 2, state: "merged", extra: ["additions": 3, "deletions": 1]),
        ]
        let (model, _) = makePanel(chatExtra: ["diff_status": refs[0], "diff_statuses": refs], runsWatch: false)
        model.choose(.summary)
        model.git.openFile = "runner.go"
        #expect(model.git.activeStats.additions == 42)
        let rows = OverviewRows(panel: model, conversation: nil, automations: nil, onOpenChat: nil, showsDeploymentLinks: true)
        let second = rows.overview.branches.rows[1]
        rows.showGit(.remote(refID: second.id))
        #expect(model.tab == .git)
        #expect(model.git.openFile == nil)
        #expect(model.git.activeStats.additions == 3)
        #expect(model.git.activeStats.deletions == 1)
    }
}
