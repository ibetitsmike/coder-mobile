import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

private let timestamp = Timestamp(rfc3339: "2026-01-01T00:00:00Z")!

private func message(
    id: Int64,
    content: [ChatMessagePart]? = nil,
    usage: ChatMessageUsage? = nil
) -> ChatMessage {
    ChatMessage(id: id, chatID: "chat-1", createdAt: timestamp, role: .assistant, content: content, usage: usage)
}

private func usage(
    input: Int64? = nil,
    output: Int64? = nil,
    reasoning: Int64? = nil,
    cacheCreation: Int64? = nil,
    cacheRead: Int64? = nil,
    contextLimit: Int64? = nil
) -> ChatMessageUsage {
    // ChatMessageUsage has no public memberwise init, so build it from wire
    // JSON; every field is optional, so absent keys decode as nil.
    var fields: [String] = []
    if let input { fields.append("\"input_tokens\":\(input)") }
    if let output { fields.append("\"output_tokens\":\(output)") }
    if let reasoning { fields.append("\"reasoning_tokens\":\(reasoning)") }
    if let cacheCreation { fields.append("\"cache_creation_tokens\":\(cacheCreation)") }
    if let cacheRead { fields.append("\"cache_read_tokens\":\(cacheRead)") }
    if let contextLimit { fields.append("\"context_limit\":\(contextLimit)") }
    let json = fields.isEmpty ? "{}" : "{\(fields.joined(separator: ","))}"
    return try! WireJSON.decoder.decode(ChatMessageUsage.self, from: Data(json.utf8))
}

private func summarizedResult(_ result: JSONValue? = nil, isError: Bool? = nil, toolName: String = "chat_summarized") -> ChatMessagePart {
    .toolResult(ChatToolResultPart(toolCallID: "call-1", toolName: toolName, result: result, isError: isError))
}

/// Context usage extraction from `chatHelpers.ts` and the percent, tone and
/// compact formatting helpers from `ContextUsageIndicator.tsx`.
@Suite("Context usage")
struct ContextUsageTests {
    @Test("Token counts sum without reasoning tokens, which providers include in output")
    func extractSums() {
        let extracted = extractContextUsageFromMessage(message(
            id: 1,
            usage: usage(input: 100, output: 200, reasoning: 50, cacheCreation: 10, cacheRead: 40, contextLimit: 100_000)
        ))
        #expect(extracted?.usedTokens == 350)
        #expect(extracted?.contextLimitTokens == 100_000)
        #expect(extracted?.inputTokens == 100)
        #expect(extracted?.outputTokens == 200)
        #expect(extracted?.cacheReadTokens == 40)
        #expect(extracted?.cacheCreationTokens == 10)
        #expect(extracted?.reasoningTokens == 50)
        #expect(extracted?.estimated == nil)
    }

    @Test("Missing components drop out of the sum, and no usage means no reading")
    func extractPartial() {
        let extracted = extractContextUsageFromMessage(message(id: 1, usage: usage(output: 0)))
        #expect(extracted?.usedTokens == 0)
        let empty = extractContextUsageFromMessage(message(id: 2, usage: usage()))
        #expect(empty?.usedTokens == nil)
        #expect(extractContextUsageFromMessage(message(id: 3, usage: nil)) == nil)
    }

    @Test("The newest usage wins when scanning from the end")
    func latestUsage() {
        let messages = [
            message(id: 1, usage: usage(input: 10, contextLimit: 50)),
            message(id: 2, content: [.text(ChatTextPart(text: "hi"))]),
            message(id: 3, usage: usage(input: 20, contextLimit: 60)),
        ]
        let latest = getLatestContextUsage(messages)
        #expect(latest?.usedTokens == 20)
        #expect(latest?.contextLimitTokens == 60)
        #expect(latest?.estimated == nil)
        #expect(getLatestContextUsage([]) == nil)
    }

    @Test("A clean chat_summarized result yields the estimated context usage")
    func summarizedEstimate() {
        let messages = [
            message(id: 1, usage: usage(input: 10, contextLimit: 50)),
            message(id: 2, content: [summarizedResult(.object([
                "estimated_context_tokens": .number(5_000),
                "context_limit_tokens": .number(100_000),
            ]))]),
        ]
        let latest = getLatestContextUsage(messages)
        #expect(latest?.usedTokens == 5_000)
        #expect(latest?.contextLimitTokens == 100_000)
        #expect(latest?.estimated == true)
    }

    @Test("The active context limit overrides the summarized estimate's limit")
    func activeLimitOverride() {
        let messages = [message(id: 1, content: [summarizedResult(.object([
            "estimated_context_tokens": .number(5_000),
            "context_limit_tokens": .number(100_000),
        ]))])]
        let latest = getLatestContextUsage(messages, activeContextLimit: 200_000)
        #expect(latest?.contextLimitTokens == 200_000)
    }

    @Test("A chat_cleared marker, an errored or call-side boundary, or a bad estimate means unknown")
    func clearedAndMalformedBoundaries() {
        let estimate = JSONValue.object([
            "estimated_context_tokens": .number(5_000),
            "context_limit_tokens": .number(100_000),
        ])
        let cleared = [
            message(id: 1, usage: usage(input: 10, contextLimit: 50)),
            message(id: 2, content: [summarizedResult(estimate, toolName: "chat_cleared")]),
        ]
        #expect(getLatestContextUsage(cleared) == nil)
        let errored = [message(id: 1, content: [summarizedResult(estimate, isError: true)])]
        #expect(getLatestContextUsage(errored) == nil)
        let callSide = [message(id: 1, content: [.toolCall(ChatToolCallPart(toolCallID: "call-1", toolName: "chat_summarized"))])]
        #expect(getLatestContextUsage(callSide) == nil)
        let zero = [message(id: 1, content: [summarizedResult(.object(["estimated_context_tokens": .number(0), "context_limit_tokens": .number(100)]))])]
        #expect(getLatestContextUsage(zero) == nil)
        let fractional = [message(id: 1, content: [summarizedResult(.object(["estimated_context_tokens": .number(1.5), "context_limit_tokens": .number(100)]))])]
        #expect(getLatestContextUsage(fractional) == nil)
        let noLimit = [message(id: 1, content: [summarizedResult(.object(["estimated_context_tokens": .number(5)]))])]
        #expect(getLatestContextUsage(noLimit) == nil)
        #expect(getLatestContextUsage([], activeContextLimit: 0) == nil)
    }

