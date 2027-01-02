import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ProjectsFeature

@MainActor
@Suite("Search in a project")
struct ProjectChatSearchTests {
    private let cache = QueryCache(sleep: { _ in })

    private func search(
        _ log: CallLog, waits: Bool = false, _ answer: @escaping @Sendable () throws -> [Chat]
    ) -> ProjectChatSearch {
        var service = makeService()
        service.search = { projectID, q in
            log.append("\(projectID) \(q)")
            return try answer()
        }
        return ProjectChatSearch(projectID: "p-1", cache: cache, service: service, sleep: { _ in
            if waits { try await Task.sleep(for: .seconds(60)) }
        })
    }

    @Test("The server searches the text within the project")
    func request() async throws {
        let found = [try chat("c-1", projectID: "p-1"), try chat("c-2", projectID: "p-2"), try chat("c-3", projectID: "p-1", archived: true)]
        let log = CallLog()
        let model = search(log) { found }
        #expect(!model.isSearching)
        model.setText(" auth ")
        #expect(model.isSearching)
        #expect(model.results == nil)
        await until { model.results != nil }
        #expect(log.calls == ["p-1 archived:false search:\"auth\""])
        // Moved away or archived since.
        #expect(model.results?.map(\.id) == ["c-1"])
        #expect(model.resultCountText == "1 result")
    }

    @Test("Return does not wait, and blank text searches nothing")
    func submit() async {
        let log = CallLog()
        let model = search(log, waits: true) { [] }
        model.setText("  ")
        model.search()
        #expect(!model.isSearching)
        model.setText("auth")
        model.search()
        await until { model.results != nil }
        #expect(log.calls.count == 1)
        #expect(model.results?.isEmpty == true)
        #expect(model.resultCountText == nil)

        model.setText("")
        #expect(model.results == nil)
        #expect(!model.isSearching)
    }

    @Test("A failed search can be tried again")
    func retry() async throws {
        let found = [try chat("c-1", projectID: "p-1"), try chat("c-2", projectID: "p-1")]
        let log = CallLog()
        let model = search(log) {
            if log.calls.count == 1 { throw URLError(.timedOut) }
            return found
        }
        model.setText("auth")
        await until { model.error != nil }
        #expect(model.results == nil)
        model.retry()
        await until { model.results != nil }
        #expect(model.error == nil)
        #expect(model.resultCountText == "2 results")
    }

    @Test("The page coming back searches again and keeps what it showed")
    func comesBack() async throws {
        let found = [try chat("c-1", projectID: "p-1")]
        let log = CallLog()
        let model = search(log) { found }
        model.setText("auth")
        await until { model.results != nil }
        model.stop()
        model.search()
        #expect(model.results?.count == 1)
        await until { log.calls.count == 2 }
    }

    @Test("A full page says that there may be more")
    func limit() async throws {
        let found = try (0..<ProjectChatSearch.limit).map { try chat("c-\($0)", projectID: "p-1") }
        let model = search(CallLog()) { found }
        model.setText("auth")
        await until { model.results != nil }
        #expect(model.resultCountText == "Showing first 50 results.")
    }
}
