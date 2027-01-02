import CoderModels
import Foundation
import Observation
import QueryCache
import SkillsKit

/// One row of the "Agents · synced with your deployment" group.
public enum AgentSettingsSection: Hashable, Sendable, CaseIterable {
    case general, agents, skills, mcpConnections, compaction, secrets
}

/// The rows of screen 17's Agents group and their gating (docs/06 section
/// 9 table). The sections themselves live in their own models.
@MainActor
@Observable
public final class AgentSettingsModel {
    public let cache: QueryCache
    public let deploymentURL: URL
    @ObservationIgnored let service: AgentSettingsService
    @ObservationIgnored let drafts = SettingsDrafts()
    public private(set) var permissions: AgentSettingsPermissions?
    @ObservationIgnored private var isStarted = false
    /// O4: the personal skill count, nil while loading or after a failure.
    public private(set) var personalSkillCount: Int?
    private var mcpMemberOrganizationIDs: [String]?

    @ObservationIgnored private let queries: QueryObservations

    public init(cache: QueryCache, service: AgentSettingsService, deploymentURL: URL) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
        self.deploymentURL = deploymentURL
    }

    /// Personal skills for the settings list. Edits refresh the composer's
    /// cached list (`queries/userSkills.ts:22-62`).
    public var personalSkills: SkillsScope {
        let cache = cache
        return service.personalSkills.refreshing(create: .success, update: .settled, remove: .success) {
            cache.invalidate(.key(.userSkills))
        }
    }

    public func start() {
        queries.observe(QueryDefinition(key: .organizations, fetch: service.organizations))
        queries.observe(QueryDefinition(key: .userChatProviderConfigs, fetch: service.providerKeys))
        if !isStarted {
            isStarted = true
            let check = service.permissions
            Task { permissions = try? await check() }
            let members = service.memberOrganizationIDs
            Task {
                mcpMemberOrganizationIDs = (try? await members()) ?? []
                observeRowValues()
            }
        }
        observeOverrides()
        observeRowValues()
        let listSkills = service.personalSkills.list
        Task { personalSkillCount = (try? await listSkills())?.count }
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    public var organizations: [Organization]? { cache.data(.organizations, as: [Organization].self) }

    /// The personal overrides flag is deployment wide but read through the
    /// default organization, else the first (`AgentsPageLayout.tsx:165-169`).
    var overridesOrganizationID: String? {
        guard let organizations else { return nil }
        return Self.defaultOrganizationID(organizations)
    }

    private func observeOverrides() {
        guard let organizationID = overridesOrganizationID else { return }
        let fetch = service.personalOverrides
        queries.observe(QueryDefinition(key: .userChatPersonalModelOverrides(organizationID: organizationID)) {
            try await fetch(organizationID)
        })
    }

    // MARK: Row values (O4)

    /// The MCP section's organization: the default among the user's
    /// memberships, else the first (`MCPConnectionsModel.selectedOrganization`).
    private var mcpOrganizationID: String? {
        guard let ids = mcpMemberOrganizationIDs, let organizations else { return nil }
        let members = organizations.filter { ids.contains($0.id) }
        return (members.first(where: \.isDefault) ?? members.first)?.id
    }

    /// The same queries the Agents and MCP sections observe, so the values
    /// match what those screens show.
    private func observeRowValues() {
        if let id = overridesOrganizationID {
            let fetch = service.chatModels
            queries.observe(QueryDefinition(key: .organizationChatModels(organizationID: id)) { try await fetch(id) })
        }
        if let id = mcpOrganizationID {
            let fetch = service.mcpServers
            queries.observe(QueryDefinition(key: .mcpServerConfigs(organizationID: id)) { try await fetch(id) })
        }
    }

    /// The deployment's default model.
    public var defaultModelName: String? {
        guard let id = overridesOrganizationID,
              let catalog = cache.data(.organizationChatModels(organizationID: id), as: OrganizationChatModelsResponse.self),
              let model = catalog.models.first(where: { $0.isDefault && $0.enabled })
        else { return nil }
        return model.displayName.isEmpty ? model.model : model.displayName
    }

    /// OAuth2 servers signed in, out of the enabled OAuth2 servers.
    public var mcpSignIns: (connected: Int, total: Int)? {
        guard let id = mcpOrganizationID,
              let servers = cache.data(.mcpServerConfigs(organizationID: id), as: [MCPServerConfig].self)
        else { return nil }
        let oauth = servers.filter { $0.enabled && $0.authType == "oauth2" }
        guard !oauth.isEmpty else { return nil }
        return (oauth.filter(\.authConnected).count, oauth.count)
    }

    /// The trailing value of a section's row, nil while loading or failed.
    public func rowValue(_ section: AgentSettingsSection) -> String? {
        switch section {
        case .agents: defaultModelName
        case .skills: personalSkillCount.map { L10n.format("settings.row.skills", $0) }
        case .mcpConnections: mcpSignIns.map { L10n.format("settings.row.mcp", $0.connected, $0.total) }
        case .general, .compaction, .secrets: nil
        }
    }

    /// The rows in the web's order, without the ones this user does not get.
    public var sections: [AgentSettingsSection] {
        AgentSettingsSection.allCases.filter { section in
            switch section {
            case .agents:
                guard let organizationID = overridesOrganizationID else { return false }
                return cache.data(.userChatPersonalModelOverrides(organizationID: organizationID),
                                  as: UserChatPersonalModelOverridesResponse.self)?.enabled == true
            case .secrets:
                let keys = cache.data(.userChatProviderConfigs, as: [UserAIProviderKeyConfig].self) ?? []
                return permissions?.editDeploymentConfig == true || !keys.isEmpty
            default:
                return true
            }
        }
    }

    /// "Manage agents" opens the dashboard's admin page
    /// (`AgentsPageLayout.tsx:171`, `ChatsSidebar/settings/SettingsPanel.tsx:118-131`).
    public var manageAgentsURL: URL? {
        guard permissions?.canManageAgents == true else { return nil }
        return deploymentURL.appending(path: "ai/settings/coder-agents")
    }

    /// The user's default organization, else the first.
    static func defaultOrganizationID(_ organizations: [Organization]) -> String? {
        (organizations.first(where: \.isDefault) ?? organizations.first)?.id
    }

    /// `displayName || name`.
    static func displayName(_ organization: Organization) -> String {
        organization.displayName.isEmpty ? organization.name : organization.displayName
    }

    /// `getOrganizationLabel`: the display name, with the name added when
    /// another organization shows the same display name
    /// (`OrganizationAutocomplete.tsx:46-61`).
    static func organizationLabel(_ organization: Organization, among organizations: [Organization]) -> String {
        let label = displayName(organization)
        let collides = organizations.contains { $0.id != organization.id && displayName($0) == label }
        return collides && organization.name != label ? "\(label) (\(organization.name))" : label
    }
}

/// What is typed in Settings and not saved when another page takes its place, such as by a number key.
/// In memory, as long as the account is signed in.
@MainActor
@Observable
public final class SettingsDrafts {
    @ObservationIgnored var instructions: PersonalInstructionsModel?
    var thresholds: [String: String] = [:]

    public init() {}
}