    @Test("A boundary deeper in history never hides newer reported usage")
    func boundaryBelowNewerUsage() {
        let messages = [
            message(id: 1, usage: usage(input: 10, contextLimit: 50)),
            message(id: 2, content: [summarizedResult(.object(["estimated_context_tokens": .number(5_000), "context_limit_tokens": .number(100)]), toolName: "chat_cleared")]),
            message(id: 3, usage: usage(input: 20, contextLimit: 60)),
        ]
        let latest = getLatestContextUsage(messages)
        #expect(latest?.usedTokens == 20)
        #expect(latest?.estimated == nil)
    }

    @Test("A summarized result may arrive as a JSON string")
    func stringEncodedResult() {
        let messages = [message(id: 1, content: [summarizedResult(.string(#"{"estimated_context_tokens":5000,"context_limit_tokens":100000}"#))])]
        let latest = getLatestContextUsage(messages)
        #expect(latest?.usedTokens == 5_000)
        #expect(latest?.contextLimitTokens == 100_000)
    }

    @Test("Percent is computed against a positive limit and rounded for the label")
    func percentAndRounding() {
        #expect(contextUsagePercent(ContextUsage(usedTokens: 1_750, contextLimitTokens: 10_000)) == 17.5)
        #expect(contextUsagePercent(ContextUsage(usedTokens: 0, contextLimitTokens: 10_000)) == 0)
        #expect(contextUsagePercent(ContextUsage(usedTokens: nil, contextLimitTokens: 10_000)) == nil)
        #expect(contextUsagePercent(ContextUsage(usedTokens: 100, contextLimitTokens: nil)) == nil)
        #expect(contextUsagePercent(ContextUsage(usedTokens: 100, contextLimitTokens: 0)) == nil)
        #expect(contextUsagePercent(ContextUsage(usedTokens: -1, contextLimitTokens: 100)) == nil)
        #expect(contextUsagePercentLabel(17.5) == "18%")
        #expect(contextUsagePercentLabel(17.4) == "17%")
        #expect(contextUsagePercentLabel(nil) == "--")
    }

    @Test("A large percent still produces a label")
    func largePercentLabel() {
        #expect(contextUsagePercentLabel(1e20) == "\(Int.max)%")
    }

    @Test("Tone thresholds: destructive at 95, warning at 90 percent of compaction")
    func levels() {
        #expect(contextUsageLevel(percentUsed: nil, compactionPercent: nil) == .normal)
        #expect(contextUsageLevel(percentUsed: 50, compactionPercent: nil) == .normal)
        #expect(contextUsageLevel(percentUsed: 89.9, compactionPercent: 100) == .normal)
        #expect(contextUsageLevel(percentUsed: 90, compactionPercent: 100) == .warning)
        #expect(contextUsageLevel(percentUsed: 94.9, compactionPercent: 100) == .warning)
        #expect(contextUsageLevel(percentUsed: 95, compactionPercent: 100) == .destructive)
        #expect(contextUsageLevel(percentUsed: 44, compactionPercent: 50) == .normal)
        #expect(contextUsageLevel(percentUsed: 45, compactionPercent: 50) == .warning)
        #expect(contextUsageLevel(percentUsed: 45, compactionPercent: nil) == .normal)
    }

    @Test("Compact formatting uses K and M suffixes and drops trailing .0")
    func compactFormatting() {
        #expect(formatTokenCountCompact(nil) == "--")
        #expect(formatTokenCountCompact(-1) == "--")
        #expect(formatTokenCountCompact(0) == "0")
        #expect(formatTokenCountCompact(999) == "999")
        #expect(formatTokenCountCompact(1_000) == "1K")
        #expect(formatTokenCountCompact(12_500) == "12.5K")
        #expect(formatTokenCountCompact(999_999) == "1000K")
        #expect(formatTokenCountCompact(1_000_000) == "1M")
        #expect(formatTokenCountCompact(1_040_000) == "1M")
        #expect(formatTokenCountCompact(1_500_000) == "1.5M")
        #expect(formatTokenCountCompact(2_000_000) == "2M")
    }

    @Test func sharedContextUsageContract() throws {
        struct Example: Decodable {
            struct Expected: Decodable {
                let used: Int?
                let limit: Int?
                let estimated: Bool
            }

            let name: String
            let messages: [ChatMessage]
            let activeLimit: Int?
            let expected: Expected
        }

        let examples = try Fixture.decode([Example].self, "contracts", "context-usage")
        #expect(!examples.isEmpty)
        for example in examples {
            let usage = getLatestContextUsage(example.messages, activeContextLimit: example.activeLimit)
            #expect(usage?.usedTokens == example.expected.used, "\(example.name)")
            #expect(usage?.contextLimitTokens == example.expected.limit, "\(example.name)")
            #expect((usage?.estimated ?? false) == example.expected.estimated, "\(example.name)")
        }
    }
}
