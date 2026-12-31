import CoderModels
import Foundation

/// Tool names used by ACP agent lifecycle calls (`ChatElements/tools/acpToolNames.ts`).
enum ACPToolName {
    static let spawnAgent = "acp_spawn_agent"
    static let waitAgent = "acp_wait_agent"
    static let messageAgent = "acp_message_agent"
    static let interruptAgent = "acp_interrupt_agent"
    /// `isACPToolName` (`acpToolNames.ts`).
    static let all: Set<String> = [spawnAgent, waitAgent, messageAgent, interruptAgent]
}

/// `isTranscriptPart` (`ChatElements/tools/acpTranscript.ts:12-28`).
private func isTranscriptPart(_ value: JSONValue?) -> Bool {
    guard let part = value?.objectValue else { return false }
    switch part["type"]?.stringValue {
    case "text", "reasoning":
        return part["text"]?.stringValue != nil
    case "tool-call", "tool-result":
        guard part["tool_call_id"]?.stringValue != nil else { return false }
        if let name = part["tool_name"] { return name.stringValue != nil }
        return true
    default:
        return false
    }
}

private func isTranscriptRole(_ role: JSONValue?) -> Bool {
    role == .string("assistant") || role == .string("tool")
}

/// `transcriptMessages` (`acpTranscript.ts:30-45`).
private func transcriptMessages(_ value: JSONValue?) -> [JSONValue] {
    guard let items = value?.arrayValue else { return [] }
    return items.compactMap { item in
        guard let message = item.objectValue,
              isTranscriptRole(message["role"]),
              let content = message["content"]?.arrayValue
        else { return nil }
        return .object(["role": message["role"]!, "content": .array(content.filter { isTranscriptPart($0) })])
    }
}

/// Accumulates newline-delimited ACP parts, keeping only an unfinished
/// trailing record as raw text (`acpTranscript.ts:47-94`).
func mergeACPTranscriptDelta(
    _ existingValue: JSONValue?,
    pending: String?,
    delta: String
) -> (value: JSONValue?, rawText: String?) {
    // A transcript of an agent has far fewer messages; every free position
    // before the index is filled. A record outside is skipped as the other
    // records that do not fit.
    let acpTranscriptLimit = 10_000
    var messages = transcriptMessages(existingValue?.objectValue?["messages"])
    var records = ((pending ?? "") + delta).components(separatedBy: "\n")
    let rawText = records.popLast() ?? ""
    for line in records {
        guard let data = line.data(using: .utf8),
              let record = (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue,
              let indexValue = record["message_index"]?.doubleValue,
              let index = Int(exactly: indexValue), (0..<acpTranscriptLimit).contains(index),
              isTranscriptRole(record["role"]),
              isTranscriptPart(record["part"]),
              let role = record["role"],
              let part = record["part"]?.objectValue
        else { continue }
        // A tool result's position can be reserved before later messages arrive.
        while messages.count <= index {
            messages.append(.object(["role": .string("tool"), "content": .array([])]))
        }
        var content = messages[index].objectValue?["content"]?.arrayValue ?? []
        let type = part["type"]?.stringValue
        let last = content.last?.objectValue
        if type == "text" || type == "reasoning", last?["type"]?.stringValue == type {
            var merged = last ?? [:]
            merged["text"] = .string((last?["text"]?.stringValue ?? "") + (part["text"]?.stringValue ?? ""))
            content[content.count - 1] = .object(merged)
        } else if type == "tool-call" || type == "tool-result" {
            let existingIndex = content.firstIndex { item in
                item.objectValue?["type"]?.stringValue == type
                    && item.objectValue?["tool_call_id"] == part["tool_call_id"]
            }
            if let existingIndex {
                content[existingIndex] = .object(part)
            } else {
                content.append(.object(part))
            }
        } else {
            content.append(.object(part))
        }
        messages[index] = .object(["role": role, "content": .array(content)])
    }
    return (.object(["messages": .array(messages)]), rawText)
}
