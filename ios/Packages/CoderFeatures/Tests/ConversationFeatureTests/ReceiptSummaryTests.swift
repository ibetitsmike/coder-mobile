import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

struct ReceiptSummaryTests {
    private struct Fixture: Decodable {
        let id: String
        let block: Block
        let tools: [Tool]
        let expected: Expected

        struct Block: Decodable {
            var is_live: Bool
            var is_partial: Bool
            var step_count: Int
            var started_at: Timestamp?
            var ended_at: Timestamp?
            var now: Timestamp?
            var streaming_thinking: Thinking?

            struct Thinking: Decodable {
                var text: String
                var created_at: Timestamp
            }
        }

        struct Tool: Decodable {
            var tool_name: String
            var args: JSONValue?
            var result: JSONValue?
            var parsed_commands: [[String]]?
            var call_created_at: Timestamp?
            var result_created_at: Timestamp?
            var is_error: Bool?
            var running: Bool?
            var provider_executed: Bool?
            var hook_rewritten: Bool?
            var found_pages: Int?
            var mcp_server_config_id: String?

            func merged(id: Int) -> MergedTool {
                MergedTool(id: String(id), name: tool_name, args: args, result: result, isError: is_error == true,
                           status: running == true ? .running : is_error == true ? .error : .completed,
                           mcpServerConfigID: mcp_server_config_id, modelIntent: args?["model_intent"]?.stringValue,
                           parsedCommands: parsed_commands, hookRewritten: hook_rewritten,
                           startedAt: call_created_at, endedAt: result_created_at, providerExecuted: provider_executed,
                           foundPages: found_pages.map { Array(repeating: SourceLink(url: "", title: ""), count: $0) })
            }
        }

        struct Expected: Decodable {
            var shape: String
            var header: String?
            var steps: String?
            var lines: [Line]
            var tally: String?

            struct Line: Decodable {
                var label: String
                var running: Bool?
                var failed_icon: Bool?
                var added: Int?
                var removed: Int?
                var exit_code: Int?
                var signal: String?
                var count: String?
                var duration: String?
                var elapsed: String?
                var policy: Bool?
            }
        }
    }

    @Test func designFixtures() throws {
        let url = try #require(Bundle.module.url(forResource: "ReceiptFixtures", withExtension: "json"))
        let fixtures = try WireJSON.decoder.decode([Fixture].self, from: Data(contentsOf: url))
        #expect(fixtures.count == 20)
        for fixture in fixtures {
            let b = fixture.block
            let now = b.now?.date ?? .distantPast
            let block = WorkingBlock(key: "", liveKey: "", slices: [], memberIDs: [], pieceKeys: [], stepCount: b.step_count,
                                     isLive: b.is_live, isPartial: b.is_partial, startedAt: b.started_at?.date, endedAt: b.ended_at?.date)
            let tools = fixture.tools.enumerated().map { $1.merged(id: $0) }
            let thought = b.streaming_thinking.map {
                LiveStep.thought(id: "thought", text: $0.text, startedAt: $0.created_at.date, running: true)
            }
            let summary = b.is_live
                ? ReceiptSummary(newest: tools.map(LiveStep.tool) + [thought].compactMap { $0 }, context: .init())
                : ReceiptSummary(tools: tools, context: .init())
            let expected = fixture.expected
            let id = Comment(rawValue: fixture.id)
            #expect(summary.shape.rawValue == expected.shape, id)
            if summary.shape != .line {
                let header = block.receiptHeader(now: now)
                #expect(header.title == expected.header, id)
                #expect(header.steps == expected.steps, id)
            }
            #expect(summary.lines.count == expected.lines.count, id)
            #expect(summary.tally.joined(separator: " · ") == (expected.tally ?? ""), id)
            for (line, target) in zip(summary.lines, expected.lines) {
                #expect(line.label == target.label, id)
                #expect(line.warning == (target.failed_icon == true), id)
                #expect(line.running == (target.running == true), id)
                #expect(line.policy == (target.policy == true), id)
                #expect(line.added == (target.added ?? 0), id)
                #expect(line.removed == (target.removed ?? 0), id)
                #expect(line.signal?.rawValue == target.signal, id)
                #expect(line.count == target.count, id)
                #expect(line.exitCode == target.exit_code, id)
                #expect(line.time(now: now) == (target.duration ?? target.elapsed), id)
            }
            if fixture.id == "F02" {
                #expect(summary.spoken(header: block.receiptHeader(now: now), expanded: false) == "Ran go test, exit code 1, 3 seconds.")
            }
        }
    }

    @Test func clocks() {
        #expect(receiptDuration(-1) == nil)
        #expect(receiptDuration(0.999) == nil)
        #expect(receiptDuration(59) == "59s")
        #expect(receiptDuration(60) == "1m 00s")
        #expect(receiptDuration(61) == "1m 01s")
        #expect(receiptDuration(3599) == "59m 59s")
        #expect(receiptDuration(3600) == "1h 00m")
        #expect(receiptDuration(109, spoken: true) == "1 minute 49 seconds")
        #expect(receiptDuration(109, spoken: true, live: true) == "1 minute")
    }

    @Test func parallelAndLive() {
        let reads = (1...5).map { MergedTool(id: String($0), name: "read_file", status: .running) }
        let live = ReceiptSummary(newest: reads.map(LiveStep.tool), context: .init())
        #expect(live.lines.map(\.label) == ["Reading 5 files…"])
        #expect(live.lines.map(\.id) == ["1"])
        #expect(live.tally.isEmpty)
        let done = reads.map { var tool = $0; tool.status = .completed; return tool }
        let summary = ReceiptSummary(tools: done, context: .init())
        #expect(summary.lines.map(\.label) == ["Read 5 files"])
        #expect(summary.tally == ["5 reads"])
    }

