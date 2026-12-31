import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// Ports of the workspace, template, skill and tool-search tool cards in
/// `AP/components/ChatElements/tools/` (`docs/07` tool table). Labels and
/// field names must match the web source exactly.
@MainActor
@Suite("Workspace tool presenters")
struct WorkspaceToolPresenterTests {
    private func tool(
        _ name: String,
        args: JSONValue? = nil,
        result: JSONValue? = nil,
        status: ToolStatus = .completed,
        isError: Bool = false
    ) -> MergedTool {
        MergedTool(id: "t1", name: name, args: args, result: result, isError: isError, status: status)
    }

    private func present(_ tool: MergedTool) throws -> ToolPresentation {
        try #require(presentTool(tool))
    }

    // MARK: create_workspace

    @Test("create_workspace running is expanded with the creating label")
    func createRunning() throws {
        let card = try present(tool("create_workspace", status: .running))
        #expect(card.label == "Creating workspace…")
        #expect(card.defaultState == .expanded)
        #expect(card.icon == "server.rack")
        #expect(card.body == .buildLog(ToolBuildLog(buildID: nil, isRunning: true, showsAgentLogs: true)))
    }

    @Test("A finished workspace call shows its result's build log, and none without a build; stop cards have no agent log")
    func buildLogBodies() throws {
        let created = try present(tool("create_workspace", result: .object(["build_id": .string("b1")])))
        #expect(created.body == .buildLog(ToolBuildLog(buildID: "b1", isRunning: false, showsAgentLogs: true)))
        #expect(try present(tool("create_workspace", result: .object(["build_id": .string("")]))).body == nil)

        let started = try present(tool("start_workspace", result: .object(["build_id": .string("b2")])))
        #expect(started.body == .buildLog(ToolBuildLog(buildID: "b2", isRunning: false, showsAgentLogs: true)))
        let stopping = try present(tool("stop_workspace", status: .running))
        #expect(stopping.body == .buildLog(ToolBuildLog(buildID: nil, isRunning: true)))
        let noBuild = try present(tool("start_workspace", result: .object(["build_id": .string("b3"), "no_build": .bool(true)])))
        #expect(noBuild.body == nil)
    }

    @Test("create_workspace success names the workspace")
    func createSuccess() throws {
        let card = try present(tool("create_workspace", result: .object([
            "workspace_name": .string("my-ws"),
            "created": .bool(true),
        ])))
        #expect(card.label == "Created my-ws")
        #expect(card.defaultState == .collapsed)
        #expect(!card.isError)
    }

    @Test("create_workspace without a result name falls back to workspace")
    func createNoName() throws {
        let card = try present(tool("create_workspace", result: .object([:])))
        #expect(card.label == "Created workspace")
    }

    @Test("create_workspace with created false says the workspace already exists")
    func createAlreadyExists() throws {
        let card = try present(tool("create_workspace", result: .object([
            "workspace_name": .string("my-ws"),
            "created": .bool(false),
        ])))
        #expect(card.label == "Workspace my-ws already exists")
        #expect(!card.isError)
    }

    @Test("create_workspace failure names the workspace and surfaces the error")
    func createFailed() throws {
        let card = try present(tool(
            "create_workspace",
            result: .object([
                "workspace_name": .string("my-ws"),
                "error": .string("backend unreachable"),
            ]),
            isError: true
        ))
        #expect(card.label == "Failed to create my-ws")
        #expect(card.isError)
        #expect(card.errorMessage == "backend unreachable")
    }

    @Test("create_workspace without a name fails with the generic subject")
    func createFailedNoName() throws {
        let card = try present(tool("create_workspace", isError: true))
        #expect(card.label == "Failed to create workspace")
        #expect(card.errorMessage == "Failed to create workspace")
    }

    @Test("create_workspace quota errors use the result title")
    func createQuotaTitle() throws {
        let card = try present(tool("create_workspace", result: .object([
            "error_code": .string("INSUFFICIENT_QUOTA"),
            "title": .string("  Team plan limit  "),
        ])))
        #expect(card.label == "Team plan limit")
        #expect(!card.isError)
    }

    @Test("create_workspace quota errors without a title fall back to the quota string")
    func createQuotaFallback() throws {
        let card = try present(tool("create_workspace", result: .object([
            "error_code": .string("INSUFFICIENT_QUOTA"),
        ])))
        #expect(card.label == "Workspace quota reached")
    }

