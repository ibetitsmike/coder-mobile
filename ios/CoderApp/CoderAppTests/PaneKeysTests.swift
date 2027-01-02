import Testing
@testable import CoderApp

@MainActor
struct PaneKeysTests {
    @Test func aPanelAtFullSizeLeavesTheChatOutOfTheTabKey() {
        #expect(PaneKeys.panes(hasSidebar: true, hasContent: true, hasInspector: true) == [.sidebar, .content, .inspector])
        #expect(PaneKeys.panes(hasSidebar: true, hasContent: false, hasInspector: true) == [.sidebar, .inspector])
        #expect(PaneKeys.panes(hasSidebar: false, hasContent: false, hasInspector: true) == [.inspector])
    }
}
