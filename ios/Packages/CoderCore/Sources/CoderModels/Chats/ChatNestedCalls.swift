import Foundation

/// One call that a `bash` command of the chat made (codersdk/fork_chat_nested_calls.go in ibetitsmike/coder).
public struct ChatNestedCall: Codable, Hashable, Sendable {
    /// The `bash` call it belongs to, and its own ID.
    public struct Key: Codable, Hashable, Sendable {
        public var assistantMessageID: Int64
        public var providerCallID: String
        public var requestID: String

        public init(assistantMessageID: Int64, providerCallID: String, requestID: String) {
            self.assistantMessageID = assistantMessageID
            self.providerCallID = providerCallID
            self.requestID = requestID
        }

        enum CodingKeys: String, CodingKey {
            case assistantMessageID = "assistant_message_id", providerCallID = "provider_call_id", requestID = "request_id"
        }
    }

    public var key: Key
    public var toolID: String
    public var rewrittenBy: String?
    public var state: String
    public var seq: Int64
    public var input: JSONValue?
    public var result: Result?
    /// The result for the user, when it differs from the one for the model.
    public var userResult: JSONValue?
    public var createdAt: Timestamp

    public init(key: Key, toolID: String, rewrittenBy: String?, state: String, seq: Int64, input: JSONValue?, result: Result?, createdAt: Timestamp, userResult: JSONValue? = nil) {
        self.key = key
        self.toolID = toolID
        self.rewrittenBy = rewrittenBy
        self.state = state
        self.seq = seq
        self.input = input
        self.result = result
        self.createdAt = createdAt
        self.userResult = userResult
    }

    enum CodingKeys: String, CodingKey {
        case key, toolID = "tool_id", rewrittenBy = "rewritten_by", state, seq, input, result, userResult = "user_result"
        case createdAt = "created_at"
    }

    public struct Result: Codable, Hashable, Sendable {
        public var status: String
        public var content: [Content]?
        public var error: Failure?
        public var notices: [String]?

        public init(status: String, content: [Content]?, error: Failure? = nil, notices: [String]? = nil) {
            self.status = status
            self.content = content
            self.error = error
            self.notices = notices
        }

        enum CodingKeys: String, CodingKey { case status, content, error, notices }

        public struct Failure: Codable, Hashable, Sendable {
            public var message: String?

            public init(message: String?) { self.message = message }

            enum CodingKeys: String, CodingKey { case message }
        }

        public struct Content: Codable, Hashable, Sendable {
            public var type: String
            public var json: JSONValue?
            public var text: String?

            public init(type: String, json: JSONValue?, text: String?) {
                self.type = type
                self.json = json
                self.text = text
            }

            enum CodingKeys: String, CodingKey { case type, json, text }
        }
    }
}

public struct ChatNestedCallSnapshot: Codable, Hashable, Sendable {
    public var calls: [ChatNestedCall]
    public var nextPage: String?
    /// The watch goes on from here.
    public var cursor: Int64?

    public init(calls: [ChatNestedCall], nextPage: String? = nil, cursor: Int64? = nil) {
        self.calls = calls
        self.nextPage = nextPage
        self.cursor = cursor
    }

    enum CodingKeys: String, CodingKey { case calls, nextPage = "next_page", cursor }
}

/// One message of the watch.
public struct ChatNestedCallEvent: Decodable, Hashable, Sendable {
    public var cursor: Int64
    /// Nil when the app cannot read it. The cursor still counts.
    public var call: ChatNestedCall?

    public init(cursor: Int64, call: ChatNestedCall?) {
        self.cursor = cursor
        self.call = call
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try values.decode(Int64.self, forKey: .cursor)
        call = try? values.decodeIfPresent(ChatNestedCall.self, forKey: .call)
    }

    private enum CodingKeys: String, CodingKey { case cursor, call }
}
