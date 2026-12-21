import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private func parts(_ text: String) throws -> [ChatMessagePart] {
    try JSONDecoder().decode([ChatMessagePart].self, from: Data(text.utf8))
}

private func readFile(_ id: String, path: String, hookRewritten: Bool? = nil) -> MergedTool {
    MergedTool(
        id: id,
        name: "read_file",
        args: .object(["path": .string(path)]),
        result: .object(["content": .string("x")]),
        isError: false,
        status: .completed,
        hookRewritten: hookRewritten
    )
}

/// `hook_rewritten` and the "Modified by policy" badge
/// (`ToolCall.tsx:58-83`, `:212-224`, `ReadFilesTool.tsx:51-62`).
@Suite("Policy badge")
struct PolicyBadgeTests {
    @Test("The call's flag survives the merge with a result that has none")
    func mergeKeepsCallFlag() throws {
        let parsed = parseMessageContent(try parts("""
        [
          {"type":"tool-call","tool_call_id":"c1","tool_name":"execute","args":{"command":"ls"},"hook_rewritten":true},
          {"type":"tool-result","tool_call_id":"c1","tool_name":"execute","result":{"output":"ok","exit_code":0}}
        ]
        """))
        let tool = try #require(mergeTools(parsed.toolCalls, parsed.toolResults).first)
        #expect(tool.hookRewritten == true)
        #expect(presentTool(tool)?.hookRewritten == true)
    }

    @Test("A call without the flag shows no badge")
    func defaultsToFalse() throws {
        let parsed = parseMessageContent(try parts("""
        [{"type":"tool-call","tool_call_id":"c1","tool_name":"execute","args":{"command":"ls"}}]
        """))
        let tool = try #require(mergeTools(parsed.toolCalls, parsed.toolResults).first)
        let card = try #require(presentTool(tool))
        #expect(!card.hookRewritten)
        #expect(!card.spokenLabel.contains("modified by policy"))
    }

    @Test("A read group is flagged when any item is, and only that item inside")
    func readGroupAnyOf() throws {
        let group = try #require(presentReadFileGroup([
            readFile("a", path: "/src/a.go"),
            readFile("b", path: "/src/b.go", hookRewritten: true),
        ]))
        #expect(group.hookRewritten)
        guard case .cards(let items)? = group.body else {
            Issue.record("expected nested cards")
            return
        }
        #expect(items.map(\.hookRewritten) == [false, true])

        let clean = try #require(presentReadFileGroup([readFile("a", path: "/a"), readFile("b", path: "/b")]))
        #expect(!clean.hookRewritten)
    }

    @Test("The header's VoiceOver label ends with the policy phrase")
    func spokenLabel() throws {
        let card = try #require(presentTool(readFile("a", path: "/src/a.go", hookRewritten: true)))
        #expect(card.spokenLabel == "Read a.go, modified by policy")
    }
}