    @Test func interruptedAndMalformedResults() {
        let killed = MergedTool(id: "a", name: "process_output", result: .object(["exit_code": .number(137)]),
                                status: .completed, killedBySignal: .terminate)
        let failed = MergedTool(id: "b", name: "advisor", result: .object(["type": .string("error")]), status: .completed)
        let other = MergedTool(id: "c", name: "unknown", args: .string("{"), result: .string("?"), status: .completed)
        let summary = ReceiptSummary(tools: [failed, other, killed], context: .init())
        #expect(summary.failures == 1)
        #expect(summary.lines.last?.signal == .terminate)
        #expect(summary.lines.last?.exitCode == nil)
        #expect(summary.lines.first?.warning == true)
    }
}

extension ReceiptSummaryTests {
    @Test func aLongRecoveredFailureStaysInTheTallyOnly() {
        let args = JSONValue.object(["command": .string("go test")])
        let fail = MergedTool(id: "a", name: "execute", args: args, result: .object([
            "exit_code": .number(1), "duration_ms": .number(30000),
        ]), status: .completed)
        let ok = MergedTool(id: "b", name: "execute", args: args, result: .object(["exit_code": .number(0)]), status: .completed)
        let summary = ReceiptSummary(tools: [fail, ok], context: .init())
        #expect(summary.lines.map(\.id) == ["b"])
        #expect(summary.failures == 1)
        let later = ReceiptSummary(tools: [ok, fail], context: .init())
        #expect(later.lines.map(\.id) == ["b", "a"])
    }

    @Test func failedCommandBeforeEditKeepsStepOrder() {
        let command = MergedTool(id: "command", name: "execute", args: .object(["command": .string("go test")]),
                                 result: .object(["exit_code": .number(1)]), status: .completed)
        let edit = MergedTool(id: "edit", name: "edit_files", args: .object(["files": .array([])]),
                              result: .object(["error": .string("failed")]), isError: true, status: .error)
        let summary = ReceiptSummary(tools: [command, edit], context: .init())
        #expect(summary.lines.map(\.id) == ["command", "edit"])
    }

    @Test func duplicateToolIDsDoNotCrashAndProduceLines() {
        let command = MergedTool(id: "shared", name: "execute", args: .object(["command": .string("go test")]),
                                 result: .object(["exit_code": .number(0)]), status: .completed)
        let edit = MergedTool(id: "shared", name: "edit_files", args: .object(["files": .array([])]),
                              result: .object([:]), status: .completed)
        let summary = ReceiptSummary(tools: [command, edit], context: .init())
        #expect(summary.lines.count == 2)
    }

    @Test func computerActionsAndTimeouts() {
        let actions = (1...4).map { MergedTool(id: String($0), name: "computer", result: .object([:]), status: .completed) }
        let wait = MergedTool(id: "wait", name: "wait_agent", result: .object(["timed_out": .bool(true)]), status: .completed)
        let summary = ReceiptSummary(tools: actions + [wait], context: .init())
        #expect(summary.lines.last?.warning == true)
        #expect(summary.lines.first?.count == "4 actions")
        #expect(summary.tally == ["5 other", "1 failed"])
    }
}

extension ReceiptSummaryTests {
    @Test func previewsTheNewestThreeSteps() {
        let ran = (1...4).map { MergedTool(id: "c\($0)", name: "execute", args: .object(["command": .string("go test")]),
                                           result: .object(["exit_code": .number(0)]), status: .completed) }
        let steps = ran.map(LiveStep.tool) + [.thought(id: "t", text: "**The fix**", startedAt: nil, running: false), .waiting]
        let summary = ReceiptSummary(newest: steps, context: .init())
        #expect(summary.lines.map(\.id) == ["c4", "t", "waiting"])
        #expect(summary.lines.map(\.running) == [false, false, true])
        #expect(ReceiptSummary(newest: Array(steps.prefix(2)), context: .init()).lines.map(\.id) == ["c1", "c2"])
    }
}

extension ReceiptSummaryTests {
    @Test func singleFinishedCommandHasTallyWithoutChangingClosedSpeech() {
        let command = MergedTool(id: "command", name: "execute",
                                 args: .object(["command": .string("go test")]),
                                 result: .object(["exit_code": .number(0)]), status: .completed)
        let summary = ReceiptSummary(tools: [command], context: .init())
        #expect(summary.tally == ["1 command"])
        #expect(summary.spoken(header: ReceiptHeader(title: "Worked for 1s", steps: "1 step"), expanded: false) == "Ran go test.")
    }

    @Test func singleEditHasNoTime() {
        let edit = MergedTool(
            id: "edit",
            name: "edit_files",
            args: .object(["files": .array([.object([
                "path": .string("a.txt"),
                "edits": .array([.object(["search": .string("old\n"), "replace": .string("new\nnew\n")])]),
            ])])]),
            result: .object(["ok": .bool(true)]),
            status: .completed,
            startedAt: Timestamp(date: Date(timeIntervalSince1970: 100)),
            endedAt: Timestamp(date: Date(timeIntervalSince1970: 102))
        )
        let summary = ReceiptSummary(tools: [edit], context: .init())
        #expect(summary.shape == .line)
        #expect(summary.lines[0].added == 2)
        #expect(summary.lines[0].duration == nil)
    }
}
