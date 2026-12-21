import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// One agent's "Open ports" popover (`PortForwardButton.tsx`) as a sheet:
/// the listening ports with the workspace's protocol, a port field that
/// filters them and connects to any port, and the shared ports with their
/// protocol, sharing level and Remove (DECISIONS P24).
@MainActor
@Observable
public final class PortsModel: Identifiable {
    /// `MIN_PORT` and `MAX_PORT` (`PortForwardButton.tsx:127-129`), the
    /// range coderd accepts.
    public static let portRange = 9...65535
    public static let shareLevels: [WorkspaceAgentPortShareLevel] = [.organization, .authenticated, .public]
    public static let protocols: [WorkspaceAgentPortShareProtocol] = [.http, .https]

    public nonisolated let id = UUID()
    public let workspace: Workspace
    public let agent: WorkspaceAgent
    public let host: PortForwardHost
    public let preferences: PortProtocolPreference

    /// The port field; it filters the listening ports by substring.
    public var query = ""
    public private(set) var listeningPorts: [WorkspaceAgentListeningPort]
    public private(set) var hasLoadedListeningPorts: Bool

    /// The "Share port" form.
    public var formPort = ""
    public var formProtocol: WorkspaceAgentPortShareProtocol = .http
    /// Nil until the user picks a level; the form shows the default level.
    public var formLevelChoice: WorkspaceAgentPortShareLevel?

    /// The port whose change is saving, the form's included.
    public private(set) var pendingPort: Int?
    public private(set) var mutationError: (any Error)?

    @ObservationIgnored private let service: PortsService
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var isObserving = false

    public init(
        workspace: Workspace,
        agent: WorkspaceAgent,
        host: PortForwardHost,
        listeningPorts: [WorkspaceAgentListeningPort]? = nil,
        service: PortsService,
        cache: QueryCache,
        preferences: PortProtocolPreference = .shared,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.workspace = workspace
        self.agent = agent
        self.host = host
        self.listeningPorts = listeningPorts ?? []
        hasLoadedListeningPorts = listeningPorts != nil
        self.service = service
        self.cache = cache
        self.preferences = preferences
        self.sleep = sleep
    }

    isolated deinit { stop() }

    /// `canShowPortForwarding` (`usePortsData.ts:17-24`): a wildcard host
    /// and the agent's `port_forwarding_helper` display app.
    public static func isAvailable(agent: WorkspaceAgent, host: PortForwardHost?) -> Bool {
        guard let host, !host.wildcardHostname.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return agent.displayApps.contains(.portForwardingHelper)
    }

    private var sharesKey: QueryKey { .workspacePortShares(workspaceID: workspace.id) }
    private var templateKey: QueryKey { .template(templateID: workspace.templateID) }
    private var permissionsKey: QueryKey { .workspacePermissions(workspaceID: workspace.id) }

    // MARK: Loading

    /// The shared ports, the template, the permissions and the entitlements
    /// through the cache, and the listening ports every 5 s
    /// (`usePortsData.ts:43-60`).
    public func start() {
        guard !isObserving else { return }
        isObserving = true
        let service = service
        let workspace = workspace
        cache.observe(QueryDefinition(key: sharesKey) { try await service.portShares(workspace.id) })
        cache.observe(QueryDefinition(key: templateKey) { try await service.template(workspace.templateID) })
        // `staleTime: Infinity` (`queries/workspaces.ts:586`), as the detail screen observes it.
        cache.observe(QueryDefinition(key: permissionsKey, options: QueryOptions(staleTime: .seconds(Int64.max / 2))) {
            try await service.permissions(workspace)
        })
        cache.observe(QueryDefinition(key: .entitlements) { try await service.entitlements() })
        pollTask = Task { [weak self] in await self?.pollListeningPorts() }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        guard isObserving else { return }
        isObserving = false
        cache.release(sharesKey)
        cache.release(templateKey)
        cache.release(permissionsKey)
        cache.release(.entitlements)
    }

    private func pollListeningPorts() async {
        let agentID = agent.id
        while !Task.isCancelled {
            if let response = try? await service.listeningPorts(agentID) {
                listeningPorts = response.ports
                hasLoadedListeningPorts = true
            }
            do { try await sleep(.seconds(5)) } catch { return }
        }
    }

    public func retryShares() async {
        await cache.refetch(sharesKey)
    }

    /// The agent's shared ports (`usePortsData.ts:54-59`).
    public var sharedPorts: [WorkspaceAgentPortShare]? {
        cache.data(sharesKey, as: WorkspaceAgentPortShares.self)?.shares.filter { $0.agentName == agent.name }
    }

