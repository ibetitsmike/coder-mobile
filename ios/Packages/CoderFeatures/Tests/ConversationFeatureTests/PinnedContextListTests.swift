import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The context popover's pinned lists (`ContextUsageIndicator.tsx:315-410`).
struct PinnedContextListTests {
    private func list(_ resources: [[String: Any]]) throws -> PinnedContextList {
        let data = try JSONSerialization.data(withJSONObject: resources)
        return PinnedContextList(try JSONDecoder().decode([ChatContextResource].self, from: data))
    }

    private func resource(_ source: String, _ kind: String, _ status: String = "ok", extra: [String: Any] = [:]) -> [String: Any] {
        ["source": source, "kind": kind, "status": status, "size_bytes": 0].merging(extra) { $1 }
    }

    @Test("Only usable resources are listed, each kind in its own list")
    func derivation() throws {
        let list = try list([
            resource("/home/coder/AGENTS.md", "instruction_file"),
            resource("/home/coder/OLD.md", "instruction_file", "oversize"),
            resource("/home/coder/.coder/skills/deploy", "skill", extra: ["skill_name": "deploy", "skill_description": "Deploy the app."]),
            resource("/home/coder/.coder/skills/lint", "skill"),
            resource("/home/coder/.mcp.json", "mcp_config"),
            resource("github", "mcp_server", extra: ["tools": [["name": "search_issues"]]]),
            resource("storybook", "mcp_server", "unreadable"),
            resource("codex", "acp_harness", extra: ["source_path": "/home/coder/.coder/acp"]),
        ])
        #expect(list.files == [.init(path: "/home/coder/AGENTS.md", dir: "/home/coder")])
        #expect(list.skills.map(\.name) == ["deploy", "lint"])
        #expect(list.skills[0].description == "Deploy the app.")
        #expect(list.mcpConfigs == ["/home/coder/.mcp.json"])
        #expect(list.mcpServers.map(\.name) == ["github", "storybook"])
        #expect(list.mcpServers.map(\.connected) == [true, false])
        #expect(list.mcpServers[0].tools.map(\.name) == ["search_issues"])
        #expect(list.harnesses == [.init(slug: "codex", dir: "/home/coder/.coder/acp")])
        #expect(list.issues.map(\.name) == ["OLD.md", "storybook"])
        #expect(list.issues(of: .mcpServer).map(\.status) == [.unreadable])
    }

    @Test("Blank names never render as empty rows")
    func blankNames() throws {
        let list = try list([
            resource("  ", "instruction_file"),
            resource("", "mcp_config"),
            resource(" ", "mcp_server"),
            resource("", "acp_harness"),
            resource("", "skill", "invalid"),
        ])
        #expect(list.isEmpty)
    }

    @Test("An issue is named by its skill, else its basename, else its source")
    func issueNames() throws {
        let list = try list([
            resource("/home/coder/skills/moo", "skill", "invalid", extra: ["skill_name": "coder-review", "error": "bad front matter"]),
            resource("/home/coder/AGENTS.md", "instruction_file", "unreadable"),
            resource("/home/coder/", "instruction_file", "unreadable"),
        ])
        #expect(list.issues.map(\.name) == ["coder-review", "AGENTS.md", "/home/coder/"])
        #expect(list.issues[0].error == "bad front matter")
        #expect(list.issues[0].kindLabel == "skill")
        #expect(list.issues[1].kindLabel == "file")
    }

    @Test("Sections show for their items or their issues alone")
    func sectionsShowForIssuesAlone() throws {
        let list = try list([
            resource("/home/coder/AGENTS.md", "instruction_file", "unreadable"),
            resource("/home/coder/.mcp.json", "mcp_config", "invalid"),
        ])
        #expect(list.showsFiles)
        #expect(!list.showsSkills)
        #expect(list.showsMCP)
        #expect(!list.hasMCP)
        #expect(!list.showsHarnesses)
        #expect(list.filesDetail == "0 files")
        #expect(list.mcpDetail == "0 of 0 connected")
    }

    @Test("Section details count what is listed")
    func details() throws {
        let one = try list([resource("/a/AGENTS.md", "instruction_file"), resource("x", "mcp_server"), resource("y", "mcp_server", "excluded")])
        #expect(one.filesDetail == "1 file")
        #expect(one.mcpDetail == "1 of 2 connected")
        let two = try list([resource("/a/AGENTS.md", "instruction_file"), resource("/b/AGENTS.md", "instruction_file"), resource("/s/deploy", "skill")])
        #expect(two.filesDetail == "2 files")
        #expect(two.skillsDetail == "1 available")
    }

    @Test("Resources group by directory in first-seen order")
    func grouping() throws {
        let list = try list([
            resource("/home/coder/AGENTS.md", "instruction_file"),
            resource("/home/coder/site/AGENTS.md", "instruction_file"),
            resource("/home/coder/CLAUDE.md", "instruction_file"),
            resource("NOTES.md", "instruction_file"),
        ])
        #expect(list.fileGroups.map(\.dir) == ["/home/coder", "/home/coder/site", ""])
        #expect(list.fileGroups[0].items.map(\.name) == ["AGENTS.md", "CLAUDE.md"])
    }

    @Test("Path helpers match utils/path.ts")
    func paths() {
        #expect(contextPathDirname("/AGENTS.md") == "/")
        #expect(contextPathDirname("AGENTS.md") == "")
        #expect(contextPathDirname("/home/coder/AGENTS.md") == "/home/coder")
        #expect(contextPathBasename("/home/coder/AGENTS.md") == "AGENTS.md")
        #expect(contextPathBasename("/home/coder/") == "/home/coder/")
        #expect(contextPathBasename("AGENTS.md") == "AGENTS.md")
    }

    @Test("A resource of an unknown kind is listed nowhere but still counts as an issue")
    func unknownKind() throws {
        let list = try list([resource("thing", "future_kind"), resource("other", "future_kind", "broken")])
        #expect(!list.showsFiles && !list.showsSkills && !list.showsMCP && !list.showsHarnesses)
        #expect(list.hasIssues)
        #expect(list.issues[0].status.rawValue == "broken")
    }

    @Test("The sheet's pages are Context, then each kind with a resource or an issue, with its count")
    func pages() throws {
        let list = try list([
            resource("/home/coder/AGENTS.md", "instruction_file"),
            resource("/home/coder/skills/moo", "skill", "invalid"),
            resource("github", "mcp_server"),
            resource("storybook", "mcp_server", "unreadable"),
        ])
        #expect(list.pages == [.context, .files, .skills, .mcp])
        #expect(list.pages.map { list.title(of: $0) } == ["Context", "Context files", "Skills", "MCP servers"])
        #expect(list.pages.map { list.detail(of: $0) } == [nil, "1 file", "0 available", "1 of 2 connected"])
        #expect(list.pages.map { list.hasIssues(on: $0) } == [false, false, true, true])
    }

    @Test("Without resources the sheet has only Context, so its title is no menu")
    func contextOnly() throws {
        #expect(try list([]).pages == [.context])
        #expect(try list([resource("thing", "future_kind", "broken")]).pages == [.context])
    }

    @Test("An ACP harness gets its page, titled for its agents")
    func harnessPage() throws {
        let list = try list([resource("codex", "acp_harness", extra: ["source_path": "/home/coder/.coder/acp"])])
        #expect(list.pages == [.context, .acp])
        #expect(list.title(of: .acp) == "ACP agents")
        #expect(list.detail(of: .acp) == "1 available")
    }
}
