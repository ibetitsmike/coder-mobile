import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// Serves the queue's `canUpdateChat` checks in order, each after an
/// optional gate opens.
private final class PermissionServer: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [AuthorizationRequest] = []
    private var results: [Result<Bool, any Error>]
    let gate: AsyncStream<Void>?

    init(_ results: [Result<Bool, any Error>], gate: AsyncStream<Void>? = nil) {
        self.results = results
        self.gate = gate
    }

    var requests: [AuthorizationRequest] { lock.withLock { recorded } }

    func check(_ request: AuthorizationRequest) async throws -> Bool {
        let result = lock.withLock {
            recorded.append(request)
            return results.isEmpty ? .success(true) : results.removeFirst()
        }
        if let gate { for await _ in gate { break } }
        return try result.get()
    }
}

private let forbidden = APIError.http(
    status: 403,
    // `httpapi.ResourceForbiddenResponse`.
    response: APIErrorResponse(
        message: "Forbidden.",
        detail: "You don't have permission to view this content. If you believe this is a mistake, please contact your administrator or try signing in with different credentials."
    ),
    body: nil
)

@MainActor
@Suite("Queue permissions (ChatPageContent.tsx:398-416, :933-954)")
struct QueuePermissionTests {
    private func fixture(_ server: PermissionServer, queued: Bool = true) throws -> ComposerFixture {
        try ComposerFixture(
            queued: queued ? [queuedRow(7, "Also add a changelog entry")] : [],
            canUpdateChat: { try await server.check($0) }
        )
    }

