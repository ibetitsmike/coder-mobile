import CoderModels
import DiffKit
import Foundation
import Testing
@testable import ConversationFeature

private func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

private func tool(
    _ name: String,
    args: String? = nil,
    result: String? = nil,
    status: ToolStatus = .completed,
    isError: Bool = false,
    parsedCommands: [[String]]? = nil
) -> MergedTool {
    MergedTool(
        id: "call",
        name: name,
        args: args.map(json),
        result: result.map(json),
        isError: isError,
        status: status,
        parsedCommands: parsedCommands
    )
}

/// Labels, badges and bodies from `ExecuteTool.tsx`, `EditFilesTool.tsx`,
/// `ReadFileTool.tsx`, `ToolLabel.tsx` and the generic card in `Tool.tsx`.
@Suite("Core tool presenters")
struct CoreToolPresenterTests {
    @Test("A tool call carries its MCP server's icon to the card and the steps card; other calls carry none")
    func mcpIcon() throws {
        var context = ToolPresentationContext()
        context.mcpIcons = ["github": "/icon/github.svg"]
        func call(_ serverID: String?) -> MergedTool {
            MergedTool(id: "call", name: "github__search_issues", args: nil, result: json(#"{"output":"ok"}"#), isError: false, status: .completed, mcpServerConfigID: serverID)
        }
        #expect(try #require(presentTool(call("github"), context: context)).mcpIcon == "/icon/github.svg")
        #expect(ReceiptSummary(tools: [call("github")], context: context).lines.map(\.mcpIcon) == ["/icon/github.svg"])
        #expect(try #require(presentTool(call("other"), context: context)).mcpIcon == nil)
        #expect(try #require(presentTool(call(nil), context: context)).mcpIcon == nil)
    }

    @Test("An opened card names the tool behind the agent's sentence, and the server that ran it")
    func origin() {
        func origin(_ name: String, _ server: String?, intent: String? = nil, names: [String: String]? = ["1": "GitHub"]) -> String? {
            var context = ToolPresentationContext()
            context.mcpNames = names
            let tool = MergedTool(
                id: "call", name: name, args: json(#"{"command":"ls","path":"a.txt"}"#), result: json(#"{"output":"ok"}"#),
                isError: false, status: .completed, mcpServerConfigID: server, modelIntent: intent
            )
            return presentTool(tool, context: context)?.origin
        }
        #expect(origin("github__delete_branch", "1", intent: "clean up") == "Delete branch, through GitHub")
        #expect(origin("my__server__list_issues", nil, intent: "look") == "List issues")
        #expect(origin("github__delete_branch", "1") == "Through GitHub")
        #expect(origin("github__delete_branch", "2") == "Through an MCP server")
        #expect(origin("github__delete_branch", "2", intent: "clean up") == "Delete branch, through an MCP server")
        #expect(origin("github__delete_branch", "1", intent: "clean up", names: nil) == "Delete branch")
        #expect(origin("execute", "1") == "Through GitHub")
        #expect(origin("execute", "1", names: nil) == nil)
        #expect(origin("execute", nil) == nil)
        #expect(origin("process_list", nil) == nil)
        #expect(origin("github__delete\u{200B}_branch", "1", intent: "clean up") == "Delete\u{FFFD} branch, through GitHub")
    }

    @Test("A tool name from a server shows its hidden characters in the row", arguments: [
        ("github__list\u{202E}_issues", "1", "List\u{FFFD} issues"), ("list\u{200B}issues", nil, "list\u{FFFD}issues"),
    ])
    func hiddenCharactersInName(name: String, server: String?, label: String) {
        let tool = MergedTool(id: "call", name: name, args: nil, result: nil, isError: false, status: .completed, mcpServerConfigID: server)
        #expect(presentTool(tool, context: ToolPresentationContext())?.label == label)
    }

    @Test("A finished command shows the parsed command summary, then its duration as a suffix")
    func executeCompleted() throws {
        let card = try #require(presentTool(tool(
            "execute",
            args: #"{"command":"git status && go test ./..."}"#,
            result: #"{"output":"ok","exit_code":0,"wall_duration_ms":2400}"#,
            parsedCommands: [["git", "status"], ["go", "test", "./..."]]
        )))
        #expect(card.label == "Ran git status, go test")
        #expect(card.labelSuffix == " for 2.4s")
        #expect(receiptDuration(card.receiptTime) == "2s")
        #expect(card.trailing == nil)
        #expect(card.spokenLabel == "Ran git status, go test for 2.4s")
        #expect(card.defaultState == .collapsed)
    }