    public var sharesState: QueryState { cache.state(sharesKey) }

    // MARK: Listening ports

    public var listeningProtocol: WorkspaceAgentPortShareProtocol {
        preferences.value(workspaceID: workspace.id)
    }

    public func setListeningProtocol(_ value: WorkspaceAgentPortShareProtocol) {
        preferences.set(value, workspaceID: workspace.id)
    }

    /// The field's value as the web keeps it, trimmed (`PortForwardButton.tsx:384`).
    public var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// `parsePort` (`PortForwardButton.tsx:131-139`): `Number()` then an
    /// integer from 9 to 65535, so trailing text such as "8080abc" fails.
    public static func parsePort(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(trimmed), value.rounded() == value,
              Double(portRange.lowerBound) <= value, value <= Double(portRange.upperBound) else { return nil }
        return Int(value)
    }

    public var typedPort: Int? { Self.parsePort(trimmedQuery) }

    /// Listening ports that are not shared (`PortForwardButton.tsx:266-268`).
    public var unsharedPorts: [WorkspaceAgentListeningPort] {
        let shared = Set((sharedPorts ?? []).map(\.port))
        return listeningPorts.filter { !shared.contains($0.port) }
    }

    public var filteredPorts: [WorkspaceAgentListeningPort] {
        let query = trimmedQuery
        return unsharedPorts.filter { query.isEmpty || String($0.port).contains(query) }
    }

    /// `emptyListMessage` (`PortForwardButton.tsx:293-301`), once the
    /// listening ports loaded.
    public var emptyMessage: String? {
        guard hasLoadedListeningPorts else { return nil }
        if unsharedPorts.isEmpty { return L10n.string("ports.empty") }
        guard filteredPorts.isEmpty else { return nil }
        return typedPort == nil
            ? Self.portRangeMessage(query: trimmedQuery)
            : L10n.format("ports.noMatch.connect", trimmedQuery)
    }

    /// The bounds go in as strings: `String(format:locale:)` groups an
    /// integer argument, so German would read "65.535".
    public static func portRangeMessage(query: String? = nil, locale: Locale = .current) -> String {
        let bounds = [String(portRange.lowerBound), String(portRange.upperBound)]
        guard let query else { return L10n.format("ports.form.invalid", locale: locale, bounds[0], bounds[1]) }
        return L10n.format("ports.noMatch.invalid", locale: locale, query, bounds[0], bounds[1])
    }

    public func listeningURL(_ port: Int) -> URL? {
        host.url(port: port, https: listeningProtocol == .https)
    }

    public func url(_ share: WorkspaceAgentPortShare) -> URL? {
        host.url(port: share.port, https: share.shareProtocol == .https)
    }

    /// "Connect" opens the typed port with the listening protocol.
    public var connectURL: URL? { typedPort.flatMap(listeningURL) }

    // MARK: Sharing rules (`PortForwardButton.tsx:278-291`)

    public var template: Template? { cache.data(templateKey, as: Template.self) }

    /// A deployment without the field shares as an unrestricted template.
    private var maxLevel: WorkspaceAgentPortShareLevel { template?.maxPortShareLevel ?? .public }

    /// `entitlements.features.control_shared_ports.enabled`
    /// (`PortForwardButton.tsx:112-114`).
    public var controlsSharedPorts: Bool {
        cache.data(.entitlements, as: Entitlements.self)?.features[FeatureName.controlSharedPorts.rawValue]?.enabled == true
    }

    public var canSharePorts: Bool { !(controlsSharedPorts && maxLevel == .owner) }
    public var canSharePublic: Bool { canSharePorts && maxLevel == .public }
    public var canShareAuthenticated: Bool { canSharePorts && (maxLevel == .authenticated || canSharePublic) }

    public var defaultShareLevel: WorkspaceAgentPortShareLevel {
        maxLevel == .organization ? .organization : .authenticated
    }

    public func isAllowed(_ level: WorkspaceAgentPortShareLevel) -> Bool {
        switch level {
        case .organization: canSharePorts
        case .authenticated: canShareAuthenticated
        case .public: canSharePublic
        case .owner, .unknown: false
        }
    }

    /// The disabled levels' tooltips (`PortForwardButton.tsx:186-201`) as
    /// a note under the menus, since a menu item has no tooltip.
    public var levelLimitNote: String? {
        guard canSharePorts else { return nil }
        if !canShareAuthenticated { return L10n.string("ports.limit.organization") }
        if !canSharePublic { return L10n.string("ports.limit.public") }
        return nil
    }

