import CoderAPI
import CoderModels
import Foundation
import Synchronization
import Testing
@testable import CoderNotifications

private func stamp(_ seconds: TimeInterval) -> Timestamp { Timestamp(date: Date(timeIntervalSince1970: seconds)) }

func inboxRow(_ index: Int, read: Bool = false, template: String = "t") -> InboxNotification {
    InboxNotification(
        id: "n\(index)", templateID: template, targets: [], title: "Title \(index)", content: "Content \(index)",
        readAt: read ? stamp(5000) : nil, createdAt: stamp(TimeInterval(10_000 - index))
    )
}

/// A scripted inbox server: pages by `starting_before`, and records every
/// mark it is sent.
private final class InboxServer: Sendable {
    struct State {
        var rows: [InboxNotification] = []
        var listCalls: [String?] = []
        var marks: [(String, Bool)] = []
        var markAllCalls = 0
        var failsMarks = false
        var failsList = false
    }

    let state = Mutex(State())

    var service: InboxService {
        InboxService(
            list: { [self] before in
                try self.state.withLock { state in
                    state.listCalls.append(before)
                    if state.failsList { throw APIError.transport(code: -1009, description: "offline") }
                    var rows = state.rows
                    if let before, let index = rows.firstIndex(where: { $0.id == before }) { rows = Array(rows[(index + 1)...]) }
                    return ListInboxNotificationsResponse(
                        notifications: Array(rows.prefix(InboxModel.pageSize)),
                        unreadCount: state.rows.count { !$0.isRead }
                    )
                }
            },
            setRead: { [self] id, isRead in
                try self.state.withLock { state in
                    state.marks.append((id, isRead))
                    if state.failsMarks {
                        throw APIError.http(status: 500, response: APIErrorResponse(message: "Failed to update."), body: nil)
                    }
                    guard let index = state.rows.firstIndex(where: { $0.id == id }) else { throw APIError.http(status: 404, response: nil, body: nil) }
                    state.rows[index].readAt = isRead ? stamp(9000) : nil
                    return UpdateInboxNotificationReadStatusResponse(
                        notification: state.rows[index], unreadCount: state.rows.count { !$0.isRead }
                    )
                }
            },
            markAllRead: { [self] in
                try self.state.withLock { state in
                    state.markAllCalls += 1
                    if state.failsMarks { throw APIError.http(status: 500, response: nil, body: nil) }
                    for index in state.rows.indices { state.rows[index].readAt = stamp(9000) }
                }
            }
        )
    }
}

@MainActor
@Suite struct InboxModelTests {
    private func model(_ rows: [InboxNotification]) -> (InboxModel, InboxServer) {
        let server = InboxServer()
        server.state.withLock { $0.rows = rows }
        return (InboxModel(service: server.service, now: { Date(timeIntervalSince1970: 7000) }), server)
    }

    @Test func loadsFirstPage() async {
        let (inbox, _) = model([inboxRow(1), inboxRow(2, read: true)])
        #expect(inbox.notifications == nil)
        await inbox.refresh()
        #expect(inbox.notifications?.map(\.id) == ["n1", "n2"])
        #expect(inbox.unreadCount == 1)
        #expect(inbox.hasMore == false)
    }

    @Test func loadMoreUsesLastID() async {
        let (inbox, server) = model((1...30).map { inboxRow($0) })
        await inbox.refresh()
        #expect(inbox.notifications?.count == 25)
        #expect(inbox.hasMore)
        await inbox.loadMore()
        #expect(server.state.withLock { $0.listCalls } == [nil, "n25"])
        #expect(inbox.notifications?.map(\.id) == (1...30).map { "n\($0)" })
        #expect(inbox.hasMore == false)
        // Nothing more to ask for.
        await inbox.loadMore()
        #expect(server.state.withLock { $0.listCalls.count } == 2)
    }

    @Test func hasMoreOnlyOnFullPage() async {
        let (full, _) = model((1...25).map { inboxRow($0) })
        await full.refresh()
        #expect(full.hasMore)
        let (short, _) = model((1...24).map { inboxRow($0) })
        await short.refresh()
        #expect(short.hasMore == false)
        let (empty, _) = model([])
        await empty.refresh()
        #expect(empty.hasMore == false)
        #expect(empty.notifications == [])
    }

