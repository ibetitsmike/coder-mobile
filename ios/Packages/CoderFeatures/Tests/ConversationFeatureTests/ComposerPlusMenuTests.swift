import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// The captured chat's MCP selection and bound workspace.
private let chatServerID = "10000063-0000-4000-8000-000000000099"
private let boundWorkspaceID = "1000007e-0000-4000-8000-000000000126"
private let otherWorkspaceID = "10000065-0000-4000-8000-000000000101"

@MainActor
@Suite("Composer plus menu (docs/07 sections 3.7 and 3.8)")
struct ComposerPlusMenuTests {
    private func mcpFixture() async throws -> ComposerFixture {
        let fixture = try ComposerFixture(mcpServers: [
            ["id": chatServerID, "display_name": "GitHub", "auth_type": "oauth2", "auth_connected": true],
            ["id": "needs-sign-in", "auth_type": "oauth2", "auth_connected": false],
            ["id": "forced", "availability": "force_on"],
            ["id": "off"],
            ["id": "disabled", "enabled": false],
        ])
        try await fixture.start()
        let composer = fixture.composer
        Task { await composer.observeMCPServers() }
        try await fixture.until { composer.mcpServers != nil }
        return fixture
    }

    @Test("Rows list usable servers and forced ones; the chat record decides what is on")
    func mcpRows() async throws {
        let fixture = try await mcpFixture()
        defer { fixture.stop() }
        let rows = fixture.composer.mcpMenuRows
        #expect(rows.map(\.id) == [chatServerID, "forced", "off"])
        #expect(rows.map(\.isSelected) == [true, true, false])
        #expect(activeMCPServers(fixture.composer.mcpMenuRows).count == 2)
        #expect(fixture.composer.disconnectedMCPServerCount == 1)
    }

    @Test("Tool cards get the icons of the servers that have one, turned off or not")
    func mcpIcons() async throws {
        let fixture = try ComposerFixture(mcpServers: [
            ["id": "github", "icon_url": "/icon/github.svg"],
            ["id": "disabled", "icon_url": "https://example.com/icon.png", "enabled": false],
            ["id": "plain", "icon_url": ""],
        ])
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        Task { await composer.observeMCPServers() }
        try await fixture.until { composer.mcpServers != nil }
        #expect(composer.mcpIcons == ["github": "/icon/github.svg", "disabled": "https://example.com/icon.png"])
    }

    @Test("The MCP chip and the plus menu row show only once an enabled server exists", arguments: [false, true])
    func offersMCPServers(hasEnabled: Bool) async throws {
        var servers: [[String: Any]] = [["id": "disabled", "enabled": false]]
        if hasEnabled { servers.append(["id": "off"]) }
        let fixture = try ComposerFixture(mcpServers: servers)
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        #expect(!composer.offersMCPServers)
        Task { await composer.observeMCPServers() }
        try await fixture.until { composer.mcpServers != nil }
        #expect(composer.offersMCPServers == hasEnabled)
    }

