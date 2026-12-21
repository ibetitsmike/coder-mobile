import CoderModels
import Foundation

/// Labels shared across an ACP session's lifecycle calls in a chat
/// (`ChatElements/tools/ACPContext.tsx`).
public struct ACPSessionDescriptor: Hashable, Sendable {
    public var displayName: String
    public var prompt: String
}

/// `acpSessionKey`: the full native identity, or nil without all three parts.
public struct ACPSessionKey: Hashable, Sendable {
    var harnessID: String
    var workingDirectory: String
    var sessionID: String

    init?(args: JSONValue?, result: JSONValue?) {
        let input = parseArgs(args)
        let output = parseArgs(result)
        harnessID = acpHarnessID(input: input, output: output)
        workingDirectory = nonEmpty(asString(output?["working_directory"])) ?? asString(input?["working_directory"])
        sessionID = nonEmpty(asString(output?["session_id"])) ?? asString(input?["session_id"])
        guard !harnessID.isEmpty, !workingDirectory.isEmpty, !sessionID.isEmpty else { return nil }
    }
}

/// `acpHarnessId` (`ACPContext.tsx:14-23`).
func acpHarnessID(input: [String: JSONValue]?, output: [String: JSONValue]?) -> String {
    nonEmpty(asString(output?["harness_id"]))
        ?? nonEmpty(asString(input?["harness_id"]))
        ?? asString(input?["agent"]?.objectValue?["harness_id"])
}

/// `buildACPSessionDescriptors` (`ACPContext.tsx:39-60`): later calls keep
/// earlier labels unless they bring their own.
func buildACPSessionDescriptors(_ tools: [MergedTool]) -> [ACPSessionKey: ACPSessionDescriptor] {
    var sessions: [ACPSessionKey: ACPSessionDescriptor] = [:]
    for tool in tools where ACPToolName.all.contains(tool.name) {
        guard let key = ACPSessionKey(args: tool.args, result: tool.result) else { continue }
        let input = parseArgs(tool.args)
        let output = parseArgs(tool.result)
        let previous = sessions[key]
        let spawnPrompt = tool.name == ACPToolName.spawnAgent ? asString(input?["prompt"]) : ""
        sessions[key] = ACPSessionDescriptor(
            displayName: nonEmpty(asString(output?["harness_display_name"])) ?? previous?.displayName ?? "",
            prompt: nonEmpty(spawnPrompt) ?? previous?.prompt ?? ""
        )
    }
    return sessions
}
