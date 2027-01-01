import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

extension QueryFilter {
    /// Every organization's MCP server list (`invalidateMCPServerConfigQueries`).
    static let mcpServerConfigs = QueryFilter { if case .mcpServerConfigs = $0 { true } else { false } }
}

/// "MCP connections" (docs/06 section 9.4,
/// `AgentSettingsMCPConnectionsPage(View).tsx`).
@MainActor
@Observable
public final class MCPConnectionsModel {
    public let cache: QueryCache
    @ObservationIgnored let service: AgentSettingsService
    public var toast: CoderToast?
    /// Not persisted; the default organization, else the first.
    public private(set) var selectedOrganizationID: String?
    public private(set) var memberOrganizationIDs: [String]?
    /// Set while a sign-in runs; every Connect button is disabled meanwhile.
    public private(set) var connectingServer: MCPServerConfig?
    public var connectingServerID: String? { connectingServer?.id }
    /// The open sign-in web view.
    public var connectSession: MCPConnectSession?
    @ObservationIgnored private var reachedCallback: (session: MCPConnectSession, url: URL)?
    public var disconnectTarget: MCPServerConfig?
    public private(set) var isDisconnecting = false

    @ObservationIgnored private let queries: QueryObservations

    public init(cache: QueryCache, service: AgentSettingsService) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
    }

    public func start() {
        if memberOrganizationIDs == nil {
            let fetch = service.memberOrganizationIDs
            Task {
                memberOrganizationIDs = (try? await fetch()) ?? []
                observeServers()
            }
        }
        observeServers()
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    private func observeServers() {
        guard let id = selectedOrganization?.id else { return }
        let fetch = service.mcpServers
        queries.observe(QueryDefinition(key: .mcpServerConfigs(organizationID: id)) { try await fetch(id) })
    }

    // MARK: Organizations

    public var organizations: [Organization] {
        guard let ids = memberOrganizationIDs else { return [] }
        return (cache.data(.organizations, as: [Organization].self) ?? []).filter { ids.contains($0.id) }
    }

    public var selectedOrganization: Organization? {
        organizations.first { $0.id == selectedOrganizationID }
            ?? organizations.first(where: \.isDefault)
            ?? organizations.first
    }

    public func label(_ organization: Organization) -> String {
        AgentSettingsModel.organizationLabel(organization, among: organizations)
    }

    public func selectOrganization(_ id: String) {
        selectedOrganizationID = id
        observeServers()
    }

    /// `display_name || name`, or "your organization".
    public var organizationName: String {
        selectedOrganization.map(AgentSettingsModel.displayName) ?? L10n.string("mcp.yourOrganization")
    }

    // MARK: Servers

    private var serversKey: QueryKey? { selectedOrganization.map { .mcpServerConfigs(organizationID: $0.id) } }

    public var servers: [MCPServerConfig]? { serversKey.flatMap { cache.data($0, as: [MCPServerConfig].self) } }

    public var error: (any Error)? { serversKey.flatMap { cache.state($0).error } }

    public var isRetrying: Bool { serversKey.map { cache.state($0).isFetching } ?? false }

    /// No list and no error yet, once there is an organization.
    public var isLoading: Bool {
        guard memberOrganizationIDs != nil else { return true }
        guard selectedOrganization != nil else { return false }
        return servers == nil && error == nil
    }

    public var failedFirstLoad: Bool { error != nil && servers == nil }

    public func retry() {
        guard let key = serversKey else { return }
        cache.invalidate(.key(key))
    }

    public var enabledServers: [MCPServerConfig] { (servers ?? []).filter(\.enabled) }

    /// `needsSignIn` (`mcpMenuServers.ts:3-5`).
    static func needsSignIn(_ server: MCPServerConfig) -> Bool {
        server.authType == "oauth2" && !server.authConnected
    }

    /// Connected OAuth2 servers, then the ones that need no sign-in.
    public var addedServers: [MCPServerConfig] {
        enabledServers.filter { $0.authType == "oauth2" && $0.authConnected }
            + enabledServers.filter { $0.authType != "oauth2" }
    }

    public var availableServers: [MCPServerConfig] { enabledServers.filter(Self.needsSignIn) }

    /// The badge shows once loaded with at least one enabled server.
    public var addedBadge: String? {
        guard !isLoading, !enabledServers.isEmpty else { return nil }
        return L10n.format("mcp.added.badge", addedServers.count, enabledServers.count)
    }

    public var emptyMessage: String {
        guard selectedOrganization != nil else { return L10n.string("mcp.empty.noOrganization") }
        if enabledServers.isEmpty { return L10n.format("mcp.empty.noServers", organizationName) }
        return L10n.string("mcp.empty.connect")
    }

    // MARK: Connect

    public func connect(_ server: MCPServerConfig) async {
        guard connectingServer == nil, let organization = selectedOrganization else { return }
        connectingServer = server
        do {
            connectSession = try await service.mcpConnectSession(organization.id, server)
        } catch {
            connectingServer = nil
            toast = Self.connectFailure(error)
        }
    }

    private static func connectFailure(_ error: any Error) -> CoderToast {
        // Can be the provider's own words.
        func short(_ text: String) -> String { text.count > 300 ? text.prefix(300) + "…" : text }
        return CoderToast(
            style: .error, text: short(errorMessage(error, fallback: L10n.string("error.generic"))), description: errorDetail(error).map(short)
        )
    }

    /// The provider sent the browser back to the deployment. Closes the web view.
    func connectReached(_ callback: URL) {
        guard reachedCallback == nil, let session = connectSession else { return }
        reachedCallback = (session, callback)
        connectSession = nil
    }

    /// The web view closed, by the callback or by the user. A sign-in can
    /// finish after the picker moves on, so every organization's list
    /// refreshes; the refreshed server says whether it worked.
    public func connectFinished() async {
        guard let server = connectingServer else { return }
        connectSession = nil
        var failure: CoderToast?
        if let (session, url) = reachedCallback {
            reachedCallback = nil
            do { try await session.finish(url) } catch { failure = Self.connectFailure(error) }
        }
        cache.invalidate(.mcpServerConfigs)
        let key = QueryKey.mcpServerConfigs(organizationID: server.organizationID)
        await cache.refetch(key)
        connectingServer = nil
        let refreshed = cache.data(key, as: [MCPServerConfig].self)?.first { $0.id == server.id }
        if let failure {
            toast = failure
        } else if refreshed?.authConnected == true {
            toast = CoderToast(style: .success, text: L10n.format("mcp.connected", server.displayName))
        }
    }

    // MARK: Disconnect

    /// Takes the server from the alert's button: the alert clears
    /// `disconnectTarget` as it dismisses, before the button's task runs.
    public func confirmDisconnect(_ server: MCPServerConfig) async {
        isDisconnecting = true
        defer { isDisconnecting = false }
        let name = server.displayName
        do {
            let response = try await service.disconnectMCPServer(server.id)
            cache.invalidate(.mcpServerConfigs)
            if let revocationError = response.tokenRevocationError {
                toast = CoderToast(style: .warning, text: L10n.format("mcp.disconnected", name), description: revocationError)
            } else {
                toast = CoderToast(style: .success, text: L10n.format("mcp.disconnected", name))
            }
        } catch {
            toast = CoderToast(style: .error, text: errorMessage(error, fallback: L10n.format("mcp.disconnectFailed", name)))
        }
    }
}
