import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

/// `OpenPreviewTool.tsx` and `previewAccess` (`AgentChatPageView.tsx`).
@MainActor
@Suite("open_preview presenter")
struct OpenPreviewPresenterTests {
    private let result: [String: JSONValue] = [
        "title": .string("Docs site"),
        "workspace_id": .string("ws-1"),
        "agent_name": .string("main"),
        "preview_slug": .string("preview--docs"),
        "url_path": .string("/guide"),
    ]

    private func present(
        args: JSONValue? = .object(["title": .string("  Args title ")]),
        result: JSONValue?,
        status: ToolStatus = .completed,
        isError: Bool = false,
        access: ToolPreviewAccess? = ToolPreviewAccess(workspaceID: "ws-1", agentName: "main")
    ) throws -> ToolPresentation {
        var context = ToolPresentationContext()
        context.previewAccess = access
        let tool = MergedTool(id: "t1", name: "open_preview", args: args, result: result, isError: isError, status: status)
        return try #require(presentTool(tool, context: context))
    }

    private func with(_ key: String, _ value: JSONValue?) -> JSONValue {
        var record = result
        record[key] = value
        return .object(record)
    }

    @Test("A valid result is the preview the card opens")
    func parsesTheResult() {
        let target = parseOpenPreviewResult(.object(result), toolID: "t1")
        #expect(target == AppPreviewTarget(
            id: "t1", title: "Docs site", workspaceID: "ws-1", agentName: "main", slug: "preview--docs", urlPath: "/guide"
        ))
        #expect(parseOpenPreviewResult(with("url_path", nil), toolID: "t1")?.urlPath == nil)
        #expect(parseOpenPreviewResult(with("title", .string(String(repeating: "\u{E9}", count: 80))), toolID: "t1") != nil)
    }

    @Test("A result that fails the web's checks opens nothing", arguments: [
        ("title", JSONValue.string("")),
        ("title", .string(String(repeating: "a", count: 81))),
        ("title", .string("Docs\u{202E}site")),
        ("title", .string("Docs\nsite")),
        ("title", .string("Docs\u{2028}site")),
        ("title", .number(1)),
        ("workspace_id", .null),
        ("agent_name", .number(1)),
        ("preview_slug", .string("docs")),
        ("url_path", .string("guide")),
        ("url_path", .null),
    ])
    func rejectsInvalidResults(key: String, value: JSONValue) {
        #expect(parseOpenPreviewResult(with(key, value), toolID: "t1") == nil)
    }

    @Test("Labels follow the call's status, titled by the result, the args or \"preview\"")
    func labels() throws {
        #expect(try present(result: nil, status: .running).label == "Preparing Args title…")
        #expect(try present(args: nil, result: nil, status: .running).label == "Preparing preview…")
        #expect(try present(result: .object(result)).label == "Docs site")
        #expect(try present(result: .object(["error": .string("no port")]), status: .error).label == "Failed to open Args title")
    }

    @Test("A failed call shows its error, or the web's fallback, and no action")
    func failedCall() throws {
        let failed = try present(result: .object(["error": .string("no port")]), isError: true)
        #expect(failed.errorMessage == "no port")
        #expect(failed.preview == nil)
        #expect(try present(result: .object(result), status: .error).preview == nil)
        #expect(try present(result: nil, isError: true).errorMessage == "Failed to open preview")
        #expect(try present(result: .object(result)).body == nil)
        #expect(try present(result: .object(result)).icon == "network")
    }

    @Test("The owner opens the preview; others see why they cannot")
    func access() throws {
        let target = try #require(parseOpenPreviewResult(.object(result), toolID: "t1"))
        #expect(try present(result: .object(result)).preview == .open(target))
        #expect(try present(result: .object(result), access: nil).preview == nil)
        #expect(try present(result: nil, status: .running).preview == nil)

        let other = "This preview belongs to a different workspace or agent."
        let reader = ToolPreviewAccess(workspaceID: "ws-1", agentName: "main", unavailableReason: "Only the owner.")
        #expect(try present(result: .object(result), access: reader).preview == .unavailable("Only the owner."))
        let otherWorkspace = ToolPreviewAccess(workspaceID: "ws-2", agentName: "main", unavailableReason: "Only the owner.")
        #expect(try present(result: .object(result), access: otherWorkspace).preview == .unavailable(other))
        let otherAgent = ToolPreviewAccess(workspaceID: "ws-1", agentName: "dev")
        #expect(try present(result: .object(result), access: otherAgent).preview == .unavailable(other))
    }

    @Test("Access needs the open-preview experiment, a workspace and an agent; only the owner opens")
    func accessFromTheChat() throws {
        var workspace = try WireJSON.decoder.decode(Workspace.self, from: Fixture.data("workspace-detail", "captured-local"))
        workspace.id = "ws-1"
        workspace.ownerID = "me"
        let owner = ToolPreviewAccess(experiments: [.openPreview], workspace: workspace, agentName: "main", currentUserID: "me")
        #expect(owner == ToolPreviewAccess(workspaceID: "ws-1", agentName: "main"))
        let reader = ToolPreviewAccess(experiments: [.openPreview], workspace: workspace, agentName: "main", currentUserID: "you")
        #expect(reader?.unavailableReason == "Only the workspace owner can open this preview.")
        #expect(ToolPreviewAccess(experiments: [], workspace: workspace, agentName: "main", currentUserID: "me") == nil)
        #expect(ToolPreviewAccess(experiments: [.openPreview], workspace: nil, agentName: "main", currentUserID: "me") == nil)
        #expect(ToolPreviewAccess(experiments: [.openPreview], workspace: workspace, agentName: nil, currentUserID: "me") == nil)
    }

    @Test("A tool of an MCP server with the same name opens nothing")
    func mcpTool() throws {
        let tool = MergedTool(
            id: "t1", name: "open_preview", result: .object(result), isError: false, status: .completed, mcpServerConfigID: "mcp-1"
        )
        var context = ToolPresentationContext()
        context.previewAccess = ToolPreviewAccess(workspaceID: "ws-1", agentName: "main")
        #expect(presentOpenPreview(tool, context)?.preview == .unavailable("Only the built-in preview tool can open a preview."))
    }

    /// `auto_open` in `shared/fixtures/contracts/live-previews.json`, for both apps.
    @Test("Only previews published after the catch-up open by themselves")
    func livePreviews() throws {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/live-previews.json"))
        let cases = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["auto_open"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let effects = RecordingEffects()
            let controller = ChatStreamController(store: ChatStore(chatID: "chat"), effects: effects)
            for frames in try #require(item["connections"] as? [[[[String: Any]]]]) {
                controller.handleOpen()
                for frame in frames { controller.handleFrame(try JSONSerialization.data(withJSONObject: frame)) }
            }
            let isOwner = item["owner"] as? Bool ?? true
            let access = ToolPreviewAccess(workspaceID: "ws-1", agentName: "main", unavailableReason: isOwner ? nil : "Not yours")
            #expect(access.livePreviews(in: effects.live).map(\.slug) == item["opened"] as? [String], "\(item["name"] ?? "")")
        }
    }
}