    @Test("No check runs while the queue is empty")
    func noCheckWithoutAQueue() async throws {
        let server = PermissionServer([])
        let fixture = try fixture(server, queued: false)
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.queuePermissionRequest == nil)
        await fixture.composer.loadQueuePermission()
        #expect(server.requests.isEmpty)
    }

    @Test("The check names the chat's owner and organization")
    func checkBody() async throws {
        let server = PermissionServer([])
        let fixture = try fixture(server)
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.loadQueuePermission()
        let chat = try #require(fixture.conversation.chat)
        #expect(server.requests == [.updateChat(ownerID: chat.ownerID, organizationID: chat.organizationID)])
        #expect(wireBody(server.requests[0]).contains(#""organization_id":"\#(chat.organizationID)""#))
    }

    @Test("Delete and Send now wait for the check, and need it to allow")
    func gatedOnTheResult() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let server = PermissionServer([.success(true)], gate: gate)
        let fixture = try fixture(server)
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let load = Task { await composer.loadQueuePermission() }
        try await fixture.until { composer.isQueuePermissionFetching }
        #expect(!composer.canUpdateQueue)
        #expect(!composer.sendsQueueHead)
        open.yield()
        await load.value
        #expect(composer.canUpdateQueue)
        #expect(composer.sendsQueueHead)

        let denied = try self.fixture(PermissionServer([.success(false)]))
        try await denied.start()
        defer { denied.stop() }
        await denied.composer.loadQueuePermission()
        #expect(!denied.composer.canUpdateQueue)
        #expect(!denied.composer.sendsQueueHead)
        #expect(!denied.composer.isPrimaryActionEnabled)
        await denied.composer.send()
        #expect(denied.server.calls.isEmpty)
        #expect(denied.composer.queuePermissionError == nil)
    }

    @Test("A failed check shows the alert; Retry clears it")
    func errorAndRetry() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let server = PermissionServer([.failure(forbidden), .success(true)], gate: gate)
        let fixture = try fixture(server)
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        open.yield()
        await composer.loadQueuePermission()
        #expect(composer.queuePermissionError?.message == "Forbidden.")
        #expect(!composer.canUpdateQueue)

        let retry = Task { await composer.loadQueuePermission() }
        try await fixture.until { composer.isQueuePermissionFetching }
        #expect(composer.queuePermissionError != nil)
        open.yield()
        await retry.value
        #expect(composer.queuePermissionError == nil)
        #expect(composer.canUpdateQueue)
        #expect(server.requests.count == 2)
    }

    @Test("A refetch error keeps the last result and still shows the alert")
    func errorBesideData() async throws {
        let server = PermissionServer([.success(true), .failure(URLError(.notConnectedToInternet))])
        let fixture = try fixture(server)
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.loadQueuePermission()
        await fixture.composer.loadQueuePermission()
        #expect(fixture.composer.canUpdateQueue)
        #expect(fixture.composer.queuePermissionError?.message == "Something went wrong.")
    }

    @Test("A cancelled check is not an error; the next check runs")
    func cancelledCheck() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let server = PermissionServer(
            [
                .failure(URLError(.cancelled)),
                .failure(APIError.transport(code: NSURLErrorCancelled, description: "cancelled")),
                .failure(URLError(.networkConnectionLost)),
                .success(true),
            ],
            gate: gate
        )
        let fixture = try fixture(server)
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        open.yield()
        await composer.loadQueuePermission()
        #expect(composer.queuePermissionError == nil)
        #expect(!composer.isQueuePermissionFetching)
        open.yield()
        await composer.loadQueuePermission()
        #expect(composer.queuePermissionError == nil)

        // `.task(id:)` cancels the check when the queue empties and refills.
        let dropped = Task { await composer.loadQueuePermission() }
        try await fixture.until { composer.isQueuePermissionFetching }
        dropped.cancel()
        await dropped.value
        #expect(composer.queuePermissionError == nil)
        #expect(!composer.isQueuePermissionFetching)

        open.yield()
        await composer.loadQueuePermission()
        #expect(server.requests.count == 4)
        #expect(composer.canUpdateQueue)
        #expect(composer.queuePermissionError == nil)
    }

    @Test("The alert shows only while the queue is not empty")
    func alertNeedsAQueue() async throws {
        let server = PermissionServer([.failure(forbidden)])
        let fixture = try fixture(server)
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.loadQueuePermission()
        #expect(fixture.composer.queuePermissionError != nil)
        await fixture.composer.deleteQueued(7)
        try await fixture.until { fixture.composer.queuedMessages.isEmpty }
        #expect(fixture.composer.queuePermissionError == nil)
        #expect(fixture.composer.queuePermissionRequest == nil)
    }

    @Test("Another organization's result or error never applies; the next check starts fresh")
    func resetsWithTheCheck() async throws {
        let server = PermissionServer([.success(true), .failure(forbidden), .success(true)])
        let fixture = try fixture(server)
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let chat = try #require(fixture.conversation.chat)
        await composer.loadQueuePermission()
        await composer.loadQueuePermission()
        #expect(composer.canUpdateQueue && composer.queuePermissionError != nil)

        let otherOrganization = "5b7c1d2e-0000-4000-8000-0000000000b2"
        fixture.cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { current in
            var moved = current ?? chat
            moved.organizationID = otherOrganization
            return moved
        }
        #expect(!composer.canUpdateQueue)
        #expect(composer.queuePermissionError == nil)
        await composer.loadQueuePermission()
        #expect(server.requests.last == .updateChat(ownerID: chat.ownerID, organizationID: otherOrganization))
        #expect(composer.canUpdateQueue)
        #expect(composer.queuePermissionError == nil)
    }

    @Test("ErrorAlert's detail rule (ErrorAlert.tsx:20-41)")
    func errorAlertContent() {
        func http(_ status: Int, _ message: String, _ detail: String?) -> APIError {
            .http(status: status, response: APIErrorResponse(message: message, detail: detail), body: nil)
        }
        let forbiddenSame = ErrorAlertContent(http(403, "Forbidden.", "Forbidden."))
        #expect(forbiddenSame.message == "Forbidden.")
        #expect(forbiddenSame.detail == "Forbidden.")
        #expect(forbiddenSame.showsWorkspacesLink)

        let differs = ErrorAlertContent(http(500, "Internal error.", "database is down"))
        #expect(differs.detail == "database is down")
        #expect(!differs.showsWorkspacesLink)

        let same = ErrorAlertContent(http(500, "Internal error.", "Internal error."))
        #expect(same.detail == nil)

        let transport = ErrorAlertContent(URLError(.timedOut))
        #expect(transport.message == "Something went wrong.")
        #expect(transport.detail == nil)
        #expect(!transport.showsWorkspacesLink)
    }
}
