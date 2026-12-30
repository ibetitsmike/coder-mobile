import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

@Suite("Chat decoding")
struct ChatDecodingTests {
    @Test("Captured chat list decodes", arguments: ["captured-local"])
    func list(name: String) throws {
        let chats = try Fixture.decode([Chat].self, "chats-limit50", name)
        #expect(!chats.isEmpty)
        #expect(chats.allSatisfy { $0.status.isKnown })
        #expect(chats.allSatisfy { $0.parentChatID == nil })
        #expect(chats.contains { $0.diffStatus != nil })
    }

    @Test("Captured single chats decode", arguments: ["with-children", "with-diff-status", "no-children"])
    func single(name: String) throws {
        let chat = try Fixture.decode(Chat.self, "chat", name)
        #expect(!chat.id.isEmpty)
        if name == "with-children" {
            #expect(!chat.children.isEmpty)
            // The capture (a server newer than the pin) lists every descendant
            // under the root, so compare the root rather than the parent.
            #expect(chat.children.allSatisfy { $0.rootChatID == chat.id && $0.parentChatID != nil })
        }
    }

    @Test("Null MCP server ids and labels decode as empty, and a missing one still fails")
    func nullCollections() throws {
        var object = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        object["mcp_server_ids"] = .null
        object["labels"] = .null
        let chat = try WireJSON.decoder.decode(Chat.self, from: JSONEncoder().encode(object))
        #expect(chat.mcpServerIDs.isEmpty)
        #expect(chat.labels.isEmpty)
        object["mcp_server_ids"] = nil
        #expect(throws: DecodingError.self) { try WireJSON.decoder.decode(Chat.self, from: JSONEncoder().encode(object)) }
    }

    @Test("Automation id decodes a value and treats null and missing as nil")
    func automationID() throws {
        var object = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        func decode() throws -> Chat {
            try WireJSON.decoder.decode(Chat.self, from: JSONEncoder().encode(object))
        }

        object["automation_id"] = .string("automation-1")
        #expect(try decode().automationID == "automation-1")
        object["automation_id"] = .null
        #expect(try decode().automationID == nil)
        object["automation_id"] = nil
        #expect(try decode().automationID == nil)
    }

    @Test("Fork activity decodes when present and is nil when absent")
    func forkActivity() throws {
        var object = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        func decode() throws -> Chat {
            try WireJSON.decoder.decode(Chat.self, from: JSONEncoder().encode(object))
        }

        #expect(try decode().forkActivity == nil)
        object["fork_activity"] = .object(["waits_for_answer": .bool(true)])
        #expect(try decode().forkActivity?.waitsForAnswer == true)
    }

    @Test("Shown status needs the user only for an unarchived waiting chat")
    func shownStatus() throws {
        var chat = try Fixture.decode(Chat.self, "chat", "no-children")
        chat.status = .waiting
        chat.archived = false
        chat.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true)
        #expect(chat.shownStatus == .requiresAction)
        chat.forkActivity?.waitsForAnswer = false
        #expect(chat.shownStatus == .waiting)
        chat.forkActivity = nil
        #expect(chat.shownStatus == .waiting)
        chat.status = .running
        chat.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true)
        #expect(chat.shownStatus == .running)
        chat.status = .error
        #expect(chat.shownStatus == .error)
        chat.status = .waiting
        chat.archived = true
        #expect(chat.shownStatus == .waiting)
    }

    @Test("Asks while working only for an unarchived running or interrupting chat")
    func asksWhileWorking() throws {
        var chat = try Fixture.decode(Chat.self, "chat", "no-children")
        chat.archived = false
        chat.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true)

        chat.status = .running
        #expect(chat.asksWhileWorking)
        chat.status = .interrupting
        #expect(chat.asksWhileWorking)
        chat.status = .running
        chat.forkActivity?.waitsForAnswer = false
        #expect(!chat.asksWhileWorking)
        chat.forkActivity = nil
        #expect(!chat.asksWhileWorking)
        chat.status = .waiting
        chat.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true)
        #expect(!chat.asksWhileWorking)
        chat.status = .running
        chat.archived = true
        #expect(!chat.asksWhileWorking)
    }

    @Test("Unknown enum values and extra fields decode")
    func forwardCompatible() throws {
        var object = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("chat", "no-children"))
        object["status"] = .string("teleporting")
        object["title_source"] = .string("oracle")
        object["field_from_the_future"] = .object(["nested": .bool(true)])
        let data = try JSONEncoder().encode(object)
        let chat = try WireJSON.decoder.decode(Chat.self, from: data)
        #expect(chat.status == .unknown("teleporting"))
        #expect(chat.status.rawValue == "teleporting")
        #expect(chat.titleSource == .unknown("oracle"))
    }

    @Test("Known enum raw values round trip")
    func enumRoundTrip() {
        for status in ChatStatus.knownCases {
            #expect(ChatStatus(rawValue: status.rawValue) == status)
        }
        #expect(ChatStatus(rawValue: "requires_action") == .requiresAction)
    }
}

@Suite("Timestamp")
struct TimestampTests {
    @Test("Parses nanosecond fractions and offsets")
    func parse() throws {
        let a = try #require(Timestamp(rfc3339: "2026-11-19T12:34:56.123456789Z"))
        let b = try #require(Timestamp(rfc3339: "2026-11-19T12:34:56.123456788Z"))
        #expect(b < a)
        #expect(a.nanoseconds == 123_456_789)
        let c = try #require(Timestamp(rfc3339: "2026-11-19T14:34:56.5+02:00"))
        #expect(c.seconds == a.seconds)
        #expect(c.nanoseconds == 500_000_000)
        #expect(Timestamp(rfc3339: "2026-11-19") == nil)
        #expect(Timestamp(rfc3339: "0001-01-01T00:00:00Z") != nil)
    }

    @Test("Matches Foundation for whole seconds")
    func matchesFoundation() throws {
        let ts = try #require(Timestamp(rfc3339: "2024-02-29T23:59:59Z"))
        let date = try #require(ISO8601DateFormatter().date(from: "2024-02-29T23:59:59Z"))
        #expect(ts.date == date)
        #expect(Timestamp(date: date).rawValue == "2024-02-29T23:59:59Z")
    }

    @Test("Encodes the original string")
    func encodesRaw() throws {
        let data = try JSONEncoder().encode(Timestamp(rfc3339: "2026-01-02T03:04:05.000000100Z"))
        #expect(String(data: data, encoding: .utf8) == "\"2026-01-02T03:04:05.000000100Z\"")
    }
}
