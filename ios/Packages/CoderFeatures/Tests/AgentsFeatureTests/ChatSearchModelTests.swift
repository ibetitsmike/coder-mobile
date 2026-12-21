@testable import AgentsFeature
import CoderModels
import Foundation
import QueryCache
import Testing

/// Records each search request and answers with one chat per call.
private final class SearchRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _queries: [String] = []
    var queries: [String] { lock.withLock { _queries } }
    func record(_ q: String) { lock.withLock { _queries.append(q) } }
}

@MainActor
@Suite("Chat search dialog (docs/06 section 4.2)")
struct ChatSearchModelTests {
    private func makeModel(
        recorder: SearchRecorder = SearchRecorder(),
        results: [Chat] = [],
        listChats: [Chat] = [],
        scopedTo projectID: String? = nil,
        filter: ChatQuickFilter = .all
    ) -> ChatSearchModel {
        let service = AgentsListService(
            chats: { _, _ in listChats },
            projects: { [] },
            organizations: { [] },
            models: { _ in decodeFixture(OrganizationChatModelsResponse.self, ["models": [], "providers": [], "unsupported_providers": []]) },
            watch: { AsyncStream { _ in } },
            search: { q, projectID in
                recorder.record(projectID.map { "\(q) in \($0)" } ?? q)
                return results
            }
        )
        let list = AgentsListModel(cache: QueryCache(), service: service, currentUserID: "me")
        if let projectID { list.selectScope(projectID, label: "Platform") }
        if filter != .all { list.selectQuickFilter(filter) }
        if !listChats.isEmpty { list.start() }
        // The debounce returns at once; tests wait on its task instead.
        return ChatSearchModel(list: list, sleep: { _ in })
    }

    private func chats(_ count: Int) -> [Chat] {
        (0..<count).map { decodeFixture(Chat.self, chatObject(id: "c\($0)", updatedAt: "2026-06-15T12:00:00Z")) }
    }

    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("Sidebar Find keeps the list filters and project, then leaves search when cleared")
    func sidebarFind() async {
        let recorder = SearchRecorder()
        let model = makeModel(recorder: recorder, results: chats(1), scopedTo: "p1", filter: .unread)
        model.setSidebarText("quota")
        await waitFor { model.results != nil }
        #expect(recorder.queries == [#"archived:false has_unread:true source:created_by_me search:"quota" in p1"#])
        model.setSidebarText("")
        #expect(!model.hasActiveSearch)
        #expect(model.results == nil)
    }

    @Test("A scoped list searches its project, or every chat on request (SPEC 8.3)")
    func scopedSearch() async {
        let recorder = SearchRecorder()
        let model = makeModel(recorder: recorder, results: chats(1), scopedTo: "p1")
        #expect(model.scopeLabel == "Platform")
        model.setText("quota")
        await waitFor { model.results != nil }
        model.searchesAllChats = true
        await waitFor { recorder.queries.count == 2 }
        #expect(recorder.queries == [#"search:"quota" in p1"#, #"search:"quota""#])
    }

    @Test("Free text becomes a debounced search term and one request")
    func freeTextSearch() async {
        let recorder = SearchRecorder()
        let model = makeModel(recorder: recorder, results: chats(2))
        model.setText("quota")
        #expect(model.hasQuery == false)
        await waitFor { model.results != nil }
        #expect(recorder.queries == [#"search:"quota""#])
        #expect(model.resultCountText == "2 results")
        #expect(model.hasSearchText)
    }

    @Test("Before any query the dialog shows the first 10 listed chats")
    func recentChats() async {
        let model = makeModel(listChats: chats(14))
        await waitFor { model.recentChats.count == 10 }
        #expect(model.hasQuery == false)
        #expect(model.recentChats.map(\.id) == (0..<10).map { "c\($0)" })
    }

    @Test("Exactly 50 results say only the first 50 are shown")
    func fiftyResults() async {
        let model = makeModel(results: chats(50))
        model.setText("a")
        await waitFor { model.results != nil }
        #expect(model.resultCountText == "Showing first 50 results.")
    }