    @Test func refreshKeepsOlderPagesBelowTheNewest() async {
        let (inbox, server) = model((1...30).map { inboxRow($0) })
        await inbox.refresh()
        await inbox.loadMore()
        server.state.withLock { $0.rows.insert(inboxRow(0), at: 0) }
        await inbox.refresh()
        #expect(inbox.notifications?.map(\.id) == (0...30).map { "n\($0)" })
    }

    @Test func watchFramePrependsAndUpdatesCount() async {
        let (inbox, _) = model([inboxRow(1, read: true)])
        inbox.receive(GetInboxNotificationResponse(notification: inboxRow(0), unreadCount: 4))
        // Before the list loads only the count changes.
        #expect(inbox.notifications == nil)
        #expect(inbox.unreadCount == 4)
        await inbox.refresh()
        inbox.receive(GetInboxNotificationResponse(notification: inboxRow(0), unreadCount: 1))
        #expect(inbox.notifications?.map(\.id) == ["n0", "n1"])
        #expect(inbox.unreadCount == 1)
    }

    @Test func duplicateFrameIgnored() async {
        let (inbox, _) = model([inboxRow(1)])
        await inbox.refresh()
        inbox.receive(GetInboxNotificationResponse(notification: inboxRow(1), unreadCount: 1))
        #expect(inbox.notifications?.map(\.id) == ["n1"])
    }

    @Test func markReadUpdatesRowAndCount() async {
        let (inbox, server) = model([inboxRow(1), inboxRow(2)])
        await inbox.refresh()
        await inbox.setRead("n1", isRead: true)
        #expect(server.state.withLock { $0.marks.map(\.0) } == ["n1"])
        #expect(inbox.notifications?.first?.readAt == stamp(9000))
        #expect(inbox.unreadCount == 1)
        // Already read: nothing is sent.
        await inbox.setRead("n1", isRead: true)
        #expect(server.state.withLock { $0.marks.count } == 1)
    }

    @Test func markUnreadUpdatesRowAndCount() async {
        let (inbox, server) = model([inboxRow(1, read: true)])
        await inbox.refresh()
        #expect(inbox.unreadCount == 0)
        await inbox.setRead("n1", isRead: false)
        #expect(server.state.withLock { $0.marks.first?.1 } == false)
        #expect(inbox.notifications?.first?.readAt == nil)
        #expect(inbox.unreadCount == 1)
    }

    @Test func markAllSetsReadAtAndZeroesCount() async {
        let (inbox, server) = model([inboxRow(1), inboxRow(2), inboxRow(3, read: true)])
        await inbox.refresh()
        await inbox.markAllRead()
        #expect(server.state.withLock { $0.markAllCalls } == 1)
        #expect(inbox.notifications?.allSatisfy { $0.isRead } == true)
        #expect(inbox.notifications?[2].readAt == stamp(5000))
        #expect(inbox.unreadCount == 0)
        #expect(inbox.hasUnread == false)
    }

    @Test func failureKeepsRowAndSurfacesError() async throws {
        let (inbox, server) = model([inboxRow(1), inboxRow(2)])
        await inbox.refresh()
        server.state.withLock { $0.failsMarks = true }

        await inbox.setRead("n1", isRead: true)
        #expect(inbox.notifications?.first?.readAt == nil)
        #expect(inbox.unreadCount == 2)
        #expect((inbox.actionError as? APIError)?.message == "Failed to update.")

        inbox.actionError = nil
        await inbox.markAllRead()
        #expect(inbox.notifications?.allSatisfy { !$0.isRead } == true)
        #expect(inbox.unreadCount == 2)
        #expect(inbox.actionError != nil)
    }