    @Test("create_workspace links to the workspace once it is not running")
    func createLink() throws {
        let result: JSONValue = .object([
            "owner_name": .string("jordan"),
            "workspace_name": .string("my-ws"),
        ])
        let done = try present(tool("create_workspace", result: result))
        #expect(done.link == .workspace(owner: "jordan", name: "my-ws"))
        let failed = try present(tool("create_workspace", result: result, isError: true))
        #expect(failed.link == .workspace(owner: "jordan", name: "my-ws"))
        let running = try present(tool("create_workspace", result: result, status: .running))
        #expect(running.link == nil)
    }

    @Test("create_workspace without an owner or workspace name has no link")
    func createNoLink() throws {
        let noOwner = try present(tool("create_workspace", result: .object(["workspace_name": .string("my-ws")])))
        #expect(noOwner.link == nil)
        let noName = try present(tool("create_workspace", result: .object(["owner_name": .string("jordan")])))
        #expect(noName.link == nil)
    }

    // MARK: start_workspace, stop_workspace

    @Test("start_workspace labels running, success and failure")
    func startWorkspace() throws {
        let running = try present(tool("start_workspace", status: .running))
        #expect(running.label == "Starting workspace…")
        #expect(running.defaultState == .expanded)
        #expect(running.icon == "power")

        let done = try present(tool("start_workspace", result: .object(["workspace_name": .string("dev")])))
        #expect(done.label == "Started dev")
        #expect(done.defaultState == .collapsed)

        let failed = try present(tool("start_workspace", isError: true))
        #expect(failed.label == "Failed to start workspace")
        #expect(failed.errorMessage == "Failed to start workspace")
    }

    @Test("stop_workspace labels running, success and failure")
    func stopWorkspace() throws {
        let running = try present(tool("stop_workspace", status: .running))
        #expect(running.label == "Stopping workspace…")
        #expect(running.defaultState == .expanded)
        #expect(running.icon == "poweroff")

        let done = try present(tool("stop_workspace", result: .object(["workspace_name": .string("dev")])))
        #expect(done.label == "Stopped dev")

        let failed = try present(tool(
            "stop_workspace",
            result: .object(["reason": .string("build hung")]),
            isError: true
        ))
        #expect(failed.label == "Failed to stop workspace")
        #expect(failed.errorMessage == "build hung")
    }

    @Test("workspace lifecycle failures in the result body are promoted")
    func lifecycleErrorInResult() throws {
        let card = try present(tool("start_workspace", result: .object(["error": .string("quota exceeded")])))
        #expect(card.label == "Failed to start workspace")
        #expect(card.isError)
    }

    // MARK: list_templates