    @Test("One result uses the singular")
    func oneResult() async {
        let model = makeModel(results: chats(1))
        model.setText("a")
        await waitFor { model.results != nil }
        #expect(model.resultCountText == "1 result")
    }

    @Test("No results with only filters omit the indexing note")
    func emptyWithFilterOnly() async {
        let recorder = SearchRecorder()
        let model = makeModel(recorder: recorder)
        let unread = ChatSearchModel.filterDefinitions.first { $0.key == "has_unread" }!
        model.addFilter(unread)
        await waitFor { model.results != nil }
        #expect(recorder.queries == ["has_unread:true"])
        #expect(model.results?.isEmpty == true)
        #expect(model.hasSearchText == false)
        #expect(model.isLoading == false)
    }

    @Test("Each filter key can be added once")
    func filterOnce() {
        let model = makeModel()
        let archived = ChatSearchModel.filterDefinitions.first { $0.key == "archived" }!
        model.addFilter(archived)
        model.addFilter(archived)
        #expect(model.tokens.map(\.label) == ["archived:true"])
        #expect(!model.availableFilters.contains { $0.key == "archived" })
    }

    @Test("An incomplete pill takes the typed value and Space commits it")
    func incompletePill() async {
        let recorder = SearchRecorder()
        let model = makeModel(recorder: recorder)
        let status = ChatSearchModel.filterDefinitions.first { $0.key == "status" }!
        model.addFilter(status)
        #expect(model.tokens.map(\.label) == ["status:"])
        model.setText("running")
        #expect(model.currentQuery == "status:running")
        model.setText("running ")
        #expect(model.freeText.isEmpty)
        #expect(model.tokens.map(\.label) == ["status:running"])
        await waitFor { !recorder.queries.isEmpty }
        #expect(recorder.queries.last == "status:running")
    }

    @Test("Space after a comma keeps a comma list pill open")
    func commaListStaysOpen() {
        let model = makeModel()
        let status = ChatSearchModel.filterDefinitions.first { $0.key == "status" }!
        model.addFilter(status)
        model.setText("running,")
        model.setText("running, ")
        #expect(model.freeText == "running, ")
        #expect(model.tokens.map(\.label) == ["status:"])
    }

    @Test("Typed key:value converts into a pill on Space and keeps other text")
    func typedFilter() {
        let model = makeModel()
        model.setText("fix pr_status:open")
        model.setText("fix pr_status:open ")
        #expect(model.tokens.map(\.label) == ["pr_status:open"])
        #expect(model.freeText == "fix ")
        #expect(model.currentQuery == #"pr_status:open search:"fix""#)
    }

    @Test("Return commits a typed filter without a trailing space")
    func submitTypedFilter() {
        let model = makeModel()
        model.setText("archived:true")
        model.submit()
        #expect(model.tokens.map(\.label) == ["archived:true"])
        #expect(model.freeText.isEmpty)
    }

    @Test("Removing a token in the field removes its filter")
    func removeToken() {
        let model = makeModel()
        model.addFilter(ChatSearchModel.filterDefinitions[0])
        model.addFilter(ChatSearchModel.filterDefinitions[1])
        model.setTokens([model.tokens[1]])
        #expect(model.tokens.map(\.key) == ["archived"])
    }

    @Test("Clearing the text returns to recent chats")
    func clearReturnsToRecent() async {
        let model = makeModel(results: chats(1))
        model.setText("a")
        await waitFor { model.results != nil }
        model.setText("")
        await waitFor { model.debouncedQuery == nil }
        #expect(model.hasQuery == false)
        #expect(model.results == nil)
    }

    @Test("A summary-less row says no summary is available")
    func subtitle() {
        let blank = decodeFixture(Chat.self, chatObject(id: "a", updatedAt: "2026-06-15T12:00:00Z", extra: ["last_turn_summary": "  "]))
        let summarized = decodeFixture(Chat.self, chatObject(id: "b", updatedAt: "2026-06-15T12:00:00Z", extra: ["last_turn_summary": " Done \n"]))
        #expect(ChatSearchModel.subtitle(for: blank) == "No summary available")
        #expect(ChatSearchModel.subtitle(for: summarized) == "Done")
    }
}
