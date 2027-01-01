import CoderModels
import Foundation

// Ports of the render types in AP/components/ChatConversation/types.ts.

/// A URL shown as a pill, either a found page or an answer citation (`types.ts:4-5`).
public struct SourceLink: Hashable, Sendable {
    public var url: String
    public var title: String

    public init(url: String, title: String) {
        self.url = url
        self.title = title
    }
}

/// One renderable block of assistant or user content (`types.ts:51-78`).
public enum RenderBlock: Hashable, Sendable {
    /// Answer text. `beforeProviderTool` is set when a hidden provider-executed
    /// call followed this text, so later text starts a new block. `narration`
    /// marks commentary on the model's own work.
    case response(text: String, beforeProviderTool: Bool = false, narration: Bool = false)
    case thinking(text: String)
    case tool(id: String)
    case file(ChatFilePart)
    case fileReference(ChatFileReferencePart)
    case workspaceFileReference(ChatWorkspaceFileReferencePart)
    case skillInvocation(ChatSkillInvocationPart)
    case sources([SourceLink])

    var isSources: Bool {
        if case .sources = self { return true }
        return false
    }

    var toolID: String? {
        if case .tool(let id) = self { return id }
        return nil
    }
}

/// `MergedTool["status"]`.
public enum ToolStatus: String, Hashable, Sendable {
    case completed
    case error
    case running
}

/// `ParsedToolCall` (`types.ts:7-18`).
public struct ParsedToolCall: Hashable, Sendable {
    public var id: String
    public var name: String
    public var args: JSONValue?
    public var parsedCommands: [[String]]?
    public var mcpServerConfigID: String?
    public var hookRewritten: Bool?
    public var startedAt: Timestamp?
    public var providerExecuted: Bool?
    public var foundPages: [SourceLink]?
}

/// `ParsedToolResult` (`types.ts:20-27`).
public struct ParsedToolResult: Hashable, Sendable {
    public var id: String
    public var name: String
    public var result: JSONValue?
    public var isError: Bool
    public var isMedia: Bool?
    public var mcpServerConfigID: String?
    public var endedAt: Timestamp?
}

/// A tool call joined with its result, as a card renders it (`types.ts:29-49`).
public struct MergedTool: Hashable, Sendable, Identifiable {
    public enum Signal: String, Hashable, Sendable {
        case kill
        case terminate
    }

    public var id: String
    public var name: String
    public var args: JSONValue?
    public var result: JSONValue?
    /// Streamed advisor reasoning, present only while the tool runs.
    public var reasoning: String?
    public var isError: Bool
    public var isMedia: Bool?
    public var status: ToolStatus
    public var mcpServerConfigID: String?
    public var modelIntent: String?
    public var parsedCommands: [[String]]?
    public var hookRewritten: Bool?
    /// Set when a `process_signal` killed or terminated this process.
    public var killedBySignal: Signal?
    /// When the model emitted the call.
    public var startedAt: Timestamp?
    public var endedAt: Timestamp?
    public var providerExecuted: Bool?
    public var foundPages: [SourceLink]?
    /// Set on a `bash` call while its arguments stream.
    public var hasPartialArgs = false
    /// The message of a `bash` call. The stream's calls have none yet.
    var messageID: Int64?

    public init(
        id: String,
        name: String,
        args: JSONValue? = nil,
        result: JSONValue? = nil,
        reasoning: String? = nil,
        isError: Bool = false,
        isMedia: Bool? = nil,
        status: ToolStatus,
        mcpServerConfigID: String? = nil,
        modelIntent: String? = nil,
        parsedCommands: [[String]]? = nil,
        hookRewritten: Bool? = nil,
        killedBySignal: Signal? = nil,
        startedAt: Timestamp? = nil,
        endedAt: Timestamp? = nil,
        providerExecuted: Bool? = nil,
        foundPages: [SourceLink]? = nil
    ) {
        self.id = id
        self.name = workspaceToolName(name, serverID: mcpServerConfigID)
        self.args = args
        self.result = result
        self.reasoning = reasoning
        self.isError = isError
        self.isMedia = isMedia
        self.status = status
        self.mcpServerConfigID = mcpServerConfigID
        self.modelIntent = modelIntent
        self.parsedCommands = parsedCommands
        self.hookRewritten = hookRewritten
        self.killedBySignal = killedBySignal
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.providerExecuted = providerExecuted
        self.foundPages = foundPages
    }
}

