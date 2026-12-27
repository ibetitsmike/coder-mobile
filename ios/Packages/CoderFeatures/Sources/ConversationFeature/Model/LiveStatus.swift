import CoderModels
import CoderRealtime
import Foundation

// Ports of AP/components/ChatConversation/liveStatusModel.ts and
// chatStatusHelpers.ts.

enum ErrorTitleMode {
    case retry
    case error
}

/// `getErrorTitle` (`chatStatusHelpers.ts:26-58`).
func errorTitle(_ kind: ChatErrorKind, mode: ErrorTitleMode) -> String {
    let key: String
    switch kind {
    case .overloaded: key = "overloaded"
    case .rateLimit: key = "rateLimit"
    case .timeout: key = "timeout"
    case .streamSilenceTimeout: key = "streamSilenceTimeout"
    case .auth: key = "auth"
    case .config: key = "config"
    case .usageLimit: key = "usageLimit"
    case .missingKey: key = "missingKey"
    case .providerDisabled: key = "providerDisabled"
    case .contentFilter: key = "contentFilter"
    case .hookDispatchFailed: key = "hookDispatchFailed"
    case .hookDenied: key = "hookDenied"
    default: key = mode == .retry ? "retryDefault" : "errorDefault"
    }
    return L10n.string("conversation.errorTitle.\(key)")
}

/// `normalizeProvider` (`chatStatusHelpers.ts:7-24`).
private func normalizeProvider(_ provider: String?) -> String? {
    guard let normalized = nonEmpty(provider?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    else { return nil }
    switch normalized {
    case "azure openai", "azure-openai": return "azure"
    case "openai compat", "openai compatible", "openai_compat": return "openai-compat"
    default: return normalized
    }
}

/// `getProviderStatusURL` (`chatStatusHelpers.ts:60-69`).
func providerStatusURL(kind: ChatErrorKind, provider: String?) -> URL? {
    guard kind == .overloaded, normalizeProvider(provider) == "anthropic" else { return nil }
    return URL(string: "https://status.anthropic.com")
}

/// `LiveStatusModel` (`liveStatusModel.ts:13-43`).
public struct LiveStatus: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case idle
        case starting
        case streaming
        case interrupting
        case retrying(RetryState)
        case reconnecting(ReconnectSchedule)
        case failed(ChatDetailError)
    }

    public var phase: Phase
    public var hasAccumulatedOutput: Bool

    /// `shouldRenderLiveAssistant` (`liveStatusModel.ts:45-53`).
    public var rendersLiveAssistant: Bool {
        switch phase {
        case .streaming, .starting, .interrupting, .retrying, .reconnecting: true
        case .idle, .failed: hasAccumulatedOutput
        }
    }

    public var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }
}

/// `deriveLiveStatus` (`liveStatusModel.ts:107-160`).
func deriveLiveStatus(
    streamState: StreamState?,
    retryState: RetryState?,
    reconnectState: ReconnectSchedule?,
    streamError: ChatDetailError?,
    persistedError: ChatDetailError?,
    isAwaitingFirstStreamChunk: Bool,
    chatStatus: ChatStatus?,
    isStale: Bool = false
) -> LiveStatus {
    let hasAccumulatedOutput = !(streamState?.blocks.isEmpty ?? true)
    // The stream is cleared on error, so leftover blocks are stale.
    let showOutput = chatStatus == .error ? false : hasAccumulatedOutput

    if let retryState { return LiveStatus(phase: .retrying(retryState), hasAccumulatedOutput: showOutput) }
    if let streamError { return LiveStatus(phase: .failed(streamError), hasAccumulatedOutput: showOutput) }
    if let reconnectState { return LiveStatus(phase: .reconnecting(reconnectState), hasAccumulatedOutput: showOutput) }
    // The interrupt outranks stream leftovers: while the worker drains an
    // interruption, the transcript must not claim the agent still writes.
    if chatStatus == .interrupting {
        return LiveStatus(phase: isStale ? .idle : .interrupting, hasAccumulatedOutput: hasAccumulatedOutput)
    }
    if isAwaitingFirstStreamChunk {
        return LiveStatus(phase: isStale ? .idle : .starting, hasAccumulatedOutput: hasAccumulatedOutput)
    }
    if streamState != nil && chatStatus != .error {
        return LiveStatus(phase: isStale ? .idle : .streaming, hasAccumulatedOutput: hasAccumulatedOutput)
    }
    if let persistedError { return LiveStatus(phase: .failed(persistedError), hasAccumulatedOutput: showOutput) }
    return LiveStatus(phase: .idle, hasAccumulatedOutput: showOutput)
}

/// `shouldShowGenericThinking` (`streamingActivity.ts:12-24`).
func showsGenericThinking(phase: LiveStatus.Phase, blocks: [RenderBlock], tools: [MergedTool]) -> Bool {
    switch phase {
    case .starting:
        return true
    case .streaming:
        let hasText = blocks.contains { block in
            switch block {
            case .response, .thinking: true
            default: false
            }
        }
        return !hasText && !tools.contains { $0.status == .running }
    default:
        return false
    }
}
