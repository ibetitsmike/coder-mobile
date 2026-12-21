@testable import AgentsFeature
import CoderAPI
import CoderModels
import CoderRealtime
import DesignKit
import Foundation
import QueryCache
import Testing

/// Project summaries and pins in the title menu, the "All projects" sheet
/// and the move toast.
@MainActor
@Suite("Project pins in the Agents list")
struct ProjectPinsListTests {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        var summaries: [ChatProjectSummary]
        var summariesError: APIError?
        var pinError: (any Error)?
        init(_ summaries: [ChatProjectSummary]) { self.summaries = summaries }
        func record(_ value: String) { lock.withLock { values.append(value) } }
        var all: [String] { lock.withLock { values } }
        func count(_ value: String) -> Int { all.filter { $0 == value }.count }
    }

    final class WatchBox: @unchecked Sendable {
        var continuation: AsyncStream<RealtimeEvent>.Continuation?
    }

    private func pins(_ recorder: Recorder, cache: QueryCache) -> ProjectPins {
        ProjectPins(cache: cache, service: ProjectPins.Service(
            summaries: {
                recorder.record("summaries")
                if let error = recorder.summariesError { throw error }
                return recorder.summaries
            },
            pin: { _, projectID in
                recorder.record("pin \(projectID)")
                if let error = recorder.pinError { throw error }
            },
            unpin: { _, projectID in recorder.record("unpin \(projectID)") },
            reorder: { recorder.record("reorder \($0.joined(separator: ","))") }
        ))
    }

    private func makeModel(
        _ recorder: Recorder,
        listed: [Chat] = [],
        projects: [ChatProject],
        watch: WatchBox? = nil
    ) -> AgentsListModel {
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ] as [String: Any])
        let service = AgentsListService(
            chats: { _, _ in listed },
            projectChats: { _, _, _ in [] },
            projects: { projects },
            organizations: { [makeOrganization()] },
            models: { _ in models },
            watch: { AsyncStream { continuation in watch?.continuation = continuation } }
        )
        let cache = QueryCache(sleep: { _ in })
        return AgentsListModel(cache: cache, service: service, currentUserID: "me", pins: pins(recorder, cache: cache))
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func load(_ model: AgentsListModel) async throws {
        model.start()
        for _ in 0..<300 where model.projectsAvailability == .loading || model.cache.state(.chatProjectSummaries).isFetching
            || (model.projectSummaries == nil && model.cache.state(.chatProjectSummaries).error == nil) {
            model.syncOrganizationQueries()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private let projects = (0..<5).map { makeProject(id: "p\($0)", name: "Project \($0)") }

    @Test("Summaries pin projects to the menu's top and mark projects no page has loaded")
    func summariesDriveTheMenu() async throws {
        let recorder = Recorder([
            ChatProjectSummary(projectID: "p3", pinned: true, pinOrder: 4, ownChatCount: 2, ownNeedsAttention: true),
            ChatProjectSummary(projectID: "p1", ownChatCount: 1, ownRunning: true),
            ChatProjectSummary(projectID: "p4", ownChatCount: 9, ownUnreadCount: 2),
        ])
        let model = makeModel(recorder, projects: projects)
        try await load(model)
        let menu = model.scopeMenu(capacity: 4)
        #expect(menu.rows.map(\.id) == ["p3", "p0", "p1"])
        #expect(menu.rows.map(\.activity) == [.needsAttention, nil, .working])
        #expect(menu.hiddenHaveUnread)
        #expect(menu.allChatsHasUnread)
        #expect(model.canPinProjects)

        let sections = model.allProjectsSections(search: "")
        #expect(sections.map(\.id) == ["pinned", "all"])
        #expect(sections.map(\.title) == ["Pinned", nil])
        #expect(sections.map { $0.rows.map(\.id) } == [["p3"], ["p0", "p1", "p2", "p4"]])
        #expect(model.allProjectsSections(search: "Project 3").map(\.id) == ["pinned"])
    }

    @Test("Without the summaries route the marks come from the loaded chats, with no error and no pin controls")
    func summariesRouteMissing() async throws {
        let recorder = Recorder([])
        recorder.summariesError = .http(status: 404, response: nil, body: nil)
        let running = makeChat(id: "a", status: "running", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p2"])
        let model = makeModel(recorder, listed: [running], projects: projects)
        try await load(model)
        try await waitFor { model.chats?.count == 1 }
        let menu = model.scopeMenu(capacity: 8)
        #expect(menu.availability == .loaded)
        #expect(menu.rows.map(\.id) == ["p0", "p1", "p2", "p3", "p4"])
        #expect(menu.rows.first { $0.id == "p2" }?.activity == .working)
        #expect(!model.canPinProjects)
        #expect(model.allProjectsSections(search: "").map(\.id) == ["all"])
    }

    @Test("Watch events that change a project's counts refetch the summaries", arguments: [
        ("status_change", ["project_id": "p1"], true),
        ("action_required", ["project_id": "p1"], true),
        ("created", ["project_id": "p1"], true),
        ("deleted", ["project_id": "p1"], true),
        ("project_change", [:], true),
        ("status_change", [:], false),
        ("title_change", ["project_id": "p1"], false),
        ("status_change", ["project_id": "p1", "parent_chat_id": "root"], false),
    ] as [(String, [String: String], Bool)])
    func watchEvents(kind: String, extra: [String: String], expected: Bool) {
        let event = decodeFixture(ChatWatchEvent.self, [
            "kind": kind, "chat": chatObject(id: "c1", updatedAt: "2026-06-15T12:00:00Z", extra: extra),
        ] as [String: Any])
        #expect(AgentsListModel.changesProjectSummaries(event) == expected)
    }

    @Test("A burst of watch events refetches the summaries once")
    func watchRefetchIsThrottled() async throws {
        let recorder = Recorder([])
        let watch = WatchBox()
        let model = makeModel(recorder, projects: projects, watch: watch)
        model.summariesRefreshInterval = .milliseconds(100)
        try await load(model)
        try await waitFor { watch.continuation != nil }
        let continuation = try #require(watch.continuation)
        #expect(recorder.count("summaries") == 1)
        for n in 0..<5 {
            let event: [String: Any] = [
                "kind": "status_change",
                "chat": chatObject(id: "c\(n)", status: "running", updatedAt: "2026-06-15T12:00:00Z", extra: ["project_id": "p1"]),
            ]
            continuation.yield(.frame(.text(String(decoding: try JSONSerialization.data(withJSONObject: event), as: UTF8.self))))
        }
        try await waitFor { recorder.count("summaries") == 2 }
        try await Task.sleep(for: .milliseconds(250))
        #expect(recorder.count("summaries") == 2)
    }

    // MARK: Move toast (`MoveToProjectMenuItems.tsx:44-104`)

    private func makeActions(_ recorder: Recorder, summaries: [ChatProjectSummary]) -> ChatActionsModel {
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in projects }
        cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { _ in summaries }
        let service = ChatActionsService(
            mutations: ChatMutations.Service(updateChat: { _, _ in }, deleteWorkspace: { _ in nil }),
            proposeTitle: { _ in "" },
            workspace: { _ in throw APIError.http(status: 404, response: nil, body: nil) },
            workspaceBuilds: { _ in [] },
            canShare: { _, _ in true },
            chatACL: { _ in ChatACL(users: [], groups: []) },
            updateChatACL: { _, _ in },
            members: { _ in [] },
            groups: { _ in [] }
        )
        return ChatActionsModel(
            cache: cache, service: service, currentUserID: "me", deploymentURL: URL(string: "https://coder.example.com")!,
            pins: pins(recorder, cache: cache)
        )
    }

    private let summaries = [
        ChatProjectSummary(projectID: "p0", pinned: true, pinOrder: 1),
        ChatProjectSummary(projectID: "p1"),
        ChatProjectSummary(projectID: "p2"),
    ]

    @Test("A chat moved into an unpinned project offers Pin project, which pins it")
    func moveOffersPin() async throws {
        let recorder = Recorder(summaries)
        let actions = makeActions(recorder, summaries: summaries)
        actions.move(makeChat(id: "c1", updatedAt: "2026-06-15T12:00:00Z", extra: ["project_id": "p0"]), toProject: "p1")
        try await waitFor { actions.toast != nil }
        let toast = try #require(actions.toast)
        #expect(toast.style == .info)
        #expect(toast.text == "Chat moved to Project 1.")
        #expect(toast.description == "Pinned projects come first in the project menu.")
        #expect(toast.action?.title == "Pin project")
        toast.action?.perform?()
        try await waitFor { recorder.all.contains("pin p1") }
        #expect(actions.pins?.pinnedIDs == ["p0", "p1"])
    }

    @Test("The pin offer follows the web: none into a pinned project, out of a project, between unpinned ones, or for a pinned chat",
          arguments: [
              (nil, "p1", 0, true), ("p1", "p0", 0, false), ("p1", nil, 0, false),
              ("p1", "p2", 0, false), ("p0", "p1", 2, false),
          ] as [(String?, String?, Int, Bool)])
    func pinOfferConditions(from: String?, to: String?, pinOrder: Int, offers: Bool) async throws {
        let recorder = Recorder(summaries)
        let actions = makeActions(recorder, summaries: summaries)
        var extra: [String: Any] = ["pin_order": pinOrder]
        if let from { extra["project_id"] = from }
        actions.move(makeChat(id: "c1", updatedAt: "2026-06-15T12:00:00Z", extra: extra), toProject: to)
        try await Task.sleep(for: .milliseconds(100))
        #expect((actions.toast?.action?.title == "Pin project") == offers)
        if !offers { #expect(actions.toast == nil) }
    }

    @Test("A failed pin from the toast shows the web's error; a missing pin route shows nothing and hides pinning")
    func pinFailures() async throws {
        let recorder = Recorder(summaries)
        recorder.pinError = APIError.http(status: 500, response: nil, body: nil)
        let actions = makeActions(recorder, summaries: summaries)
        actions.pinProject(projects[1])
        try await waitFor { actions.toast != nil }
        #expect(actions.toast?.style == .error)
        #expect(actions.pins?.pinnedIDs == ["p0"])

        actions.toast = nil
        recorder.pinError = ProjectPins.RouteMissing()
        actions.pinProject(projects[2])
        try await waitFor { recorder.count("pin p2") == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(actions.toast == nil)
        #expect(actions.pins?.canPin == false)
        #expect(actions.pins?.pinnedIDs == ["p0"])
    }
}