    /// The header truncates the label and keeps the suffix whole
    /// (`ExecuteTool.tsx:95-99`), so the duration is never the part cut off.
    @Test("The duration is the label's suffix whether the command passed or failed, and a background command has none")
    func executeDurationIsASuffix() throws {
        let failed = try #require(presentTool(tool(
            "execute",
            args: #"{"command":"make build"}"#,
            result: #"{"error":"boom","wall_duration_ms":61000}"#,
            status: .error,
            isError: true
        )))
        #expect(failed.label == "Failed to run make build")
        #expect(failed.labelSuffix == " for 1m")
        #expect(receiptDuration(failed.receiptTime) == "1m 01s")
        #expect(failed.spokenLabel.hasPrefix("Failed to run make build for 1m, "))
        let background = try #require(presentTool(tool(
            "execute",
            args: #"{"command":"npm run dev","run_in_background":true}"#,
            result: #"{"background_process_id":"p1","wall_duration_ms":40}"#
        )))
        #expect(background.labelSuffix == nil)
        let unknown = try #require(presentTool(tool("execute", args: #"{"command":"ls"}"#, result: #"{"output":"a"}"#)))
        #expect(unknown.label == "Ran ls")
        #expect(unknown.labelSuffix == nil)
    }

    @Test func finishedEditHasNoTime() throws {
        let startedAt = Timestamp(date: Date(timeIntervalSince1970: 100))
        let endedAt = Timestamp(date: Date(timeIntervalSince1970: 102))
        var edit = tool(
            "edit_files",
            args: #"{"files":[{"path":"a.txt","edits":[{"search":"old\n","replace":"new\nnew\n"}]}]}"#,
            result: #"{"ok":true}"#
        )
        edit.startedAt = startedAt
        edit.endedAt = endedAt
        let editCard = try #require(presentTool(edit))
        #expect(editCard.trailing == .diffStat(additions: 2, deletions: 1))
        #expect(editCard.receiptTime == nil)

        var read = tool(
            "read_file",
            args: #"{"path":"a.txt"}"#,
            result: #"{"content":"new\nnew\n"}"#
        )
        read.startedAt = startedAt
        read.endedAt = endedAt
        #expect(receiptDuration(try #require(presentTool(read)).receiptTime) == "2s")
    }

    @Test("A non-zero exit code becomes an error badge")
    func executeExitCode() throws {
        var context = ToolPresentationContext()
        context.shellDisplayMode = .auto
        let card = try #require(presentTool(tool(
            "execute",
            args: #"{"command":"go test ./provisionerd"}"#,
            result: #"{"output":"--- FAIL","exit_code":1}"#
        ), context: context))
        #expect(card.trailing == .badge("exit 1", .error))
        #expect(card.defaultState == .preview)
        guard case .terminal(_, let blocks, nil)? = card.body else {
            Issue.record("expected a terminal body")
            return
        }
        #expect(blocks.map(\.text) == ["--- FAIL"])
    }

    @Test("A failed call says so in the label")
    func executeFailed() throws {
        let card = try #require(presentTool(tool(
            "execute", args: #"{"command":"make"}"#, result: #"{"error":"boom"}"#, status: .error, isError: true
        )))
        #expect(card.label == "Failed to run make")
        #expect(card.errorMessage == "boom")
        #expect(card.isFailed)
    }

    @Test("A background command names it and shows no duration")
    func executeBackground() throws {
        let card = try #require(presentTool(tool(
            "execute",
            args: #"{"command":"npm run dev","run_in_background":true}"#,
            result: #"{"background_process_id":"p1","wall_duration_ms":40}"#
        )))
        #expect(card.label == "Started npm run dev in the background")
        #expect(card.trailing == nil)
    }

    @Test("A running command says Running until its result says Ran or Failed to run")
    func executeRunning() throws {
        let args = #"{"command":"go test ./..."}"#
        let parsed = [["go", "test", "./..."]]
        let running = try #require(presentTool(tool("execute", args: args, status: .running, parsedCommands: parsed)))
        #expect(running.label == "Running go test…")
        let ran = try #require(presentTool(tool(
            "execute", args: args, result: #"{"output":"ok","exit_code":0}"#, parsedCommands: parsed
        )))
        #expect(ran.label == "Ran go test")
        let failed = try #require(presentTool(tool(
            "execute", args: args, result: #"{"error":"boom"}"#, status: .error, isError: true, parsedCommands: parsed
        )))
        #expect(failed.label == "Failed to run go test")
    }

    @Test("An execute card copies its command, even while running")
    func executeCopy() throws {
        let card = try #require(presentTool(tool("execute", args: #"{"command":"go test ./..."}"#, status: .running)))
        #expect(card.copy == ToolCopy(label: "Copy command", text: "go test ./..."))
    }

    @Test("A process_output card copies its trimmed output only when there is output")
    func processOutputCopy() throws {
        let card = try #require(presentTool(tool(
            "process_output",
            result: #"{"command":"make","output":"  built\n","exit_code":0}"#
        )))
        #expect(card.copy == ToolCopy(label: "Copy output", text: "built"))
        let empty = try #require(presentTool(tool("process_output", result: #"{"command":"make","output":"  "}"#)))
        #expect(empty.copy == nil)
    }

    @Test("The server diff gives the edit card its diff stat")
    func editFilesServerDiff() throws {
        let diff = "--- a/main.go\\n+++ b/main.go\\n@@ -1,2 +1,3 @@\\n context\\n-old\\n+new\\n+more\\n"
        let card = try #require(presentTool(tool(
            "edit_files",
            args: #"{"files":[{"path":"cmd/main.go","edits":[{"search":"old","replace":"new"}]}]}"#,
            result: #"{"files":[{"path":"cmd/main.go","diff":"\#(diff)"}]}"#
        )))
        #expect(card.label == "Edited main.go")
        #expect(card.trailing == .diffStat(additions: 2, deletions: 1))
    }

    @Test("Without a server diff the edit card builds one from the edits")
    func editFilesSyntheticDiff() throws {
        let card = try #require(presentTool(tool(
            "edit_files",
            args: #"{"files":[{"path":"a.txt","edits":[{"old_text":"one","new_text":"two\nthree"}]}]}"#,
            result: #"{"ok":true}"#
        )))
        #expect(card.trailing == .diffStat(additions: 2, deletions: 1))
    }

    @Test("Running and many-file edit labels")
    func editFilesLabels() throws {
        let running = try #require(presentTool(tool(
            "edit_files", args: #"{"files":[{"path":"a.go","edits":[]},{"path":"b.go","edits":[]}]}"#, status: .running
        )))
        #expect(running.label == "Editing 2 files…")
    }

    @Test("A read file shows its basename and content")
    func readFile() throws {
        let card = try #require(presentTool(tool(
            "read_file", args: #"{"path":"site/src/api/api.ts"}"#, result: #"{"content":"export {}"}"#
        )))
        #expect(card.label == "Read api.ts")
        #expect(card.body == .file(path: "site/src/api/api.ts", content: "export {}"))
    }

    @Test("A soft process_signal failure is promoted to an error")
    func processSignalSoftFailure() throws {
        let card = try #require(presentTool(tool(
            "process_signal", args: #"{"signal":"kill","process_id":"abcdef123456"}"#, result: #"{"success":false}"#
        )))
        #expect(card.label == "Failed to kill process abcdef12")
        #expect(card.isError)
    }

    @Test("Unknown tools use the generic card with input and output")
    func genericCard() throws {
        let card = try #require(presentTool(tool(
            "linear__list_issues", args: #"{"team":"CODAGT"}"#, result: #"{"output":"3 issues"}"#
        )))
        #expect(card.icon == "wrench")
        #expect(card.errorMessage == "Linear list issues failed")
        guard case .inputOutput(let input, let output)? = card.body else {
            Issue.record("expected input and output")
            return
        }
        #expect(input?.contains("CODAGT") == true)
        #expect(output == "3 issues")
    }

    private func mediaTool(_ result: String) -> MergedTool {
        MergedTool(id: "call", name: "mcp__chart", result: json(result), isMedia: true, status: .completed)
    }

    @Test("A media result shows its image and text, keeping the base64 out of the output")
    func genericMediaImage() throws {
        let card = try #require(presentTool(mediaTool(
            #"{"data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==","mime_type":"Image/PNG; charset=binary","text":"A chart"}"#
        )))
        guard case .stack(let sections)? = card.body, sections.count == 2,
              case .image(let image) = sections[0] else {
            Issue.record("expected an image and its text")
            return
        }
        #expect(image.mediaType == "image/png")
        #expect(image.label == "Image from tool result")
        #expect(image.fileName == "Image.png")
        #expect(sections[1] == .text("A chart", isError: false))
    }

    @Test("A non-image media result says it cannot be previewed")
    func genericMediaNotPreviewable() throws {
        let card = try #require(presentTool(mediaTool(#"{"data":"AAAA","mime_type":"audio/wav"}"#)))
        #expect(card.body == .text("audio/wav content is not previewable.", isError: false))
    }

    @Test("A media result that does not parse falls back to the text output")
    func genericMediaUnparsed() throws {
        let card = try #require(presentTool(mediaTool(#"{"output":"no media"}"#)))
        #expect(card.body == .inputOutput(input: nil, output: "no media"))
    }
}
