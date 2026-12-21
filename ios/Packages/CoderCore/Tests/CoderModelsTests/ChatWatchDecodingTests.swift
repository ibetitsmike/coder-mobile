import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

@Suite("ChatWatchEvent decoding")
struct ChatWatchDecodingTests {
    @Test("status_change carries the chat")
    func statusChange() throws {
        let chat = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        let chatJSON = String(data: try JSONEncoder().encode(chat), encoding: .utf8)!
        let event = try WireJSON.decoder.decode(ChatWatchEvent.self, from: Data("{\"kind\":\"status_change\",\"chat\":\(chatJSON)}".utf8))
        #expect(event.kind == .statusChange)
        #expect(event.kind.isKnown)
        #expect(!event.chat.id.isEmpty)
        #expect(event.toolCalls == nil)
        #expect(event.changedDiffStatus == nil)
    }

    @Test("diff_status_change with a tombstone status decodes the required zero fields")
    func diffStatusChangeTombstone() throws {
        let chat = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        let chatJSON = String(data: try JSONEncoder().encode(chat), encoding: .utf8)!
        let payload = """
        {"kind":"diff_status_change","chat":\(chatJSON),"changed_diff_status":{"ref":{"remote_origin":"https://github.com/coder/coder.git","git_branch":"jordan/fix"},"status":{"chat_id":"0f0e1d2c-0000-4000-8000-000000000001","pull_request_title":"","pull_request_draft":false,"changes_requested":false,"additions":0,"deletions":0,"changed_files":0}}}
        """
        let event = try WireJSON.decoder.decode(ChatWatchEvent.self, from: Data(payload.utf8))
        let changed = try #require(event.changedDiffStatus)
        #expect(changed.ref.remoteOrigin == "https://github.com/coder/coder.git")
        #expect(changed.ref.gitBranch == "jordan/fix")
        let status = try #require(changed.status)
        #expect(status.chatID == "0f0e1d2c-0000-4000-8000-000000000001")
        #expect(status.pullRequestTitle == "")
        #expect(status.pullRequestDraft == false)
        #expect(status.changesRequested == false)
        #expect(status.additions == 0)
        #expect(status.deletions == 0)
        #expect(status.changedFiles == 0)
    }

    @Test("diff_status_change with a null status decodes with no status")
    func diffStatusChangeNullStatus() throws {
        let chat = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        let chatJSON = String(data: try JSONEncoder().encode(chat), encoding: .utf8)!
        let payload = """
        {"kind":"diff_status_change","chat":\(chatJSON),"changed_diff_status":{"ref":{"remote_origin":"https://github.com/coder/coder.git","git_branch":"main"},"status":null}}
        """
        let event = try WireJSON.decoder.decode(ChatWatchEvent.self, from: Data(payload.utf8))
        let changed = try #require(event.changedDiffStatus)
        #expect(changed.status == nil)
        #expect(changed.ref.gitBranch == "main")
    }

    @Test("An unknown event kind decodes to .unknown and keeps the chat")
    func unknownKind() throws {
        let chat = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        let chatJSON = String(data: try JSONEncoder().encode(chat), encoding: .utf8)!
        let event = try WireJSON.decoder.decode(ChatWatchEvent.self, from: Data("{\"kind\":\"future_kind\",\"chat\":\(chatJSON)}".utf8))
        #expect(event.kind == .unknown("future_kind"))
        #expect(event.kind.rawValue == "future_kind")
        #expect(!event.kind.isKnown)
    }

    @Test("action_required carries pending tool calls")
    func actionRequired() throws {
        let chat = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        let chatJSON = String(data: try JSONEncoder().encode(chat), encoding: .utf8)!
        let payload = """
        {"kind":"action_required","chat":\(chatJSON),"tool_calls":[{"tool_call_id":"call_1","tool_name":"run_tests","args":"{\\"dir\\":\\"Packages\\"}"}]}
        """
        let event = try WireJSON.decoder.decode(ChatWatchEvent.self, from: Data(payload.utf8))
        #expect(event.kind == .actionRequired)
        let toolCalls = try #require(event.toolCalls)
        #expect(toolCalls.count == 1)
        #expect(toolCalls[0].toolCallID == "call_1")
        #expect(toolCalls[0].toolName == "run_tests")
        #expect(toolCalls[0].args == "{\"dir\":\"Packages\"}")
    }

    @Test("Known event kind raw values round trip")
    func enumRoundTrip() {
        for kind in ChatWatchEventKind.knownCases {
            #expect(ChatWatchEventKind(rawValue: kind.rawValue) == kind)
        }
    }
}