    @Test("A switch changes what the next send carries and saves the selection for the organization")
    func mcpToggle() async throws {
        let fixture = try await mcpFixture()
        defer { fixture.stop() }
        let organizationID = try #require(fixture.conversation.chat?.organizationID)
        fixture.composer.setMCPServer(chatServerID, enabled: false)
        fixture.composer.setMCPServer("off", enabled: true)
        #expect(fixture.drafts.read("agents.selected-mcp-server-ids.\(organizationID)") == #"["off"]"#)
        fixture.composer.text = "Hello"
        await fixture.composer.send()
        let expected = textBody("Hello").replacingOccurrences(of: #""mcp_server_ids":["\#(chatServerID)"]"#, with: #""mcp_server_ids":["off"]"#)
        #expect(fixture.server.calls == [.send(expected)])
    }

    /// Observes the page's workspace list as the conversation view does
    /// and waits for it to load.
    private func observeWorkspaces(_ fixture: ComposerFixture) async throws {
        let composer = fixture.composer
        Task { await composer.observeWorkspaceOptions() }
        try await fixture.until { composer.workspaceOptions != nil }
    }

    @Test("A workspace whose template is unavailable is not offered")
    func templateUnavailable() async throws {
        var list = try ComposerFixture.capturedWorkspaces()
        let index = try #require(list.workspaces.firstIndex { $0.id == otherWorkspaceID })
        list.workspaces[index].templateLoaded = false
        let fixture = try ComposerFixture(workspaces: { [list] in list })
        try await fixture.start()
        defer { fixture.stop() }
        try await observeWorkspaces(fixture)
        #expect(fixture.composer.workspaceOptions?.contains { $0.id == otherWorkspaceID } == false)
    }

    @Test("The linked workspace is not offered once the list says its template is unavailable")
    func linkedTemplateUnavailable() async throws {
        var list = try ComposerFixture.capturedWorkspaces()
        let index = try #require(list.workspaces.firstIndex { $0.id == boundWorkspaceID })
        let bound = list.workspaces[index]
        list.workspaces[index].templateLoaded = false
        let fixture = try ComposerFixture(workspaces: { [list] in list })
        try await fixture.start()
        defer { fixture.stop() }
        fixture.conversation.buildLogs.watchedWorkspace = { bound }
        try await observeWorkspaces(fixture)
        #expect(fixture.composer.workspaceOptions?.contains { $0.id == boundWorkspaceID } == false)
    }

    @Test("Picking another workspace binds it at once and patches the chat")
    func attachWorkspace() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        try await observeWorkspaces(fixture)
        let workspace = try #require(fixture.composer.workspaceOptions?.first { $0.id == otherWorkspaceID })
        await fixture.composer.toggleWorkspace(workspace)
        #expect(fixture.composer.attachedWorkspaceID == otherWorkspaceID)
        #expect(fixture.server.calls == [.updateChat(#"{"workspace_id":"\#(otherWorkspaceID)"}"#)])
    }