    /// The server checks `ActionUpdate` on the workspace (`dbauthz.go:2874`).
    public var canUpdate: Bool {
        cache.data(permissionsKey, as: AuthorizationResponse.self)?[AuthorizationRequest.WorkspacePermission.updateWorkspace] == true
    }

    /// The shared section shows once the template loaded, read-only
    /// without the update permission.
    public var showsShareControls: Bool { canUpdate && template != nil && canSharePorts }

    // MARK: Changes

    public var isChangePending: Bool { pendingPort != nil }

    public var formLevel: WorkspaceAgentPortShareLevel { formLevelChoice ?? defaultShareLevel }
    public var formPortValue: Int? { Self.parsePort(formPort) }
    public var formPortError: String? {
        formPort.isEmpty || formPortValue != nil ? nil : Self.portRangeMessage()
    }
    public var canSubmitForm: Bool {
        showsShareControls && !isChangePending && formPortValue != nil && isAllowed(formLevel)
    }

    /// The listening row's Share: the listening protocol and the default level.
    public func share(_ port: WorkspaceAgentListeningPort) async {
        await upsert(port: port.port, level: defaultShareLevel, protocol: listeningProtocol)
    }

    public func setProtocol(_ value: WorkspaceAgentPortShareProtocol, for share: WorkspaceAgentPortShare) async {
        guard value != share.shareProtocol else { return }
        await upsert(port: share.port, level: share.shareLevel, protocol: value)
    }

    public func setLevel(_ value: WorkspaceAgentPortShareLevel, for share: WorkspaceAgentPortShare) async {
        guard value != share.shareLevel, isAllowed(value) else { return }
        await upsert(port: share.port, level: value, protocol: share.shareProtocol)
    }

    public func remove(_ share: WorkspaceAgentPortShare) async {
        let workspaceID = workspace.id
        let request = DeleteWorkspaceAgentPortShareRequest(agentName: agent.name, port: share.port)
        let service = service
        await change(port: share.port) { try await service.deleteShare(workspaceID, request) }
    }

    /// "Share port". The form keeps its values when the change fails, so
    /// the message shows over what was sent.
    @discardableResult
    public func submitForm() async -> Bool {
        guard canSubmitForm, let port = formPortValue else { return false }
        guard await upsert(port: port, level: formLevel, protocol: formProtocol) else { return false }
        formPort = ""
        formProtocol = .http
        formLevelChoice = nil
        return true
    }

    @discardableResult
    private func upsert(port: Int, level: WorkspaceAgentPortShareLevel, protocol value: WorkspaceAgentPortShareProtocol) async -> Bool {
        let workspaceID = workspace.id
        let request = UpsertWorkspaceAgentPortShareRequest(agentName: agent.name, port: port, shareLevel: level, shareProtocol: value)
        let service = service
        return await change(port: port) { try await service.upsertShare(workspaceID, request) }
    }

    /// One change at a time. A success refetches the shares, which the
    /// pill reads too; a failure shows the server's message above the lists.
    @discardableResult
    private func change(port: Int, _ send: @Sendable () async throws -> Void) async -> Bool {
        guard showsShareControls, !isChangePending else { return false }
        pendingPort = port
        mutationError = nil
        defer { pendingPort = nil }
        do {
            try await send()
        } catch {
            mutationError = error
            return false
        }
        await cache.refetch(sharesKey)
        return true
    }

    public var mutationErrorText: (title: String, detail: String?)? {
        guard let mutationError else { return nil }
        return (errorMessage(mutationError, fallback: L10n.string("ports.error.fallback")), errorDetail(mutationError))
    }

    // MARK: Labels

    public static func levelLabel(_ level: WorkspaceAgentPortShareLevel) -> String {
        switch level {
        case .organization: L10n.string("ports.level.organization")
        case .authenticated: L10n.string("ports.level.authenticated")
        case .public: L10n.string("ports.level.public")
        case .owner: L10n.string("ports.level.owner")
        case .unknown(let raw): raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }

    /// `LockOpenIcon`, `BuildingIcon` and `LockIcon` (`PortForwardButton.tsx:494-500`).
    public static func levelImage(_ level: WorkspaceAgentPortShareLevel) -> String {
        switch level {
        case .public: "lock.open"
        case .organization: "building.2"
        default: "lock"
        }
    }

    public static func protocolLabel(_ value: WorkspaceAgentPortShareProtocol) -> String {
        value == .https ? "HTTPS" : value == .http ? "HTTP" : value.rawValue.uppercased()
    }
}
