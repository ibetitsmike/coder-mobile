import Testing
@testable import AgentsFeature

@Suite("Chat list separators around the open chat")
struct ListSeparatorTests {
    let ids = ["a", "b", "c", "d"]

    @Test("Without an open chat every row but the last has a separator")
    func noSelection() {
        #expect(AgentsListView.separatedRowIDs(ids, active: nil) == ["a", "b", "c"])
    }

    @Test("A row in the middle loses its own separator and the one above it")
    func middle() {
        #expect(AgentsListView.separatedRowIDs(ids, active: "c") == ["a"])
    }

    @Test("The first and last rows touch only one neighbor")
    func ends() {
        #expect(AgentsListView.separatedRowIDs(ids, active: "a") == ["b", "c"])
        #expect(AgentsListView.separatedRowIDs(ids, active: "d") == ["a", "b"])
    }

    @Test("A single row and a selection in another section draw as usual")
    func otherCases() {
        #expect(AgentsListView.separatedRowIDs(["a"], active: "a").isEmpty)
        #expect(AgentsListView.separatedRowIDs(ids, active: "z") == ["a", "b", "c"])
    }

    @Test("Expanded sub-agents count as rows in display order")
    func children() {
        // "b" is expanded with children "b1" and "b2".
        let shown = ["a", "b", "b1", "b2", "c"]
        #expect(AgentsListView.separatedRowIDs(shown, active: "b1") == ["a", "b2"])
        #expect(AgentsListView.separatedRowIDs(shown, active: "b") == ["b1", "b2"])
    }
}
