import CoderAPI
import CoderModels
import CoderRealtime
import Foundation

extension MergedTool {
    var mayHoldNestedInput: Bool {
        // The server runs these only as the one literal command of a bash call, so the command names them.
        guard name == "bash", status == .completed else { return false }
        let command = asString(parseArgs(args)?["command"])
        return isShellCall && !isError && result != nil
            && interactiveToolNames.contains { command.contains($0) }
    }
}

/// The questions, plans and workspace requests that were sent. A newer entry of a call replaces the older ones, also when it did not complete.
func completedInputs(_ calls: [ChatNestedCall]) -> [ChatNestedCall] {
    var latest: [ChatNestedCall.Key: ChatNestedCall] = [:]
    for call in calls where (latest[call.key]?.seq ?? .min) < call.seq { latest[call.key] = call }
    return latest.values.filter { call in
        call.state == "completed" && call.result?.status == "completed"
            && interactiveToolNames.contains { call.toolID == "builtin:\($0)" }
            && UUID(uuidString: call.key.requestID) != nil
    }.sorted {
        $0.createdAt == $1.createdAt ? $0.key.requestID < $1.key.requestID : $0.createdAt < $1.createdAt
    }
}

/// The server stores the size in place of a large input.
func nestedArgs(_ input: JSONValue?) -> JSONValue? {
    guard let object = input?.objectValue, object.count == 2,
          object["omitted"]?.stringValue != nil, object["bytes"]?.doubleValue != nil else { return input }
    return nil
}

private func nestedResult(_ call: ChatNestedCall, bash: MergedTool) -> JSONValue? {
    if let result = call.userResult { return result }
    // The server drops large and old results. The `bash` call has the same one.
    guard let content = call.result?.content?.first else { return bash.shellResult }
    return nestedValue(content)
}

func nestedValue(_ content: ChatNestedCall.Result.Content) -> JSONValue? {
    if content.type == "json" { return content.json }
    let text = content.text ?? ""
    switch try? WireJSON.decoder.decode(JSONValue.self, from: Data(text.utf8)) {
    case let value? where value.objectValue != nil || value.arrayValue != nil: return value
    default: return .object(["output": .string(text)])
    }
}

/// Whether the call has its card outside of the card of its `bash` call.
func showsOutside(_ call: ChatNestedCall, bash: MergedTool) -> Bool {
    guard bash.mayHoldNestedInput, !completedInputs([call]).isEmpty else { return false }
    return call.toolID != "builtin:ask_user_question" || call.rewrittenBy == nil || nestedArgs(call.input) != nil
}

/// Puts each question and plan that ran inside a `bash` call directly after that call, as if the agent had called it itself (DECISIONS.md O17).
func addNestedInputs(_ calls: [ChatNestedCall], to entries: inout [ParsedMessageEntry]) {
    let calls = completedInputs(calls)
    guard !calls.isEmpty else { return }
    for entryIndex in entries.indices {
        let bashTools = entries[entryIndex].parsed.tools.filter(\.mayHoldNestedInput)
        for bash in bashTools {
            var additions: [MergedTool] = []
            for call in calls where call.key.assistantMessageID == entries[entryIndex].message.id
                && call.key.providerCallID == bash.id {
                guard showsOutside(call, bash: bash) else { continue }
                additions.append(MergedTool(
                    id: call.key.requestID,
                    name: String(call.toolID.dropFirst("builtin:".count)),
                    args: nestedArgs(call.input),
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

/// Opens the watch of the chat's calls. The closure gives the cursor before each connect.
public typealias ChatNestedCallsWatch = @Sendable (_ cursor: @escaping @Sendable () async -> Int64) -> AsyncStream<RealtimeEvent>

/// Keeps the newest copy of each call. The first of two that are as new counts.
func newestCalls(_ calls: [ChatNestedCall]) -> [ChatNestedCall] {
    var latest: [ChatNestedCall.Key: ChatNestedCall] = [:]
    for call in calls where (latest[call.key]?.seq ?? .min) < call.seq { latest[call.key] = call }
    return latest.values.sorted {
        $0.createdAt == $1.createdAt ? $0.key.requestID < $1.key.requestID : $0.createdAt < $1.createdAt
    }
}

/// Reads every page. The newest copy of each call counts.
func allNestedCalls(_ page: (String?) async throws -> ChatNestedCallSnapshot) async throws -> ChatNestedCallSnapshot {
    var calls: [ChatNestedCall] = []
    var cursor: Int64?
    var next: String?
    for _ in 0..<50 {
        let snapshot = try await page(next)
        calls += snapshot.calls
        cursor = cursor ?? snapshot.cursor
        next = nonEmpty(snapshot.nextPage)
        if next == nil { break }
    }
    return ChatNestedCallSnapshot(calls: newestCalls(calls), cursor: cursor)
}

func fetchNestedCalls(_ messageID: Int64, _ fetch: ChatNestedCallsFetch) async throws -> [ChatNestedCall]? {
    do {
        return try await fetch(messageID).calls
    } catch {
        if let status = (error as? APIError)?.status, status == 403 || status == 404 { return nil }
        throw error
    }
}

/// A finished `bash` call that may hold a question, a plan or a workspace request.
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
