import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// `forkBashRenderData.test.ts` and the label rules of `ForkBashTool.tsx`.
@Suite("Bash tool")
struct BashToolTests {
    private static let command = #"{"command":"set -e\npnpm test","description":" Run the site tests ","model_intent":"Run the site tests"}"#

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func bash(
        _ args: String = command, _ result: String? = nil, id: String = "b", isError: Bool = false, isMedia: Bool? = nil
    ) throws -> MergedTool {
        try MergedTool(
            id: id, name: "bash", args: json(args), result: result.map(json), isError: isError, isMedia: isMedia,
            status: result == nil ? .running : isError ? .error : .completed
        )
    }

    private func card(_ tool: MergedTool) throws -> ToolPresentation { try #require(presentTool(tool)) }

    @Test func theDescriptionLabelsACallThatRunsEndedOrFailed() throws {
        #expect(try card(bash()).label == "Run the site tests")
        let done = try card(bash(Self.command, #"{"output":"ok\n","exit_code":0,"wall_duration_ms":8100}"#))
        #expect(done.label == "Run the site tests")
        #expect(done.icon == "apple.terminal")
        #expect(done.labelSuffix == " for 8.1s")
        #expect(done.copy?.text == "set -e\npnpm test")
        #expect(done.body == .terminal(command: "set -e\npnpm test", blocks: [.init(kind: .output, text: "ok")], runningSince: nil))
        let failed = try card(bash(Self.command, #"{"output":"no","exit_code":2}"#, isError: true))
        #expect(failed.label == "Run the site tests")
        #expect(failed.trailing == .badge("exit 2", .error))
    }

    @Test func aCallInTheBackgroundShowsItsNoteAndNoFields() throws {
        let card = try card(bash(Self.command, """
        {"success":true,"exit_code":0,"backgrounded":true,"background_process_id":"p","note":"Tool access ended.","job":{"process_id":"p"}}
        """))
        #expect(card.label == "Run the site tests (in the background)")
        #expect(card.body == .stack([
            .terminal(command: "set -e\npnpm test", blocks: [], runningSince: nil), .text("Tool access ended.", isError: false),
        ]))
    }

    @Test func aCommandShowsBeforeItsDescriptionArrives() throws {
        #expect(try card(bash(#"{"command":"pnpm test"}"#)).label == "Running pnpm test…")
        #expect(presentTool(MergedTool(id: "b", name: "bash", status: .running)) == nil)
        #expect(try presentTool(bash("{}")) == nil)
        #expect(try presentTool(bash(#"{"command":""}"#)) == nil)
        #expect(try presentTool(bash(#"{"script":"ls"}"#)) != nil)
    }

    @Test func aRunningCallSaysThatTheChatWaitsForAClient() throws {
        var context = ToolPresentationContext()
        func waits(_ tool: MergedTool) -> Bool? { presentTool(tool, context: context)?.waitsForClient }
        #expect(try waits(bash()) == false)
        context.waitsForClient = true
        #expect(try waits(bash()) == true)
        #expect(try waits(bash(Self.command, #"{"output":"ok","exit_code":0}"#)) == false)
        #expect(try waits(MergedTool(id: "e", name: "execute", args: json(Self.command), status: .running)) == false)
        #expect(try waits(MergedTool(id: "p", name: "bash", args: json(Self.command), status: .running, providerExecuted: true)) == false)
        let folded = try ReceiptSummary(tools: [bash()], context: context)
        #expect(folded.lines.first?.spoken.contains("Waiting for a connected client.") == true)
        context.isStale = true
        #expect(try waits(bash()) == false)
    }

    @Test func aServerToolsResultIsTheOutput() throws {
        let data = try ExecuteRenderData(bash(Self.command, #"{"note":"No agents yet."}"#))
        #expect(data.blocks.map(\.kind) == [.output])
        #expect(data.blocks.first?.text.contains("No agents yet.") == true)
        #expect(data.note.isEmpty)
        #expect(try ExecuteRenderData(bash(Self.command, #"" plain ""#)).blocks.map(\.text) == ["plain"])
        #expect(try ExecuteRenderData(bash(Self.command, #"{"output":"","exit_code":0}"#)).blocks.isEmpty)
        #expect(try ExecuteRenderData(bash(Self.command, #"{"error":"denied"}"#)).blocks.map(\.kind) == [.error])
    }

    @Test func aMessageIsAnErrorOnlyWhenTheCallFailed() throws {
        let result = #"{"message":"Ready","session_id":"s"}"#
        let ready = try ExecuteRenderData(bash(Self.command, result))
        #expect(ready.blocks.map(\.kind) == [.output])
        #expect(ready.blocks.first?.text.contains("session_id") == true)
        #expect(ready.errorText.isEmpty)
        let failed = try ExecuteRenderData(bash(Self.command, result, isError: true))
        #expect(failed.blocks == [.init(kind: .error, text: "Ready")])
    }

    @Test func anImageKeepsTheCommandsResultInItsText() throws {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let text = #"{\"output\":\"chart.png\",\"exit_code\":3,\"note\":\"Old agent.\"}"#
        let tool = try bash(Self.command, "{\"data\":\"\(png)\",\"mime_type\":\"image/png\",\"text\":\"\(text)\"}", isMedia: true)
        let card = try card(tool)
        guard case .stack(let parts)? = card.body, parts.count == 3 else { Issue.record("no stack"); return }
        #expect(parts[0] == .terminal(command: "set -e\npnpm test", blocks: [.init(kind: .output, text: "chart.png")], runningSince: nil))
        guard case .image = parts[1] else { Issue.record("no image"); return }
        #expect(parts[2] == .text("Old agent.", isError: false))
        #expect(card.trailing == .badge("exit 3", .error))
        let plain = try bash(Self.command, "{\"data\":\"\(png)\",\"mime_type\":\"image/png\",\"text\":\"a chart\"}", isMedia: true)
        #expect(ExecuteRenderData(plain).blocks.map(\.text) == ["a chart"])
    }

    @Test(arguments: [#"{"script":"ls"}"#, #"{"command":"ls"}"#, #"{"command":["ls"],"description":"List"}"#])
    func aClientToolNamedBashKeepsTheGenericCard(args: String) throws {
        let tool = try bash(args, #"{"output":"a"}"#)
        guard case .inputOutput? = try card(tool).body else { Issue.record("no generic card"); return }
        #expect(!tool.isShellCall)
    }

    @Test func theReceiptCountsCommandsAndARetryRecovers() throws {
        func call(_ id: String, _ description: String, _ code: Int) throws -> MergedTool {
            try bash(#"{"command":"pnpm  test","description":"\#(description)"}"#, #"{"exit_code":\#(code)}"#, id: id)
        }
        let receipt = try ReceiptSummary(tools: [call("a", "Run the tests", 1), call("b", "Run them again", 0)], context: .init())
        #expect(receipt.tally == ["2 commands", "1 failed"])
        #expect(receipt.lines.map(\.label) == ["Run them again"])
        let canceled = try ReceiptSummary(tools: [bash(Self.command, #"{"exit_code":-1,"canceled":true}"#)], context: .init())
        #expect(canceled.lines.first?.signal == .kill)
    }

    @Test func voiceModeSaysTheDescription() throws {
        #expect(try voiceStepLine(bash(), context: .init()) == "Run the site tests")
        #expect(try voiceStepLine(bash(#"{"command":"go test ./x"}"#), context: .init()) == "Running go test")
    }

    @Test(arguments: [(#"{"command":"ls","description":"List"#, true), (#"{"command":"ls","description":"List"}"#, false)])
    func aStreamedCallKnowsWhenItsArgumentsAreComplete(raw: String, isPartial: Bool) throws {
        var state = StreamState()
        state.toolCalls["b"] = StreamToolCall(id: "b", name: "bash", args: try json(#"{"command":"ls","description":"List"}"#), argsRaw: raw)
        #expect(buildStreamTools(state).first?.hasPartialArgs == isPartial)
    }
}