/// `ParsedMessageContent` (`types.ts:80-94`).
public struct ParsedMessageContent: Hashable, Sendable {
    public var markdown = ""
    public var reasoning = ""
    public var toolCalls: [ParsedToolCall] = []
    public var toolResults: [ParsedToolResult] = []
    public var tools: [MergedTool] = []
    public var blocks: [RenderBlock] = []
    /// After each content part, the index of the newest block, or -1 while
    /// there is none, so a part that renders nothing maps to the block before it.
    public var partBlockIndices: [Int] = []
    public var sources: [SourceLink] = []
    public var hookNotices: [String] = []

    public init() {}
}

/// `ParsedMessageEntry` (`types.ts:96-102`).
public struct ParsedMessageEntry: Hashable, Sendable, Identifiable {
    public var message: ChatMessage
    public var parsed: ParsedMessageContent
    /// IDs of the messages folded into this entry when consecutive
    /// `read_file` runs are merged into one row.
    public var mergedFrom: [Int64]?
    /// When the newest merged message was created, as `message` is the oldest.
    var latestCreatedAt: Timestamp?

    public var id: Int64 { message.id }
}

/// The server's "waiting before retry" notice (`types.ts:106-112`).
public struct RetryState: Hashable, Sendable {
    public var attempt: Int
    public var error: String
    public var kind: ChatErrorKind
    public var provider: String?
    public var retryingAt: Timestamp?
}

/// A map that keeps insertion order, standing in for the string-keyed
/// object records the web stream state uses (`Object.values` order).
public struct OrderedRecord<Value: Hashable & Sendable>: Hashable, Sendable {
    public private(set) var keys: [String] = []
    private var storage: [String: Value] = [:]

    public init() {}

    public subscript(key: String) -> Value? {
        get { storage[key] }
        set {
            if let newValue {
                if storage.updateValue(newValue, forKey: key) == nil {
                    keys.append(key)
                }
            } else if storage.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    public var values: [Value] { keys.compactMap { storage[$0] } }
    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }

    func filter(_ isIncluded: (String) -> Bool) -> OrderedRecord {
        var next = OrderedRecord()
        for key in keys where isIncluded(key) {
            next[key] = storage[key]
        }
        return next
    }
}

/// A streamed tool call (`types.ts:120-131`).
public struct StreamToolCall: Hashable, Sendable {
    public var id: String
    public var name: String
    public var args: JSONValue?
    public var argsRaw: String?
    public var parsedCommands: [[String]]?
    public var mcpServerConfigID: String?
    public var modelIntent: String?
    public var startedAt: Timestamp?
    public var providerExecuted: Bool?
    public var foundPages: [SourceLink]?
}

/// A streamed tool result (`types.ts:133-145`).
public struct StreamToolResult: Hashable, Sendable {
    public var id: String
    public var name: String
    public var result: JSONValue?
    public var resultRaw: String?
    /// Reasoning deltas so far; nil when none arrived or the result is final.
    public var reasoning: String?
    public var isError: Bool
    public var isMedia: Bool?
    /// True while result or reasoning deltas are still accumulating.
    public var isStreaming: Bool?
    public var mcpServerConfigID: String?
    public var endedAt: Timestamp?
}

/// The in-progress assistant output (`types.ts:147-158`).
public struct StreamState: Hashable, Sendable {
    public var blocks: [RenderBlock] = []
    public var toolCalls = OrderedRecord<StreamToolCall>()
    public var toolResults = OrderedRecord<StreamToolResult>()
    public var sources: [SourceLink] = []
    public var thinkingStartedAt: Timestamp?
    public var thinkingEndedAt: Timestamp?
    public var startedAt: Timestamp?
    /// Set by a provider-executed result, so a search counts as a step even
    /// before or without citations.
    public var providerToolRan: Bool?

    /// The output as it is, with nothing in it still arriving.
    public var settled: StreamState {
        var copy = self
        for key in toolResults.keys {
            var result = toolResults[key]!
            result.isStreaming = false
            copy.toolResults[key] = result
        }
        return copy
    }

    public init() {}
}
