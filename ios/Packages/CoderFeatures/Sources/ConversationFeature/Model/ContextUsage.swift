import CoderModels
import Foundation

// Port of the context usage helpers in AP/components/ChatConversation/chatHelpers.ts
// (lines 9-91) and the non-UI helpers of ContextUsageIndicator.tsx. The React
// indicator itself is not ported.

/// Mirrors the token-bearing fields of `AgentContextUsage`
/// (`ContextUsageIndicator.tsx:48-62`). `estimated` is nil except where the
/// usage is reconstructed after a compaction boundary. `compactionThreshold`
/// and `context` stay web-only: they come from UI state, not chat messages.
public struct ContextUsage: Hashable, Sendable {
    public var usedTokens: Int?
    public var estimated: Bool?
    public var contextLimitTokens: Int?
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var cacheReadTokens: Int?
    public var cacheCreationTokens: Int?
    // Part of outputTokens, so usedTokens does not add it.
    public var reasoningTokens: Int?

    public init(
        usedTokens: Int? = nil,
        estimated: Bool? = nil,
        contextLimitTokens: Int? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        cacheReadTokens: Int? = nil,
        cacheCreationTokens: Int? = nil,
        reasoningTokens: Int? = nil
    ) {
        self.usedTokens = usedTokens
        self.estimated = estimated
        self.contextLimitTokens = contextLimitTokens
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.reasoningTokens = reasoningTokens
    }
}

/// `extractContextUsageFromMessage` (`chatHelpers.ts:9-47`).
public func extractContextUsageFromMessage(_ message: ChatMessage) -> ContextUsage? {
    guard let usage = message.usage else {
        return nil
    }

    // reasoning_tokens is not added: every provider on the chat path counts it
    // inside output_tokens (CODAGT-1350).
    let components = [
        usage.inputTokens,
        usage.outputTokens,
        usage.cacheReadTokens,
        usage.cacheCreationTokens,
    ].compactMap { $0 }
    let usedTokens = components.isEmpty ? nil : Int(exactly: components.reduce(0, +))

    return ContextUsage(
        usedTokens: usedTokens,
        contextLimitTokens: usage.contextLimit.flatMap { Int(exactly: $0) },
        inputTokens: usage.inputTokens.flatMap { Int(exactly: $0) },
        outputTokens: usage.outputTokens.flatMap { Int(exactly: $0) },
        cacheReadTokens: usage.cacheReadTokens.flatMap { Int(exactly: $0) },
        cacheCreationTokens: usage.cacheCreationTokens.flatMap { Int(exactly: $0) },
        reasoningTokens: usage.reasoningTokens.flatMap { Int(exactly: $0) }
    )
}

private func isContextBoundaryTool(_ toolName: String?) -> Bool {
    toolName == "chat_summarized" || toolName == "chat_cleared"
}

/// `Number.isSafeInteger`.
private func isSafeInteger(_ value: Double) -> Bool {
    value == value.rounded(.towardZero) && abs(value) <= 9_007_199_254_740_991
}

/// `getLatestContextUsage` (`chatHelpers.ts:49-91`): scans from the end for
/// the newest message that reports usage. A `chat_summarized` tool result
/// carries an estimate; a `chat_cleared` marker, an errored summary or a
/// malformed estimate means the context is unknown. Older messages past a
/// boundary are never read, so pre-compaction usage cannot leak through.
public func getLatestContextUsage(_ messages: [ChatMessage], activeContextLimit: Int? = nil) -> ContextUsage? {
    for message in messages.reversed() {
        let boundary = (message.content ?? []).first { part in
            switch part {
            case .toolCall(let call): isContextBoundaryTool(call.toolName)
            case .toolResult(let result): isContextBoundaryTool(result.toolName)
            default: false
            }
        }
        if let boundary {
            // Only a clean chat_summarized result carries a usable estimate.
            guard case .toolResult(let result) = boundary,
                  result.toolName == "chat_summarized",
                  result.isError != true
            else {
                return nil
            }
            let record = parseArgs(result.result)
            let usedTokens = asNumber(record?["estimated_context_tokens"])
            let contextLimitTokens = activeContextLimit.map(Double.init)
                ?? asNumber(record?["context_limit_tokens"])
            if let usedTokens, isSafeInteger(usedTokens), usedTokens > 0,
               let contextLimitTokens, contextLimitTokens > 0
            {
                return ContextUsage(
                    usedTokens: Int(exactly: usedTokens),
                    estimated: true,
                    contextLimitTokens: Int(exactly: contextLimitTokens)
                )
            }
            return nil
        }

        if let usage = extractContextUsageFromMessage(message) {
            return usage
        }
    }
    return nil
}

/// `hasFiniteTokenValue`: a token count that is a usable number.
private func hasFiniteTokenValue(_ value: Int?) -> Bool {
    value != nil && value! >= 0
}

/// The percent of the context limit used (`ContextUsageIndicator.tsx:273-278`),
/// or nil when either number is missing or the limit is not positive.
public func contextUsagePercent(_ usage: ContextUsage) -> Double? {
    guard let usedTokens = usage.usedTokens, hasFiniteTokenValue(usedTokens),
          let contextLimitTokens = usage.contextLimitTokens, hasFiniteTokenValue(contextLimitTokens),
          contextLimitTokens > 0
    else {
        return nil
    }
    return (Double(usedTokens) / Double(contextLimitTokens)) * 100
}

/// The rounded percent label (`ContextUsageIndicator.tsx:291-292`).
public func contextUsagePercentLabel(_ percent: Double?) -> String {
    guard let percent else {
        return "--"
    }
    return "\(Int(clampingRounded: percent))%"
}

/// The indicator tone, mirroring `getIndicatorToneClassName`
/// (`ContextUsageIndicator.tsx:122-136`): secondary text when unknown or
/// comfortable, warning at 90 percent of the compaction threshold, destructive
/// at 95 percent of the limit.
public enum ContextUsageLevel: Comparable, Hashable, Sendable {
    case normal
    case warning
    case destructive
}

public func contextUsageLevel(percentUsed: Double?, compactionPercent: Double?) -> ContextUsageLevel {
    guard let percentUsed else {
        return .normal
    }
    if percentUsed >= 95 {
        return .destructive
    }
    if percentUsed >= (compactionPercent ?? 100) * 0.9 {
        return .warning
    }
    return .normal
}

/// `formatTokenCountCompact` (`ContextUsageIndicator.tsx:107-120`): 12.5K and
/// 1M shapes, or "--" for an unusable value.
public func formatTokenCountCompact(_ value: Int?) -> String {
    guard let value, value >= 0 else {
        return "--"
    }
    if value >= 1_000_000 {
        return compactFraction(Double(value) / 1_000_000) + "M"
    }
    if value >= 1_000 {
        return compactFraction(Double(value) / 1_000) + "K"
    }
    return String(value)
}

/// The whole or one-decimal body of a compact token count, dropping a trailing
/// ".0" the way the web's `toFixed(1).replace(/\.0$/, "")` does.
private func compactFraction(_ value: Double) -> String {
    if value == value.rounded() {
        return String(Int(value))
    }
    let fixed = String(format: "%.1f", value)
    if fixed.hasSuffix(".0") {
        return String(fixed.dropLast(2))
    }
    return fixed
}