import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// Scripted `GET /chats/{chat}/attachments` answers, one per request, with
/// an optional hold on the next request.
private final class AttachmentsServer: @unchecked Sendable {
    enum Answer { case attachments, cancelled }

    private let lock = NSLock()
    private var answers: [Answer]
    private var requested: [Int64] = []
    private var holds = false
    private var gate: CheckedContinuation<Void, Never>?

    init(_ answers: [Answer]) { self.answers = answers }

    var requests: [Int64] { lock.withLock { requested } }
    func hold() { lock.withLock { holds = true } }
    func release() {
        let gate = lock.withLock {
            holds = false
            defer { self.gate = nil }
            return self.gate
        }
        gate?.resume()
    }

    func fetch(before: Int64) async throws -> ChatAttachmentsResponse {
        let (answer, waits) = lock.withLock {
            requested.append(before)
            return (answers.isEmpty ? .attachments : answers.removeFirst(), holds)
        }
        if waits {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    if holds { gate = continuation } else { continuation.resume() }
                }
            }
        }
        switch answer {
        case .cancelled:
            // What APIClient throws for a URLSession task cancelled mid request.
            throw APIError.transport(code: NSURLErrorCancelled, description: "cancelled")
        case .attachments:
            return try WireJSON.decoder.decode(ChatAttachmentsResponse.self, from: Data(#"""
            {"attachments": [{"message_id": 5, "part_index": 0, "role": "user",
              "file": {"type": "file", "media_type": "image/png", "name": "past.png", "file_id": "6f1c2a0e-0000-4000-8000-000000000005"}}]}
            """#.utf8))
        }
    }
}

@MainActor
@Suite("Attachments browser loading")
struct AttachmentsBrowserLoadTests {
    private func open(_ server: AttachmentsServer) async throws -> (AttachmentsBrowserModel, ConversationModel, Task<Void, Never>) {
        let (conversation, run) = try await openConversation(try History(count: 120)) { before in
            try await server.fetch(before: before)
        }
        return (AttachmentsBrowserModel(conversation: conversation), conversation, run)
    }

    private func earlierIDs(_ browser: AttachmentsBrowserModel) -> [Int64] {
        browser.attachments.map(\.messageID).filter { $0 == 5 }
    }

    @Test("A cancelled fetch followed by a successful one shows the attachments")
    func cancelledThenLoaded() async throws {
        let server = AttachmentsServer([.cancelled, .attachments])
        let (browser, _, run) = try await open(server)
        defer { run.cancel() }

        await browser.loadEarlier()
        #expect(server.requests == [71, 71])
        #expect(!browser.earlierFailed)
        #expect(earlierIDs(browser) == [5])
        #expect(browser.isComplete)
    }

    @Test("A view task cancelled mid load neither fails it nor starts a second one")
    func viewTaskRestart() async throws {
        let server = AttachmentsServer([.attachments])
        let (browser, _, run) = try await open(server)
        defer { run.cancel() }
        server.hold()

        let first = Task { await browser.loadEarlier() }
        while server.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        first.cancel()
        let second = Task { await browser.loadEarlier() }
        try await Task.sleep(for: .milliseconds(20))
        #expect(browser.isLoadingEarlier)
        server.release()
        await first.value
        await second.value

        #expect(server.requests == [71])
        #expect(!browser.earlierFailed)
        #expect(earlierIDs(browser) == [5])
    }

    @Test("A load that ends after an older page arrived runs again for the new oldest message")
    func oldestMoved() async throws {
        let server = AttachmentsServer([.attachments, .attachments])
        let (browser, conversation, run) = try await open(server)
        defer { run.cancel() }
        server.hold()

        let load = Task { await browser.loadEarlier() }
        while server.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        await conversation.fetchOlderMessages()
        #expect(browser.oldestLoadedMessageID == 21)
        server.release()
        await load.value

        #expect(server.requests == [71, 21])
        #expect(browser.earlierBeforeID == 21)
        #expect(!browser.earlierFailed)
        #expect(earlierIDs(browser) == [5])
    }
}
