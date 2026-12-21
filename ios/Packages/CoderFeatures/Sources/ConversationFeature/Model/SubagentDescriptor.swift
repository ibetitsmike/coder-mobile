import CoderModels
import Foundation

// Port of ChatElements/tools/subagentDescriptor.ts.

public enum SubagentAction: String, Hashable, Sendable {
    case spawn
    case wait
    case message
    case interrupt
}

public enum SubagentVariant: String, Hashable, Sendable {
    case general
    case explore
    case computerUse = "computer_use"

    /// `subagentCatalog` (`subagentDescriptor.ts:21-43`).
    var fallbackTitleKey: String {
        switch self {
        case .general: "conversation.subagent.fallback.general"
        case .explore: "conversation.subagent.fallback.explore"
        case .computerUse: "conversation.subagent.fallback.computerUse"
        }
    }

    public var usesMonitorIcon: Bool { self == .computerUse }
}

public struct SubagentDescriptor: Hashable, Sendable {
    public var action: SubagentAction
    public var variant: SubagentVariant
    public var title: String
    public var fallbackTitle: String
    /// Set only when the spawn args explicitly selected a model.
    public var modelID: String?
    /// Set only when the spawn args explicitly pinned a reasoning effort.
    public var reasoningEffort: String?
}

/// `actionByToolName` (`subagentDescriptor.ts:45-56`).
private let actionByToolName: [String: SubagentAction] = [
    "spawn_agent": .spawn,
    "spawn_explore_agent": .spawn,
    "spawn_computer_use_agent": .spawn,
    // Legacy persisted tool name from the pre-rename unified contract.
    "spawn_subagent": .spawn,
    "wait_agent": .wait,
    "message_agent": .message,
    // Legacy persisted tool name kept so old chat histories still render.
    "close_agent": .interrupt,
    "interrupt_agent": .interrupt,
]

private let variantBySpawnToolName: [String: SubagentVariant] = [
    "spawn_explore_agent": .explore,
    "spawn_computer_use_agent": .computerUse,
]

private func normalizeSubagentVariant(_ value: JSONValue?) -> SubagentVariant? {
    SubagentVariant(rawValue: trimmed(asString(value)).lowercased())
}

public func isSubagentToolName(_ name: String) -> Bool {
    actionByToolName[name] != nil
}

/// `getSubagentChatId` (`subagentDescriptor.ts:88-101`).
public func subagentChatID(args: JSONValue?, result: JSONValue?) -> String {
    nonEmpty(trimmed(asString(parseArgs(result)?["chat_id"])))
        ?? trimmed(asString(parseArgs(args)?["chat_id"]))
}

/// `getProvidedSubagentTitle` (`subagentDescriptor.ts:103-115`).
public func providedSubagentTitle(args: JSONValue?, result: JSONValue?) -> String {
    nonEmpty(trimmed(asString(parseArgs(result)?["title"])))
        ?? trimmed(asString(parseArgs(args)?["title"]))
}

/// `getSubagentDescriptor` (`subagentDescriptor.ts:117-170`).
public func subagentDescriptor(
    name: String,
    args: JSONValue?,
    result: JSONValue?,
    inferredVariant: SubagentVariant? = nil
) -> SubagentDescriptor? {
    guard let action = actionByToolName[name] else { return nil }
    let resultRecord = parseArgs(result)
    let argsRecord = parseArgs(args)
    let variant = normalizeSubagentVariant(resultRecord?["type"])
        ?? normalizeSubagentVariant(argsRecord?["type"])
        // Legacy persisted payloads used subagent_type.
        ?? normalizeSubagentVariant(resultRecord?["subagent_type"])
        ?? normalizeSubagentVariant(argsRecord?["subagent_type"])
        ?? variantBySpawnToolName[name]
        ?? inferredVariant
        ?? .general
    let fallbackTitle = L10n.string(variant.fallbackTitleKey)
    let title = nonEmpty(providedSubagentTitle(
        args: argsRecord.map(JSONValue.object),
        result: resultRecord.map(JSONValue.object)
    )) ?? fallbackTitle
    let modelID = action == .spawn ? nonEmpty(trimmed(asString(argsRecord?["model_config_id"]))) : nil
    let effort = action == .spawn
        ? nonEmpty(trimmed(asString(argsRecord?["reasoning_effort"])).lowercased())
        : nil
    return SubagentDescriptor(
        action: action,
        variant: variant,
        title: title,
        fallbackTitle: fallbackTitle,
        modelID: modelID,
        reasoningEffort: effort
    )
}