    @Test("list_templates lists one template singularly")
    func templatesOne() throws {
        let card = try present(tool("list_templates", result: .object([
            "templates": .array([.object(["name": .string("dev")])]),
            "count": .number(1),
        ])))
        #expect(card.label == "Listed 1 template")
        #expect(card.defaultState == .collapsed)
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.title) == ["dev"])
    }

    @Test("list_templates lists many templates with display names")
    func templatesMany() throws {
        let card = try present(tool("list_templates", result: .object([
            "templates": .array([
                .object(["name": .string("dev"), "display_name": .string("Dev Image")]),
                .object(["display_name": .string("Nameless")]),
                .object(["name": .string("bare")]),
            ]),
            "count": .number(3),
        ])))
        #expect(card.label == "Listed 3 templates")
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.title) == ["Dev Image", "Nameless", "bare"])
        #expect(rows.map(\.link) == [.app(.template(name: "dev")), nil, .app(.template(name: "bare"))])
    }

    @Test("list_templates running and countless results show the listing label")
    func templatesListing() throws {
        #expect(try present(tool("list_templates", status: .running)).label == "Listing templates…")
        let empty = try present(tool("list_templates", result: .object(["templates": .array([])])))
        #expect(empty.label == "Listing templates…")
        #expect(empty.body == nil)

        let indexFallback = try present(tool("list_templates", result: .object([
            "templates": .array([.object([:])]),
        ])))
        #expect(indexFallback.label == "Listed 1 template")
        guard case .rows(let rows)? = indexFallback.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.title) == ["Template 1"])
    }

    @Test("list_templates clamps a large count")
    func templatesLargeCount() throws {
        let card = try present(tool("list_templates", result: .object([
            "templates": .array([]),
            "count": .number(1e300),
        ])))
        #expect(card.label == "Listed \(Int.max.formatted(.number.locale(Locale(identifier: "en_US")))) templates")
    }

    // MARK: list_agents

    @Test("list_agents lists shown of total")
    func agentsListed() throws {
        let card = try present(tool("list_agents", result: .object([
            "agents": .array([
                .object([
                    "title": .string("Reviewer"), "status": .string("busy"), "type": .string("review"),
                    "chat_id": .string("6f1c2a0e-0000-4000-8000-000000000001"),
                ]),
                .object(["title": .string(""), "chat_id": .string("bad/id")]),
            ]),
            "total": .number(5),
        ])))
        #expect(card.label == "Listed 2 of 5 agents")
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.title) == ["Reviewer (review, busy)", "untitled (general, unknown)"])
        #expect(rows.map(\.link) == [.app(.chat(id: "6f1c2a0e-0000-4000-8000-000000000001")), nil])
    }

    @Test("list_agents running and empty results")
    func agentsListing() throws {
        let running = try present(tool("list_agents", status: .running))
        #expect(running.label == "Listing agents")
        #expect(try present(tool("list_agents", result: .object(["agents": .array([]), "total": .number(0)]))).label == "Listed 0 agents")
    }

    @Test("list_agents clamps a large total")
    func agentsLargeTotal() throws {
        let card = try present(tool("list_agents", result: .object([
            "agents": .array([.object(["title": .string("Reviewer")])]),
            "total": .number(1e300),
        ])))
        #expect(card.label == "Listed 1 of \(Int.max.formatted(.number.locale(Locale(identifier: "en_US")))) agents")
    }

    @Test("list_agents surfaces a plain string error result")
    func agentsStringError() throws {
        let card = try present(tool("list_agents", result: .string("agents unavailable"), isError: true))
        #expect(card.errorMessage == "agents unavailable")
    }

    // MARK: list_subagent_models

    @Test("list_subagent_models labels singular and plural counts")
    func subagentModelsLabels() throws {
        let one = try present(tool("list_subagent_models", result: .object([
            "models": .array([.object(["model": .string("claude")])]),
        ])))
        #expect(one.label == "Listed 1 subagent model")
        let many = try present(tool("list_subagent_models", result: .object([
            "models": .array([.object([:]), .object([:])]),
        ])))
        #expect(many.label == "Listed 2 subagent models")
        #expect(try present(tool("list_subagent_models", result: .object(["models": .array([])]))).label == "Listed 0 subagent models")
        #expect(try present(tool("list_subagent_models", status: .running)).label == "Listing subagent models…")
    }

    @Test("list_subagent_models rows show display names, effort ranges and context")
    func subagentModelsRows() throws {
        let card = try present(tool("list_subagent_models", result: .object([
            "models": .array([
                .object([
                    "display_name": .string("  Claude  "),
                    "model": .string("claude-x"),
                    "reasoning_efforts": .array([.string("low"), .string("medium"), .string("high")]),
                    "context_limit": .number(200_000),
                ]),
                .object(["model": .string("  ")]),
            ]),
        ])))
        #expect(card.label == "Listed 2 subagent models")
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.count == 2)
        #expect(rows[0].title == "Claude")
        #expect(rows[0].detail == "low - high (200K)")
        #expect(rows[1].title == "Unknown model")
        #expect(rows[1].detail == nil)
    }

    // MARK: read_template

    @Test("read_template labels the template name without content")
    func readTemplate() throws {
        let running = try present(tool("read_template", status: .running))
        #expect(running.label == "Reading template…")
        #expect(running.body == nil)

        let named = try present(tool("read_template", result: .object([
            "template": .object(["name": .string("dev"), "display_name": .string("Dev Image")]),
        ])))
        #expect(named.label == "Read template Dev Image")
        #expect(named.body == nil)

        let unnamed = try present(tool("read_template", result: .object([
            "template": .object(["name": .string("dev")]),
        ])))
        #expect(unnamed.label == "Read template dev")

        #expect(try present(tool("read_template", result: .object(["template": .null]))).label == "Read template")
    }

    // MARK: read_skill, read_skill_file

    @Test("read_skill labels the skill and shows the body as markdown")
    func readSkill() throws {
        let running = try present(tool("read_skill", args: .object(["name": .string("deploy")]), status: .running))
        #expect(running.label == "Reading skill deploy…")

        let done = try present(tool(
            "read_skill",
            args: .object(["name": .string("deploy")]),
            result: .object(["body": .string("# Deploy steps")])
        ))
        #expect(done.label == "Read skill deploy")
        #expect(done.body == .markdown("# Deploy steps"))
        #expect(done.icon == "doc.text")

        let unnamed = try present(tool("read_skill", result: .object(["body": .string("content")])))
        #expect(unnamed.label == "Read skill")
    }

    @Test("read_skill_file builds the label from name and path")
    func readSkillFile() throws {
        let both = try present(tool(
            "read_skill_file",
            args: .object(["name": .string("deploy"), "path": .string("SKILL.md")]),
            result: .object(["content": .string("steps")])
        ))
        #expect(both.label == "Read deploy/SKILL.md")
        #expect(both.body == .markdown("steps"))

        let nameOnly = try present(tool("read_skill_file", args: .object(["name": .string("deploy")])))
        #expect(nameOnly.label == "Read deploy")

        let pathOnly = try present(tool("read_skill_file", args: .object(["path": .string("SKILL.md")]), status: .running))
        #expect(pathOnly.label == "Reading SKILL.md…")

        let neither = try present(tool("read_skill_file"))
        #expect(neither.label == "Read skill file")
    }

    @Test("skill reads surface errors and the fallback tooltip")
    func skillErrors() throws {
        let card = try present(tool("read_skill", result: .object(["error": .string("no such skill")]), isError: true))
        #expect(card.label == "Read skill")
        #expect(card.errorMessage == "no such skill")
        #expect(card.isError)
        #expect(try present(tool("read_skill_file", isError: true)).errorMessage == "Failed to read skill")
    }

    // MARK: find_tools

    @Test("find_tools running shows the search terms without an ellipsis")
    func findToolsRunning() throws {
        let card = try present(tool(
            "find_tools",
            args: .object(["queries": .array([.string("deploy"), .string(" build ")])]),
            status: .running
        ))
        #expect(card.label == "Searching tools: deploy, build")
    }

    @Test("find_tools matches lead the label and list name and description")
    func findToolsMatches() throws {
        let card = try present(tool(
            "find_tools",
            args: .object(["queries": .array([.string("deploy")])]),
            result: .object(["matches": .array([
                .object(["name": .string("start_workspace"), "description": .string("Starts a workspace")]),
                .object(["name": .string("stop_workspace"), "description": .string("")]),
            ])])
        ))
        #expect(card.label == "Matched 2 tools: start_workspace, stop_workspace")
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows[0].title == "start_workspace")
        #expect(rows[0].detail == "Starts a workspace")
        #expect(rows[1].detail == nil)
    }

    @Test("find_tools rows take the icon of the server with the longest matching slug")
    func findToolsServerIcons() throws {
        var context = ToolPresentationContext()
        context.mcpSlugIcons = ["git": "/icon/git.svg", "git__hub": "/icon/github.svg", "plain": ""]
        let names = ["git__hub__search", "git__log", "plain__run", "gitlab__run", "execute"]
        let call = tool(
            "find_tools",
            args: .object(["queries": .array([.string("run")])]),
            result: .object(["matches": .array(names.map { .object(["name": .string($0), "description": .string("Runs\n")]) })])
        )
        guard case .rows(let rows)? = presentFindTools(call, context)?.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.toolIcon?.mcpIcon) == ["/icon/github.svg", "/icon/git.svg", nil, nil, nil])
        #expect(rows.last?.toolIcon?.symbol == toolIconNames["execute"])
        #expect(rows.first?.detail == "Runs")
    }

    @Test("find_tools singular match, no match and no search terms")
    func findToolsOutcomes() throws {
        let one = try present(tool(
            "find_tools",
            args: .object(["names": .array([.string("exec")])]),
            result: .object(["matches": .array([.object(["name": .string("execute"), "description": .string("Runs a command")])])])
        ))
        #expect(one.label == "Matched 1 tool: execute")

        let none = try present(tool(
            "find_tools",
            args: .object(["queries": .array([.string("deploy")])]),
            result: .object(["matches": .array([])])
        ))
        #expect(none.label == "No tools matched: deploy")
        #expect(none.body == nil)

        let noTerms = try present(tool("find_tools", args: .object([:]), result: .object(["matches": .array([])])))
        #expect(noTerms.label == "No tools matched")
    }

    @Test("find_tools failures keep the search terms and use the result error")
    func findToolsFailed() throws {
        let card = try present(tool(
            "find_tools",
            args: .object(["queries": .array([.string("deploy")])]),
            result: .object(["error": .string("registry offline")]),
            isError: true
        ))
        #expect(card.label == "Failed to search tools: deploy")
        #expect(card.isError)
        #expect(card.errorMessage == "registry offline")
        #expect(card.body == nil)
    }

    @Test("find_tools malformed args fall back to the generic card")
    func findToolsMalformedArgs() throws {
        let card = try present(tool(
            "find_tools",
            args: .object(["queries": .string("not a list")]),
            result: .object(["matches": .array([])])
        ))
        #expect(card.label == "find_tools")
        guard case .inputOutput(let input, _)? = card.body else {
            Issue.record("expected generic input output")
            return
        }
        #expect(input != nil)
    }

    @Test("find_tools malformed match entries fall back to the generic card")
    func findToolsMalformedResult() throws {
        let card = try present(tool(
            "find_tools",
            args: .object(["queries": .array([.string("deploy")])]),
            result: .object(["matches": .array([.object(["name": .string("execute")])])])
        ))
        #expect(card.label == "find_tools")
    }
}