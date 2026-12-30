import CoderAPI
import CoderModels
import Foundation

extension MergedTool {
    var mayHoldNestedInput: Bool {
        // The server runs these two only as the one literal command of a bash call, so the command names them.
        guard name == "bash", status == .completed else { return false }
        let command = asString(parseArgs(args)?["command"])
        return isShellCall && !isError && result != nil
            && interactiveToolNames.contains { command.contains($0) }
    }
}

/// The server stores the size in place of a large input.
private func nestedArgs(_ input: JSONValue?) -> JSONValue? {
    guard let object = input?.objectValue, object.count == 2,
          object["omitted"]?.stringValue != nil, object["bytes"]?.doubleValue != nil else { return input }
    return nil
}

private func nestedResult(_ call: ChatNestedCall, bash: MergedTool) -> JSONValue? {
    if let result = call.userResult { return result }
    // The server drops large and old results. The `bash` call has the same one.
    guard let content = call.result?.content?.first else { return bash.shellResult }
    if content.type == "json" { return content.json }
    guard let text = content.text else { return nil }
    if let value = try? WireJSON.decoder.decode(JSONValue.self, from: Data(text.utf8)) { return value }
    return .object(["output": .string(text)])
}

/// Puts each question and plan that ran inside a `bash` call directly after that call, as if the agent had called it itself (DECISIONS.md O17).
func addNestedInputs(_ calls: [ChatNestedCall], to entries: inout [ParsedMessageEntry]) {
    guard !calls.isEmpty else { return }
    for entryIndex in entries.indices {
        let bashTools = entries[entryIndex].parsed.tools.filter(\.mayHoldNestedInput)
        for bash in bashTools {
            var latest: [String: ChatNestedCall] = [:]
            for call in calls where call.key.assistantMessageID == entries[entryIndex].message.id
                && call.key.providerCallID == bash.id {
                if let existing = latest[call.key.requestID], existing.seq >= call.seq { continue }
                latest[call.key.requestID] = call
            }
            let ordered = latest.values.sorted {
                $0.createdAt == $1.createdAt ? $0.key.requestID < $1.key.requestID : $0.createdAt < $1.createdAt
            }
            let completed = ordered.filter { call in
                call.state == "completed" && call.result?.status == "completed"
            }
            let selected = completed.filter { call in
                (call.toolID == "builtin:ask_user_question" || call.toolID == "builtin:propose_plan")
                    && UUID(uuidString: call.key.requestID) != nil
            }
            var additions: [MergedTool] = []
            for call in selected {
                let args = nestedArgs(call.input)
                if call.toolID == "builtin:ask_user_question"
                    && call.rewrittenBy != nil && args == nil { continue }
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

public typealias ChatNestedCallsFetch = @Sendable (_ messageID: Int64) async throws -> ChatNestedCallSnapshot

func fetchNestedCalls(_ messageID: Int64, _ fetch: ChatNestedCallsFetch) async throws -> [ChatNestedCall]? {
    do {
        return try await fetch(messageID).calls
    } catch {
        if let status = (error as? APIError)?.status, status == 403 || status == 404 { return nil }
        throw error
    }
}

/// A finished `bash` call that may hold a question or a plan.
struct NestedInputCall: Hashable, Sendable {
    var messageID: Int64
    var toolID: String
}

func nestedInputCalls(_ entries: some Sequence<ParsedMessageEntry>) -> [NestedInputCall] {
    Array(entries).sorted { $0.message.id > $1.message.id }.flatMap { entry in
        entry.parsed.tools.filter(\.mayHoldNestedInput).map {
            NestedInputCall(messageID: entry.message.id, toolID: $0.id)
        }
    }
}
