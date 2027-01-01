import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import SettingsFeature

@MainActor
@Suite("MCP connections (docs/06 section 9.4)")
struct MCPConnectionsTests {
    func server(_ id: String, auth: String = "oauth2", connected: Bool = false, enabled: Bool = true) throws -> MCPServerConfig {
        try decodeJSON(MCPServerConfig.self, [
            "id": id, "organization_id": "a", "display_name": id.capitalized, "slug": id, "description": "",
            "icon_url": "", "transport": "streamable_http", "url": "https://mcp.example.com", "auth_type": auth,
            "availability": "default_off", "enabled": enabled, "model_intent": false, "allow_in_plan_mode": false,
            "auth_connected": connected, "created_at": "2026-06-15T11:00:00Z", "updated_at": "2026-06-15T11:00:00Z",
        ])
    }

    final class Servers: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [MCPServerConfig]
        init(_ value: [MCPServerConfig]) { self.value = value }
        var current: [MCPServerConfig] {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    func makeModel(
        servers: Servers,
        configure: (inout AgentSettingsService) -> Void = { _ in }
    ) async throws -> MCPConnectionsModel {
        let organizations = try [organization("a", name: "Alpha", isDefault: true)]
        let cache = QueryCache(sleep: { _ in })
        cache.observe(QueryDefinition(key: .organizations) { organizations })
        let model = MCPConnectionsModel(cache: cache, service: makeService {
            $0.memberOrganizationIDs = { ["a"] }
            $0.mcpServers = { _ in servers.current }
            configure(&$0)
        })
        await until { cache.data(.organizations, as: [Organization].self) != nil }
        model.start()
        await until { !model.isLoading }
        return model
    }

    @Test("Added lists connected OAuth2 servers then no-auth ones; Available lists the rest")
    func grouping() async throws {
        let servers = Servers(try [
            server("linear"), server("docs", auth: "none"), server("github", connected: true),
            server("off", enabled: false),
        ])
        let model = try await makeModel(servers: servers)
        #expect(model.addedServers.map(\.id) == ["github", "docs"])
        #expect(model.availableServers.map(\.id) == ["linear"])
        #expect(model.addedBadge == "2 of 3")
        #expect(model.emptyMessage == "Connect a server below to add it to chat")
    }

    @Test("An organization without enabled servers says so")
    func empty() async throws {
        let model = try await makeModel(servers: Servers([]))
        #expect(model.addedBadge == nil)
        #expect(model.emptyMessage == "No MCP servers in Alpha")
    }

    private func session(_ server: MCPServerConfig, send: @escaping @Sendable (String) async throws -> Void = { _ in }) throws -> MCPConnectSession {
        let url = "https://provider.test/authorize?redirect_uri=https%3A%2F%2Fcoder.example.com%2Fcallback&state=s"
        return try #require(MCPConnectSession(server: server, url: URL(string: url)!, send: send))
    }

    @Test("The callback goes to the deployment once, and the server then shows as connected")
    func connect() async throws {
        let servers = Servers(try [server("linear")]), log = CallLog()
        let linear = try server("linear"), session = try session(linear) { log.append($0) }
        let model = try await makeModel(servers: servers) { $0.mcpConnectSession = { _, _ in session } }
        await model.connect(linear)
        #expect(model.connectSession?.server.id == "linear")
        #expect(model.connectingServerID == "linear")

        servers.current = try [server("linear", connected: true)]
        for _ in 0..<2 { model.connectReached(URL(string: "https://coder.example.com/callback?code=c&state=s")!) }
        #expect(model.connectSession == nil)
        await model.connectFinished()
        #expect(log.calls == ["code=c&state=s"])
        #expect(model.connectingServerID == nil)
        #expect(model.addedServers.map(\.id) == ["linear"])
        #expect(model.toast?.text == "Connected Linear.")
    }

    @Test("A cancelled sign-in refetches without a toast")
    func cancelledConnect() async throws {
        let session = try session(server("linear")) { _ in Issue.record("no answer to send") }
        let model = try await makeModel(servers: Servers(try [server("linear")])) { $0.mcpConnectSession = { _, _ in session } }
        await model.connect(try server("linear"))
        await model.connectFinished()
        #expect(model.toast == nil)
        #expect(model.availableServers.map(\.id) == ["linear"])
    }

    @Test("An answer with another state is not sent, and a long error is cut", arguments: ["state=x", "", "state=s"])
    func failedConnect(query: String) async throws {
        let log = CallLog()
        let session = try session(server("linear")) {
            log.append($0)
            throw APIError.http(status: 400, response: APIErrorResponse(message: "Denied", detail: String(repeating: "a", count: 5000)), body: nil)
        }
        let model = try await makeModel(servers: Servers(try [server("linear")])) { $0.mcpConnectSession = { _, _ in session } }
        await model.connect(try server("linear"))
        model.connectReached(URL(string: "https://coder.example.com/callback?error=access_denied&\(query)")!)
        await model.connectFinished()
        #expect(model.toast?.style == .error && model.connectingServerID == nil)
        if query == "state=s" {
            #expect(log.calls == ["error=access_denied&state=s"])
            #expect(model.toast?.text == "Denied" && model.toast?.description?.count == 301)
        } else {
            #expect(log.calls.isEmpty)
        }
    }

    @Test("Disconnect warns with the revocation error when the token could not be revoked")
    func disconnect() async throws {
        let log = CallLog()
        let model = try await makeModel(servers: Servers(try [server("github", connected: true)])) {
            $0.disconnectMCPServer = { id in
                log.append(id)
                return MCPServerOAuth2DisconnectResponse(tokenRevoked: false, tokenRevocationError: "provider said no")
            }
        }
        // The alert clears its target as it dismisses, before the task runs.
        let target = try server("github", connected: true)
        model.disconnectTarget = target
        model.disconnectTarget = nil
        await model.confirmDisconnect(target)
        #expect(log.calls == ["github"])
        #expect(model.toast?.style == .warning)
        #expect(model.toast?.text == "Disconnected Github.")
        #expect(model.toast?.description == "provider said no")
    }

    @Test("A failed disconnect shows the fallback error")
    func disconnectFails() async throws {
        let model = try await makeModel(servers: Servers(try [server("github", connected: true)]))
        await model.confirmDisconnect(try server("github", connected: true))
        #expect(model.toast?.style == .error)
        #expect(model.toast?.text == "Failed to disconnect Github.")
    }
}
