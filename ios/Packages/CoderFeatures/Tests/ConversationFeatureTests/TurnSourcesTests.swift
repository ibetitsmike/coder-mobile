import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The sources half of `getTurnPillsByRow`, `getBlockSources`
/// (`workingBlockGrouping.test.ts:1921-2062`) and `getSourceDisplay`.
@Suite("Turn sources")
struct TurnSourcesTests {
    let fx = WorkingFixture()
    private let options = TurnPillOptions(hidesAttachmentRows: true)
    private let goPage = SourceLink(url: "https://go.example.com", title: "Go")

    private func search(_ id: String, url: String = "https://go.example.com", title: String = "Go") -> [ChatMessagePart] {
        [
            fx.searchCall(id),
            .source(ChatSourcePart(url: url, toolCallID: id, title: title)),
            fx.searchResult(id),
        ]
    }

    private func blockSources(_ layout: GroupedLayout) -> [SourceLink] {
        let byRow = turnSourcesByRow(layout.rows, options: options)
        return layout.blocks.flatMap { blockTurnSources($0, rows: layout.rows, turnSourcesByRow: byRow) }
    }

    @Test("assigns citations to the block only when the message ends inside it")
    func blockSourcesOnlyWhenMessageEndsInside() {
        let sourcesOnly = fx.group([fx.user("Sources?"), fx.message(.assistant, [fx.citation])])
        #expect(blockSources(sourcesOnly) == [goPage])

        let withAnswer = fx.group([
            fx.user("Sources?"),
            fx.message(.assistant, [fx.citation, fx.text("See the Go docs.")]),
        ])
        #expect(blockSources(withAnswer).isEmpty)
    }

    @Test("collects deduplicated citations on the final answer, a titled one replacing a URL-only one")
    func collectsOnFinalAnswer() {
        let messages = [
            fx.user("Research Go"),
            fx.message(.assistant, search("search-1")),
            fx.message(.assistant, [fx.mockAttachment, fx.source(goPage.url, goPage.url)]),
            fx.message(.assistant, [fx.citation, fx.text("Here is the answer.")]),
        ]
        let rows = fx.group(messages).rows
        #expect(turnSourcesByRow(rows, options: options) == ["message:\(messages[3].id)": [goPage]])
    }

    @Test("does not add uncited search results to the turn's sources")
    func uncitedSearchResults() {
        let rows = fx.group([
            fx.user("Research Go"),
            fx.message(.assistant, search("search-1")),
            fx.message(.assistant, [fx.text("Here is the answer.")]),
        ]).rows
        #expect(turnSourcesByRow(rows, options: options).isEmpty)
    }

    @Test("keeps sources within their user turn and waits for the active turn to finish")
    func keepsSourcesWithinTurn() {
        let rust = SourceLink(url: "https://rust.example.com", title: "Rust")
        let messages = [
            fx.user("Research Go"),
            fx.message(.assistant, [fx.citation]),
            fx.message(.assistant, [fx.text("Go answer.")]),
            fx.user("Research Rust"),
            fx.message(.assistant, search("search-2", url: rust.url, title: rust.title)),
            fx.message(.assistant, [fx.source(rust.url, rust.title), fx.text("Rust answer.")]),
        ]
        let rows = fx.group(messages).rows
        let goKey = "message:\(messages[2].id)"
        #expect(turnSourcesByRow(rows, options: options) == [goKey: [goPage], "message:\(messages[5].id)": [rust]])
        var active = options
        active.isChatActive = true
        #expect(turnSourcesByRow(rows, options: active) == [goKey: [goPage]])
    }

    @Test("getSourceDisplay labels by title, else host and path, and links only http and https")
    func sourceDisplay() {
        let titled = SourceDisplay(SourceLink(url: "https://go.dev/doc/", title: "Go docs"))
        #expect(titled.label == "Go docs")
        #expect(titled.link == URL(string: "https://go.dev/doc/"))
        #expect(titled.subtitle == "go.dev")

        #expect(SourceDisplay(SourceLink(url: "https://go.dev/doc/", title: "")).label == "go.dev/doc/")
        #expect(SourceDisplay(SourceLink(url: "https://go.dev/", title: "")).label == "go.dev")

        let file = SourceDisplay(SourceLink(url: "file:///etc/hosts", title: "Hosts"))
        #expect(file.link == nil)
        #expect(file.subtitle == "file:///etc/hosts")
        #expect(SourceDisplay(SourceLink(url: "not a url", title: "")).label == "not a url")
    }

    @Test("A web_search card's found pages link to their pages")
    func foundPagesLink() throws {
        let tool = MergedTool(
            id: "s1", name: "web_search", args: .object(["query": .string("Go")]), result: .object([:]),
            isError: false, status: .completed, providerExecuted: true,
            foundPages: [goPage, SourceLink(url: "ftp://files.example.com/a", title: "")]
        )
        let card = try #require(presentTool(tool))
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.title) == ["Go", "Go", "files.example.com/a"])
        #expect(rows.map(\.link) == [nil, URL(string: "https://go.example.com").map(ToolRowLink.page), nil])
        #expect(rows.map(\.detail) == [nil, "go.example.com", "ftp://files.example.com/a"])
    }
}