    @Test("Picking the bound workspace again detaches it with the nil UUID")
    func detachWorkspace() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        try await observeWorkspaces(fixture)
        let workspace = try #require(fixture.composer.workspaceOptions?.first { $0.id == boundWorkspaceID })
        await fixture.composer.toggleWorkspace(workspace)
        #expect(fixture.composer.attachedWorkspaceID == nil)
        #expect(fixture.server.calls == [.updateChat(#"{"workspace_id":"00000000-0000-0000-0000-000000000000"}"#)])
    }

    @Test("Detach workspace from the subtitle menu unbinds it with the nil UUID")
    func detachFromMenu() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.detachWorkspace()
        #expect(fixture.composer.attachedWorkspaceID == nil)
        #expect(fixture.server.calls == [.updateChat(#"{"workspace_id":"00000000-0000-0000-0000-000000000000"}"#)])
    }

    @Test("A failed change restores the bound workspace and shows the web's toast")
    func workspaceFailure() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("updateChat", with: APIError.http(status: 500, response: nil, body: nil))
        try await observeWorkspaces(fixture)
        let workspace = try #require(fixture.composer.workspaceOptions?.first { $0.id == otherWorkspaceID })
        await fixture.composer.toggleWorkspace(workspace)
        #expect(fixture.composer.attachedWorkspaceID == boundWorkspaceID)
        #expect(fixture.composer.notice?.text == "Failed to update workspace.")
        #expect(fixture.composer.notice?.style == .error)
    }

    @Test("A workspace in another organization is disabled unless it is the bound one")
    func crossOrganization() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        try await observeWorkspaces(fixture)
        var bound = try #require(fixture.composer.workspaceOptions?.first { $0.id == boundWorkspaceID })
        var other = try #require(fixture.composer.workspaceOptions?.first { $0.id == otherWorkspaceID })
        bound.organizationID = "elsewhere"
        other.organizationID = "elsewhere"
        #expect(fixture.composer.isWorkspaceSelectable(bound))
        #expect(!fixture.composer.isWorkspaceSelectable(other))
        await fixture.composer.toggleWorkspace(other)
        #expect(fixture.server.calls.isEmpty)
    }

    @Test("The list loads with the page; until it does, the row is disabled and the sheet shows no list")
    func workspacesLoadWithPage() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let captured = try ComposerFixture.capturedWorkspaces()
        let fixture = try ComposerFixture(workspaces: {
            for await _ in gate { break }
            return captured
        })
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let observe = Task { await composer.observeWorkspaceOptions() }
        defer { observe.cancel() }
        try await fixture.until { composer.isWorkspaceOptionsLoading }
        #expect(composer.workspaceOptions == nil)
        #expect(composer.workspaceOptionsError == nil)
        open.yield()
        try await fixture.until { composer.workspaceOptions != nil }
        #expect(!composer.isWorkspaceOptionsLoading)
        #expect(composer.workspaceOptions?.map(\.id) == captured.workspaces.map(\.id))
    }

    @Test("A failed load shows the error, and Retry refetches the page's list into the cache")
    func workspacesRetry() async throws {
        let attempts = Attempts()
        let captured = try ComposerFixture.capturedWorkspaces()
        let fixture = try ComposerFixture(workspaces: {
            if await attempts.next() == 1 { throw URLError(.notConnectedToInternet) }
            return captured
        })
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let observe = Task { await composer.observeWorkspaceOptions() }
        defer { observe.cancel() }
        try await fixture.until { composer.workspaceOptionsError != nil }
        #expect(composer.workspaceOptions == nil)
        #expect(!composer.isWorkspaceOptionsLoading)
        await composer.retryWorkspaceOptions()
        #expect(composer.workspaceOptionsError == nil)
        #expect(composer.workspaceOptions?.count == captured.workspaces.count)
        #expect(fixture.cache.data(.workspacesAll(q: "owner:me"), as: WorkspacesResponse.self) == captured)
    }

    @Test("The linked workspace joins the list only when the user owns it and the chat is bound to it")
    func linkedWorkspaceMerge() async throws {
        var captured = try ComposerFixture.capturedWorkspaces()
        let bound = try #require(captured.workspaces.first { $0.id == boundWorkspaceID })
        captured.workspaces.removeAll { $0.id == boundWorkspaceID }
        let list = captured
        let fixture = try ComposerFixture(workspaces: { list })
        try await fixture.start()
        defer { fixture.stop() }
        try await observeWorkspaces(fixture)
        let composer = fixture.composer
        #expect(composer.workspaceOptions?.contains { $0.id == boundWorkspaceID } == false)

        let buildLogs = fixture.conversation.buildLogs
        buildLogs.watchedWorkspace = { bound }
        #expect(composer.workspaceOptions?.first?.id == boundWorkspaceID)
        #expect(composer.workspaceOptions?.count == list.workspaces.count + 1)

        var shared = bound
        shared.ownerID = "someone-else"
        buildLogs.watchedWorkspace = { [shared] in shared }
        #expect(composer.workspaceOptions?.map(\.id) == list.workspaces.map(\.id))

        var stale = bound
        stale.id = otherWorkspaceID
        stale.name = "renamed"
        buildLogs.watchedWorkspace = { [stale] in stale }
        #expect(composer.workspaceOptions?.first { $0.id == otherWorkspaceID }?.name != "renamed")
    }

    @Test("getWorkspaceOptionsWithLinkedWorkspace: added first when missing, replaced in place, skipped when not owned")
    func mergeFunction() throws {
        let captured = try ComposerFixture.capturedWorkspaces().workspaces
        let existing = captured[0]
        var linked = captured[1]
        #expect(workspaceOptionsWithLinkedWorkspace([existing], linked: linked, ownerID: ownerID) == [linked, existing])
        var shared = linked
        shared.ownerID = "another-user"
        #expect(workspaceOptionsWithLinkedWorkspace([existing], linked: shared, ownerID: ownerID) == [existing])
        #expect(workspaceOptionsWithLinkedWorkspace([existing], linked: nil, ownerID: ownerID) == [existing])
        linked.name = "fresher"
        #expect(workspaceOptionsWithLinkedWorkspace([existing, captured[1]], linked: linked, ownerID: ownerID) == [existing, linked])
    }

    @Test("A viewer who does not own the chat, or an archived chat, cannot change the workspace")
    func workspaceNotAvailable() async throws {
        let viewer = try ComposerFixture(chat: ["owner_id": "someone-else"])
        try await viewer.start()
        defer { viewer.stop() }
        #expect(!viewer.composer.canAttachWorkspace)
        let archived = try ComposerFixture(chat: ["archived": true])
        try await archived.start()
        defer { archived.stop() }
        #expect(!archived.composer.canAttachWorkspace)
    }
}

private actor Attempts {
    private var count = 0
    func next() -> Int {
        count += 1
        return count
    }
}
