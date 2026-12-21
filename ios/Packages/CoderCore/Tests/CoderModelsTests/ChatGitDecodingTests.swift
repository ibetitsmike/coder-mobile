import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

@Suite("Chat git decoding")
struct ChatGitDecodingTests {
    @Test("A changes message decodes two repositories")
    func changesMessage() throws {
        let json = """
        {
          "type": "changes",
          "scanned_at": "2026-11-19T12:00:00Z",
          "repositories": [
            {
              "repo_root": "/home/ada/coder",
              "branch": "fix/heartbeat",
              "remote_origin": "https://github.com/coder/coder",
              "unified_diff": "diff --git a/a.go b/a.go"
            },
            {
              "repo_root": "/home/ada/other",
              "branch": "main",
              "removed": true
            }
          ]
        }
        """
        let message = try WireJSON.decoder.decode(WorkspaceAgentGitServerMessage.self, from: Data(json.utf8))
        #expect(message.type == .changes)
        #expect(message.scannedAt?.rawValue == "2026-11-19T12:00:00Z")
        #expect(message.message == nil)
        let repositories = try #require(message.repositories)
        #expect(repositories.count == 2)

        let first = repositories[0]
        #expect(first.repoRoot == "/home/ada/coder")
        #expect(first.branch == "fix/heartbeat")
        #expect(first.remoteOrigin == "https://github.com/coder/coder")
        #expect(first.unifiedDiff == "diff --git a/a.go b/a.go")
        #expect(first.removed == nil)

        let second = repositories[1]
        #expect(second.repoRoot == "/home/ada/other")
        #expect(second.branch == "main")
        #expect(second.remoteOrigin == nil)
        #expect(second.unifiedDiff == nil)
        #expect(second.removed == true)
    }

    @Test("An error message decodes its text")
    func errorMessage() throws {
        let json = """
        {"type": "error", "message": "git scan failed"}
        """
        let message = try WireJSON.decoder.decode(WorkspaceAgentGitServerMessage.self, from: Data(json.utf8))
        #expect(message.type == .error)
        #expect(message.message == "git scan failed")
        #expect(message.scannedAt == nil)
        #expect(message.repositories == nil)
    }

    @Test("Unknown server message type decodes as unknown")
    func unknownServerType() throws {
        let json = """
        {"type": "ping"}
        """
        let message = try WireJSON.decoder.decode(WorkspaceAgentGitServerMessage.self, from: Data(json.utf8))
        #expect(message.type == .unknown("ping"))
        #expect(message.type.rawValue == "ping")
        #expect(!message.type.isKnown)
    }

    @Test("ChatDiffContents decodes with only chat_id")
    func diffContentsMinimal() throws {
        let json = """
        {"chat_id": "5a3c1f9e-0000-4000-8000-000000000001"}
        """
        let contents = try WireJSON.decoder.decode(ChatDiffContents.self, from: Data(json.utf8))
        #expect(contents.chatID == "5a3c1f9e-0000-4000-8000-000000000001")
        #expect(contents.provider == nil)
        #expect(contents.remoteOrigin == nil)
        #expect(contents.branch == nil)
        #expect(contents.pullRequestURL == nil)
        #expect(contents.diff == nil)
    }

    @Test("ChatCost decodes the counters")
    func chatCost() throws {
        let json = """
        {
          "chat_id": "5a3c1f9e-0000-4000-8000-000000000001",
          "total_cost_micros": 1250000,
          "request_count": 42,
          "unpriced_request_count": 3
        }
        """
        let cost = try WireJSON.decoder.decode(ChatCost.self, from: Data(json.utf8))
        #expect(cost.chatID == "5a3c1f9e-0000-4000-8000-000000000001")
        #expect(cost.totalCostMicros == 1_250_000)
        #expect(cost.requestCount == 42)
        #expect(cost.unpricedRequestCount == 3)
    }

    @Test("Captured chat costs decode, priced and unpriced")
    func capturedChatCost() throws {
        let priced = try Fixture.decode(ChatCost.self, "chat-cost", "captured-local-priced")
        #expect(priced.totalCostMicros == 1_122_804)
        #expect(priced.requestCount == 34)
        #expect(priced.unpricedRequestCount == 0)
        let unpriced = try Fixture.decode(ChatCost.self, "chat-cost", "captured-local-unpriced")
        #expect(unpriced.totalCostMicros == 0)
        #expect(unpriced.requestCount == 3)
        #expect(unpriced.unpricedRequestCount == 3)
    }

    @Test("The client refresh message encodes exactly its type")
    func clientRefreshEncodes() throws {
        let data = try WireJSON.encoder.encode(WorkspaceAgentGitClientMessage(type: .refresh))
        #expect(String(data: data, encoding: .utf8) == #"{"type":"refresh"}"#)
    }
}