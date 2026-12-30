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

    @Test("fork_change decodes activity and allows it to be absent")
    func forkChange() throws {
        let emptyChat = """
        {
            "id":"00000000-0000-0000-0000-000000000000",
            "organization_id":"00000000-0000-0000-0000-000000000000",
            "owner_id":"00000000-0000-0000-0000-000000000000",
            "last_model_config_id":"00000000-0000-0000-0000-000000000000",
            "title":"",
            "title_source":"",
            "title_updated_at":"0001-01-01T00:00:00Z",
            "status":"",
            "last_turn_summary":null,
            "summary":null,
            "created_at":"0001-01-01T00:00:00Z",
            "updated_at":"0001-01-01T00:00:00Z",
            "archived":false,
            "shared":false,
            "pin_order":0,
            "mcp_server_ids":null,
            "labels":null,
            "has_unread":false,
            "client_type":"",
            "children":null
        }
        """
        let payload = """
        {"kind":"fork_change","chat":\(emptyChat),"fork_change":{"chat_id":"root","root_chat_id":"root","facets":["activity"],"activity":[{"chat_id":"X","activity":{"active_subagents":0,"background_commands":0,"unanswered_questions":0,"waits_for_answer":true,"working":false,"active":false}}],"activity_read_at":"2026-01-01T00:00:00Z"}}
        """
        let event = try WireJSON.decoder.decode(ChatWatchEvent.self, from: Data(payload.utf8))
        #expect(event.kind == .forkChange)
        #expect(event.chat.children.isEmpty)
        let updates = try #require(event.forkChange?.activity)
        #expect(updates.count == 1)
        #expect(updates[0].chatID == "X")
        #expect(updates[0].activity.waitsForAnswer == true)

        var object = try JSONDecoder().decode([String: JSONValue].self, from: Data(payload.utf8))
        var forkChange = try #require(object["fork_change"]?.objectValue)
        forkChange["activity"] = nil
        object["fork_change"] = .object(forkChange)
        let withoutActivity = try WireJSON.decoder.decode(ChatWatchEvent.self, from: JSONEncoder().encode(object))
        #expect(withoutActivity.forkChange?.activity == nil)
    }

    @Test("Known event kind raw values round trip")
    func enumRoundTrip() {
        for kind in ChatWatchEventKind.knownCases {
            #expect(ChatWatchEventKind(rawValue: kind.rawValue) == kind)
        }
    }
}