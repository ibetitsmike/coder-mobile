import Testing
@testable import WorkspacesFeature

@Suite struct WorkspaceFilterMenuTests {
    @Test func menuOptionsIncludeUniqueNamesAndCurrentValue() {
        let names = ["b", "a", "b"]
        #expect(WorkspaceFilterSheet.menuOptions(names, current: nil) == [nil, "b", "a"])
        #expect(WorkspaceFilterSheet.menuOptions(names, current: "a") == [nil, "b", "a"])
        #expect(WorkspaceFilterSheet.menuOptions(names, current: "c") == [nil, "b", "a", "c"])
        #expect(WorkspaceFilterSheet.menuOptions([], current: "c") == [nil, "c"])
    }
}
