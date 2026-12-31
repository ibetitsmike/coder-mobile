import CoderModels
import Foundation
@testable import QueryCache
import Testing

@MainActor
@Suite("Project pins (queries/chatProjects.ts)")
struct ProjectPinsTests {
    enum Failure { case none, failed, missing }

    @MainActor
    final class Recorder {
        var calls: [String] = []
        /// The cached summaries while each request was in flight.
        var inFlight: [[ChatProjectSummary]] = []
        var summariesFetched = 0
    }

    let summaries = [
        ChatProjectSummary(projectID: "a", pinned: true, pinOrder: 1),
        ChatProjectSummary(projectID: "b"),
        ChatProjectSummary(projectID: "c", pinned: true, pinOrder: 3),
    ]

    func setUp(_ failure: Failure = .none, fetched: [ChatProjectSummary]? = nil) -> (ProjectPins, Recorder) {
        let cache = QueryCache(sleep: { _ in })
        let recorder = Recorder()
        let initial = summaries
        let fetched = fetched ?? summaries
        @Sendable func request(_ name: String) async throws {
            await MainActor.run {
                recorder.calls.append(name)
                recorder.inFlight.append(cache.data(.chatProjectSummaries, as: [ChatProjectSummary].self) ?? [])
            }
            switch failure {
            case .none: break
            case .failed: throw URLError(.badServerResponse)
            case .missing: throw ProjectPins.RouteMissing()
            }
        }
        let pins = ProjectPins(cache: cache, service: ProjectPins.Service(
            summaries: {
                await MainActor.run { recorder.summariesFetched += 1 }
                return fetched
            },
            pin: { _, id in try await request("pin \(id)") },
            unpin: { _, id in try await request("unpin \(id)") },
            reorder: { ids in try await request("reorder \(ids.joined(separator: ","))") }
        ))
        cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { _ in initial }
        return (pins, recorder)
    }

    func project(_ id: String) throws -> ChatProject {
        let json = """
        {"id": "\(id)", "organization_id": "org", "owner_id": "me", "name": "\(id)", "description": "", "icon": "",
         "limit_templates": false, "templates": [], "hidden_template_count": 0,
         "created_at": "2026-11-19T12:00:00Z", "updated_at": "2026-11-19T12:00:00Z",
         "permissions": {"update": true, "delete": true, "share": false}}
        """
        return try WireJSON.decoder.decode(ChatProject.self, from: Data(json.utf8))
    }

    @Test("Pin shows the project last in the pinned order while the request runs")
    func pin() async throws {
        let (pins, recorder) = setUp()
        #expect(pins.pinnedIDs == ["a", "c"])
        try await pins.pin(project("b"))
        #expect(recorder.calls == ["pin b"])
        let inFlight = try #require(recorder.inFlight.first)
        #expect(ProjectPins.pinnedIDs(inFlight) == ["a", "c", "b"])
        #expect(inFlight.first { $0.projectID == "b" }?.pinOrder == 4)
    }

    @Test("Pin keeps an order already at Int.max")
    func pinAtIntLimit() async throws {
        let (pins, recorder) = setUp()
        var capped = summaries
        capped[0].pinOrder = .max
        pins.cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { _ in capped }
        try await pins.pin(project("b"))
        let inFlight = try #require(recorder.inFlight.last)
        #expect(inFlight.first { $0.projectID == "b" }?.pinOrder == .max)
        #expect(inFlight.first { $0.projectID == "a" }?.pinOrder == .max)
    }

    @Test("A failed pin rolls back and rethrows; a pin of a project without a summary adds one")
    func pinFails() async throws {
        let (pins, _) = setUp(.failed)
        await #expect(throws: URLError.self) { try await pins.pin(project("b")) }
        #expect(pins.pinnedIDs == ["a", "c"])
        await #expect(throws: URLError.self) { try await pins.pin(project("new")) }
        #expect(pins.summaries?.map(\.projectID) == ["a", "b", "c"])
    }

    @Test("A pin route that answers 404 rolls back without an error and hides pinning")
    func pinRouteMissing() async throws {
        let (pins, _) = setUp(.missing)
        #expect(pins.canPin)
        try await pins.pin(project("b"))
        #expect(pins.pinnedIDs == ["a", "c"])
        #expect(pins.routesMissing)
        #expect(!pins.canPin)
    }

    @Test("Unpin takes the project out at once; a failure restores only its pin")
    func unpin() async throws {
        let (pins, recorder) = setUp(.failed)
        await #expect(throws: URLError.self) { try await pins.unpin(project("a")) }
        #expect(ProjectPins.pinnedIDs(recorder.inFlight[0]) == ["c"])
        #expect(pins.pinnedIDs == ["a", "c"])
    }

    @Test("A summaries fetch during an unpin still shows the project unpinned")
    func unpinMasksFetch() async throws {
        let cache = QueryCache(sleep: { _ in })
        let gate = AsyncStream<Void>.makeStream()
        let pins = ProjectPins(cache: cache, service: ProjectPins.Service(
            summaries: { [summaries] in summaries },
            pin: { _, _ in },
            unpin: { _, _ in for await _ in gate.stream { break } },
            reorder: { _ in }
        ))
        cache.observe(pins.query)
        await cache.refetch(.chatProjectSummaries)
        #expect(pins.pinnedIDs == ["a", "c"])
        let project = try project("a")
        let unpin = Task { try await pins.unpin(project) }
        while pins.pinnedIDs != ["c"] { await Task.yield() }
        await cache.refetch(.chatProjectSummaries)
        #expect(pins.pinnedIDs == ["c"])
        gate.continuation.yield()
        try await unpin.value
    }

    @Test("Reorder numbers the listed pins first, then the others; a failure restores the order")
    func reorder() async throws {
        let (pins, recorder) = setUp(.failed)
        await #expect(throws: URLError.self) { try await pins.movePinned("c", by: -1) }
        #expect(recorder.calls == ["reorder c,a"])
        #expect(recorder.inFlight[0].filter(\.pinned).map(\.pinOrder) == [2, 1])
        #expect(pins.pinnedIDs == ["a", "c"])
        #expect(pins.summaries == summaries)
    }

    @Test("Move up on the first pin and move down on the last send nothing")
    func moveAtEnds() async throws {
        let (pins, recorder) = setUp()
        try await pins.movePinned("a", by: -1)
        try await pins.movePinned("c", by: 1)
        try await pins.movePinned("b", by: 1)
        #expect(recorder.calls.isEmpty)
    }
}
