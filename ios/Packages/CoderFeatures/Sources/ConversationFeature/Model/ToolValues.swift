import CoderModels
import Foundation

// Ports of the defensive value readers in ChatElements/runtimeTypeUtils.ts and
// ChatElements/tools/utils.ts. Tool args and results are untyped JSON, so
// every reader tolerates any shape.

/// `parseArgs` (`tools/utils.ts:174-179`): an object, or a JSON string that
/// decodes to one.
public func parseArgs(_ value: JSONValue?) -> [String: JSONValue]? {
    guard isTruthy(value) else { return nil }
    if case .string(let text)? = value {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? WireJSON.decoder.decode(JSONValue.self, from: data))?.objectValue
    }
    return value?.objectValue
}

/// `asString`: the string, or "" for any other shape.
public func asString(_ value: JSONValue?) -> String {
    value?.stringValue ?? ""
}

/// `asNumber` (`runtimeTypeUtils.ts:22-37`).
public func asNumber(_ value: JSONValue?, parseString: Bool = false) -> Double? {
    switch value {
    case .number(let number)? where number.isFinite:
        return number
    case .string(let text)? where parseString:
        // `Number("")` is 0 in JavaScript, and surrounding whitespace is ignored.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        guard let parsed = Double(trimmed), parsed.isFinite else { return nil }
        return parsed
    default:
        return nil
    }
}

func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Only Coder workspace tools reached through MCP share the native renderer.
private let workspaceAliases: Set<String> = ["execute", "process_output", "process_signal", "read_file", "write_file", "edit_files"]

func workspaceToolName(_ name: String, serverID: String?) -> String {
    guard nonEmpty(serverID) != nil, let range = name.range(of: "__coder_workspace_", options: .backwards),
          range.lowerBound != name.startIndex else { return name }
    let suffix = String(name[range.upperBound...])
    return workspaceAliases.contains(suffix) ? suffix : name
}