    @Test func markShowsBeforeTheServerAnswers() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let service = InboxService(
            list: { _ in ListInboxNotificationsResponse(notifications: [inboxRow(1)], unreadCount: 1) },
            setRead: { _, _ in
                for await _ in gate.stream { break }
                throw APIError.transport(code: -1009, description: "offline")
            },
            markAllRead: {}
        )
        let inbox = InboxModel(service: service, now: { Date(timeIntervalSince1970: 7000) })
        await inbox.refresh()
        let mark = Task { await inbox.setRead("n1", isRead: true) }
        while inbox.notifications?.first?.isRead != true { await Task.yield() }
        #expect(inbox.unreadCount == 0)
        gate.continuation.yield()
        await mark.value
        #expect(inbox.notifications?.first?.isRead == false)
        #expect(inbox.unreadCount == 1)
    }

    @Test func firstPageFailureShowsUntilALoadSucceeds() async {
        let (inbox, server) = model([inboxRow(1)])
        server.state.withLock { $0.failsList = true }
        await inbox.refresh()
        #expect(inbox.loadError != nil)
        server.state.withLock { $0.failsList = false }
        await inbox.refresh()
        #expect(inbox.loadError == nil)
        #expect(inbox.notifications?.count == 1)
    }

    @Test func badgeFollowsUnreadCount() async {
        #expect(InboxModel.badgeLabel(0) == nil)
        #expect(InboxModel.badgeLabel(1) == "1")
        #expect(InboxModel.badgeLabel(99) == "99")
        #expect(InboxModel.badgeLabel(100) == "99+")
        let (inbox, _) = model([inboxRow(1), inboxRow(2)])
        #expect(inbox.badgeLabel == nil)
        await inbox.refresh()
        #expect(inbox.badgeLabel == "2")
        await inbox.setRead("n1", isRead: true)
        #expect(inbox.badgeLabel == "1")
        inbox.receive(GetInboxNotificationResponse(notification: inboxRow(0), unreadCount: 120))
        #expect(inbox.badgeLabel == "99+")
        await inbox.markAllRead()
        #expect(inbox.badgeLabel == nil)
    }
}

@Suite struct InboxLinkTests {
    let deployment = URL(string: "https://coder.example.com")!

    @Test func workspacePath() {
        #expect(InboxLink("/@alice/dev", deployment: deployment) == .workspace(owner: "alice", name: "dev"))
        #expect(InboxLink("https://coder.example.com/@alice/dev", deployment: deployment) == .workspace(owner: "alice", name: "dev"))
    }

    @Test func buildPath() {
        #expect(InboxLink("https://coder.example.com/@alice/dev/builds/4", deployment: deployment) == .workspace(owner: "alice", name: "dev"))
    }

    @Test func chatPath() {
        let id = "c27b3f26-8151-5236-863e-3db86343f3d1"
        #expect(InboxLink("/agents/\(id)", deployment: deployment) == .chat(id: id))
        #expect(InboxLink("/agents/settings", deployment: deployment) == .browser(URL(string: "https://coder.example.com/agents/settings")!))
    }

    @Test func agentsRoot() {
        #expect(InboxLink("https://coder.example.com/agents", deployment: deployment) == .agents)
    }

    @Test func workspacesFilterQuery() {
        #expect(InboxLink("/workspaces?filter=owner%3Ame+template%3Adocker-go", deployment: deployment)
            == .workspaces(filter: "owner:me template:docker-go"))
        #expect(InboxLink("/workspaces", deployment: deployment) == .workspaces(filter: nil))
    }

    @Test func otherPathOpensSafari() {
        #expect(InboxLink("/templates/demo/docker-go", deployment: deployment)
            == .browser(URL(string: "https://coder.example.com/templates/demo/docker-go")!))
        #expect(InboxLink("/@alice", deployment: deployment) == .browser(URL(string: "https://coder.example.com/@alice")!))
    }

    @Test func otherOriginOpensSafari() {
        #expect(InboxLink("https://coder.com/docs", deployment: deployment) == .browser(URL(string: "https://coder.com/docs")!))
        #expect(InboxLink("http://coder.example.com/@alice/dev", deployment: deployment)
            == .browser(URL(string: "http://coder.example.com/@alice/dev")!))
        #expect(InboxLink("https://coder.example.com:8443/@alice/dev", deployment: deployment)
            == .browser(URL(string: "https://coder.example.com:8443/@alice/dev")!))
        #expect(InboxLink("mailto:ops@example.com", deployment: deployment) == .browser(URL(string: "mailto:ops@example.com")!))
    }

    @Test(arguments: ["coder-ios://agents?prompt=x", "tel:+15550100", "ssh://dev", "javascript:alert(1)", "https:"])
    func otherSchemeOpensNothing(link: String) {
        #expect(InboxLink(link, deployment: deployment) == nil)
    }
}
