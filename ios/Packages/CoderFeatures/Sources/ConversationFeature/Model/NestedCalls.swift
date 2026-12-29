import CoderModels
import Foundation

extension MergedTool {
    var mayHoldNestedInput: Bool {
        // The server runs these two only as the one literal command of a bash call, so the command names them.
        let command = asString(parseArgs(args)?["command"])
        return name == "bash" && isShellCall && status == .completed && !isError && result != nil
            && interactiveToolNames.contains { command.contains($0) }
    }
}

private func nestedArgs(_ input: JSONValue?) -> JSONValue? {
    guard let object = input?.objectValue, object.count == 2,
          object["omitted"]?.stringValue != nil, object["bytes"]?.doubleValue != nil else { return input }
    return nil
}

private func nestedResult(_ call: ChatNestedCall, bash: MergedTool) -> JSONValue? {
    guard let content = call.result?.content?.first else { return bash.shellResult }
    if content.type == "json" { return content.json }
    guard let text = content.text else { return nil }
    if let value = try? WireJSON.decoder.decode(JSONValue.self, from: Data(text.utf8)) { return value }
    return .object(["output": .string(text)])
}

func addNestedInputs(_ calls: [ChatNestedCall], to entries: inout [ParsedMessageEntry]) {
    for entryIndex in entries.indices {
        let bashTools = entries[entryIndex].parsed.tools.filter(\.mayHoldNestedInput)
        for bash in bashTools {
            var latest: [String: ChatNestedCall] = [:]
            for call in calls where call.key.assistantMessageID == entries[entryIndex].message.id
                && call.key.providerCallID == bash.id && call.state == "completed"
                && call.result?.status == "completed"
                && (call.toolID == "builtin:ask_user_question" || call.toolID == "builtin:propose_plan") {
                if let existing = latest[call.key.requestID], existing.seq >= call.seq { continue }
                latest[call.key.requestID] = call
            }
            let selected = latest.values.sorted {
                $0.createdAt == $1.createdAt ? $0.key.requestID < $1.key.requestID : $0.createdAt < $1.createdAt
            }
            var additions: [MergedTool] = []
            for call in selected {
                let args = nestedArgs(call.input)
                if call.result?.content?.first == nil && call.toolID == "builtin:ask_user_question"
                    && nonEmpty(call.rewrittenBy) != nil && args == nil { continue }
                additions.append(MergedTool(
                    id: call.key.requestID,
                    name: String(call.toolID.dropFirst("builtin:".count)),
                    args: args,
                    result: nestedResult(call, bash: bash),
                    status: .completed,
                    hookRewritten: nonEmpty(call.rewrittenBy) != nil ? true : nil,
                    startedAt: call.createdAt
                ))
            }
            guard !additions.isEmpty,
                  let toolIndex = entries[entryIndex].parsed.tools.firstIndex(where: { $0.id == bash.id }),
                  let blockIndex = entries[entryIndex].parsed.blocks.firstIndex(where: { $0.toolID == bash.id })
            else { continue }
            entries[entryIndex].parsed.tools.insert(contentsOf: additions, at: toolIndex + 1)
            entries[entryIndex].parsed.blocks.insert(contentsOf: additions.map { .tool(id: $0.id) }, at: blockIndex + 1)
            for index in entries[entryIndex].parsed.partBlockIndices.indices
                where entries[entryIndex].parsed.partBlockIndices[index] > blockIndex {
                entries[entryIndex].parsed.partBlockIndices[index] += additions.count
            }
        }
    }
}
