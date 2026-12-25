import CoderModels
import Foundation

/// Whether a call is a command: `execute`, or the server's `bash`
/// (`ForkBashTool.tsx` in ibetitsmike/coder, DECISIONS O17). A client tool
/// can also be named `bash`; other arguments keep the generic card.
func isShellCall(name: String, status: ToolStatus, args: JSONValue?) -> Bool {
    if name == "execute" { return true }
    guard name == "bash", let args = parseArgs(args), args["command"]?.stringValue != nil else { return false }
    // The description streams after the command.
    return status == .running || args["description"]?.stringValue != nil
}

extension MergedTool {
    var isShellCall: Bool { ConversationFeature.isShellCall(name: name, status: status, args: args) }

    /// What a `bash` call says it does; empty while that has not arrived.
    var shellDescription: String {
        name == "bash" && isShellCall ? trimmed(asString(parseArgs(args)?["description"])) : ""
    }

    /// The image a server tool returned through `bash`.
    var shellMedia: (data: String, mimeType: String, text: String)? {
        name == "bash" && isMedia == true && isShellCall ? parseMediaToolResult(result) : nil
    }

    /// The command's own result, which an image carries as its text.
    var shellResult: JSONValue? {
        guard let text = shellMedia?.text else { return result }
        return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .string(text)
    }
}

extension ExecuteRenderData {
    /// `getForkBashRenderData` (`forkBashRenderData.ts`) for `bash`.
    init(_ tool: MergedTool) {
        let result = tool.shellResult
        self.init(args: tool.args, result: result)
        guard tool.name == "bash" else { return }
        // Without an exit code it is the result of the server tool that the
        // command ran, and its output shows any note it has.
        if let record = result?.objectValue, case .number? = record["exit_code"] {
            note = trimmed(asString(record["note"]))
            return
        }
        // Its `message` is an error only when the call failed.
        let isOutput = !tool.isError && trimmed(asString(result?.objectValue?["error"])).isEmpty
        if isOutput || blocks.isEmpty, let output = formatResultOutput(result) {
            blocks = [Block(kind: .output, text: output)]
            errorText = ""
        }
    }
}
