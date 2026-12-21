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

    @Test("Connect opens the session, and closing it refetches and toasts once the server is connected")
    func connect() async throws {
        let servers = Servers(try [server("linear")])
        let linear = try server("linear")
        let cookie = try #require(HTTPCookie(properties: [.name: "coder_session_token", .value: "x", .domain: "coder.example.com", .path: "/"]))
        let model = try await makeModel(servers: servers) {
            $0.mcpConnectSession = { _, server in
                MCPConnectSession(server: server, url: URL(string: "https://coder.example.com/connect")!, cookie: cookie)
            }
        }
        await model.connect(linear)
        #expect(model.connectSession?.server.id == "linear")
        #expect(model.connectingServerID == "linear")

        servers.current = try [server("linear", connected: true)]
        await model.connectFinished()
        #expect(model.connectSession == nil)
        #expect(model.connectingServerID == nil)
        #expect(model.addedServers.map(\.id) == ["linear"])
        #expect(model.toast?.text == "Connected Linear.")
    }

    @Test("A cancelled sign-in refetches without a toast")
    func cancelledConnect() async throws {
        let cookie = try #require(HTTPCookie(properties: [.name: "t", .value: "x", .domain: "coder.example.com", .path: "/"]))
        let model = try await makeModel(servers: Servers(try [server("linear")])) {
            $0.mcpConnectSession = { _, server in
                MCPConnectSession(server: server, url: URL(string: "https://coder.example.com/connect")!, cookie: cookie)
            }
        }
        await model.connect(try server("linear"))
        await model.connectFinished()
        #expect(model.toast == nil)
        #expect(model.availableServers.map(\.id) == ["linear"])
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

    @Test("The sign-in closes on the callback under either API prefix and on any host")
    func callbackPath() throws {
        let session = MCPConnectSession(
            server: try server("10000063"),
            url: URL(string: "http://127.0.0.1:3000/api/v2/organizations/o/mcp-servers/10000063/oauth2/connect")!,
            cookie: HTTPCookie(properties: [.name: "coder_session_token", .value: "t", .domain: "127.0.0.1", .path: "/"])!
        )
        #expect(session.isCallback(URL(string: "http://localhost:3000/api/experimental/mcp/servers/10000063/oauth2/callback?code=c&state=s")))
        #expect(session.isCallback(URL(string: "https://coder.example.com/api/v2/mcp/servers/10000063/oauth2/callback")))
        #expect(!session.isCallback(URL(string: "http://127.0.0.1:3000/api/v2/mcp/servers/other/oauth2/callback")))
        #expect(!session.isCallback(URL(string: "http://127.0.0.1:3000/oauth2/authorize")))
        #expect(!session.isCallback(nil))
    }

    @Test("A failed disconnect shows the fallback error")
    func disconnectFails() async throws {
        let model = try await makeModel(servers: Servers(try [server("github", connected: true)]))
        await model.confirmDisconnect(try server("github", connected: true))
        #expect(model.toast?.style == .error)
        #expect(model.toast?.text == "Failed to disconnect Github.")
    }
}
