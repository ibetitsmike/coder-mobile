import SwiftUI
import Testing
@testable import DesignKit

@Suite("Select popover")
struct SelectPopoverTests {
    private let sections = [
        SelectSection(id: "p1", title: "Anthropic", options: [
            SelectOption(id: "a", title: "Opus 5.5", searchText: "anthropic claude-opus opus 5.5"),
            SelectOption(id: "s", title: "Sonnet 5.5", searchText: "anthropic claude-sonnet sonnet 5.5 256k"),
        ]),
        SelectSection(id: "p2", title: "openai", options: [
            SelectOption(id: "o", title: "GPT-6", searchText: "openai gpt-6"),
        ]),
    ]

    @Test("Search trims and lowercases the query and drops empty sections")
    func search() {
        #expect(sections.filtered(by: " ").map(\.id) == ["p1", "p2"])
        #expect(sections.filtered(by: "OPENAI").flatMap(\.options).map(\.id) == ["o"])
        #expect(sections.filtered(by: " claude-son ").flatMap(\.options).map(\.id) == ["s"])
        #expect(sections.filtered(by: "nothing").isEmpty)
    }

    @Test("An option's search text defaults to its lowercased title")
    func defaultSearchText() {
        #expect(SelectOption(id: "x", title: "Dark Mode").searchText == "dark mode")
    }

    @Test("An option shows no pull request glyph unless given one, and one with a glyph still searches by its title")
    func pullRequestGlyph() {
        #expect(SelectOption(id: "x", title: "Dark Mode").pullRequest == nil)
        let merged = SelectOption(id: "pr", title: "PR #7", detail: "Fix the race", pullRequest: .merged)
        #expect(merged.pullRequest == .merged)
        #expect([SelectSection(id: "views", options: [merged])].filtered(by: "pr #7").flatMap(\.options) == [merged])
    }

    @MainActor @Test("A multiple selection checks every chosen row, stays open and opens at no row; a single one keeps its row")
    func multipleSelectionChecksEveryChosenRowAndStaysOpen() {
        let multiple = SelectPopover(sections: sections, selectedIDs: ["a", "o"], onSelect: { _ in }) { Text(verbatim: "IDEs") }
        #expect(multiple.selectedIDs == ["a", "o"])
        #expect(multiple.keepsOpen("s"))
        #expect(multiple.scrollTarget == nil)
        let single = SelectPopover(sections: sections, selectedID: "s", onSelect: { _ in }) { Text(verbatim: "Model") }
        #expect(single.selectedIDs == ["s"])
        #expect(!single.keepsOpen("a"))
        #expect(single.scrollTarget == "s")
    }
}
