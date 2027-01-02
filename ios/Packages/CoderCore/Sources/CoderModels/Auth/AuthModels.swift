import Foundation

// Mirrors the auth, user, organization and RBAC wire types in
// reference/types/auth.ts (codersdk). Optional properties are fields marked
// `?` or `| null` in the TypeScript declarations.

/// `LoginType`. The literal `"none"` is `.none`; the empty string is
/// `.unspecified`.
public enum LoginType: WireEnum {
    case github
    case none
    case unspecified
    case oauth2ProviderApp
    case oidc
    case password
    case token
    case unknown(String)

    public static let knownCases: [LoginType] = [
        .github, .none, .unspecified, .oauth2ProviderApp, .oidc, .password, .token,
    ]

    public var rawValue: String {
        switch self {
        case .github: "github"
        case .none: "none"
        case .unspecified: ""
        case .oauth2ProviderApp: "oauth2_provider_app"
        case .oidc: "oidc"
        case .password: "password"
        case .token: "token"
        case .unknown(let value): value
        }
    }
}

/// `UserStatus`.
public enum UserStatus: WireEnum {
    case active
    case dormant
    case suspended
    case unknown(String)

    public static let knownCases: [UserStatus] = [.active, .dormant, .suspended]

    public var rawValue: String {
        switch self {
        case .active: "active"
        case .dormant: "dormant"
        case .suspended: "suspended"
        case .unknown(let value): value
        }
    }
}

/// `Experiment`.
public enum Experiment: WireEnum {
    case aiGatewayReverseProxy
    case aiGatewaySeatExclusion
    case agentLifecycleHooks
    case agentPlugins
    case chatAcpSubagents
    case chatAutomations
    case chatInlineMcpServers
    case chatProjectSharing
    case chatStageMetrics
    case chatVirtualDesktop
    case enableAIWorkspaceDebug
    case example
    case mcpServerHttp
    case noNatsPubsub
    case notifications
    case openPreview
    case workspaceBuildUpdates
    case workspaceCapableLicensing
    case workspaceUsage
    case unknown(String)

    public static let knownCases: [Experiment] = [
        .aiGatewayReverseProxy, .aiGatewaySeatExclusion, .agentLifecycleHooks, .agentPlugins,
        .chatAcpSubagents, .chatAutomations, .chatInlineMcpServers, .chatProjectSharing,
        .chatStageMetrics, .chatVirtualDesktop, .enableAIWorkspaceDebug, .example,
        .mcpServerHttp, .noNatsPubsub, .notifications, .openPreview, .workspaceBuildUpdates,
        .workspaceCapableLicensing, .workspaceUsage,
    ]

    public var rawValue: String {
        switch self {
        case .aiGatewayReverseProxy: "ai-gateway-reverse-proxy"
        case .aiGatewaySeatExclusion: "ai-gateway-seat-exclusion"
        case .agentLifecycleHooks: "agent-lifecycle-hooks"
        case .agentPlugins: "agent-plugins"
        case .chatAcpSubagents: "chat-acp-subagents"
        case .chatAutomations: "chat-automations"
        case .chatInlineMcpServers: "chat-inline-mcp-servers"
        case .chatProjectSharing: "chat-project-sharing"
        case .chatStageMetrics: "chat-stage-metrics"
        case .chatVirtualDesktop: "chat-virtual-desktop"
        case .enableAIWorkspaceDebug: "enable-ai-workspace-debug"
        case .example: "example"
        case .mcpServerHttp: "mcp-server-http"
        case .noNatsPubsub: "no_nats_pubsub"
        case .notifications: "notifications"
        case .openPreview: "open-preview"
        case .workspaceBuildUpdates: "workspace-build-updates"
        case .workspaceCapableLicensing: "workspace-capable-licensing"
        case .workspaceUsage: "workspace-usage"
        case .unknown(let value): value
        }
    }
}

/// `RBACAction`.
public enum RBACAction: WireEnum {
    case applicationConnect
    case assign
    case create
    case createAgent
    case delete
    case deleteAgent
    case read
    case readPersonal
    case readSecret
    case run
    case ssh
    case share
    case unassign
    case update
    case updateAgent
    case updatePersonal
    case use
    case viewInsights
    case start
    case stop
    case unknown(String)

    public static let knownCases: [RBACAction] = [
        .applicationConnect, .assign, .create, .createAgent, .delete, .deleteAgent, .read,
        .readPersonal, .readSecret, .run, .ssh, .share, .unassign, .update, .updateAgent,
        .updatePersonal, .use, .viewInsights, .start, .stop,
    ]

    public var rawValue: String {
        switch self {
        case .applicationConnect: "application_connect"
        case .assign: "assign"
        case .create: "create"
        case .createAgent: "create_agent"
        case .delete: "delete"
        case .deleteAgent: "delete_agent"
        case .read: "read"
        case .readPersonal: "read_personal"
        case .readSecret: "read_secret"
        case .run: "run"
        case .ssh: "ssh"
        case .share: "share"
        case .unassign: "unassign"
        case .update: "update"
        case .updateAgent: "update_agent"
        case .updatePersonal: "update_personal"
        case .use: "use"
        case .viewInsights: "view_insights"
        case .start: "start"
        case .stop: "stop"
        case .unknown(let value): value
        }
    }
}

/// `RBACResource`. The wildcard `"*"` maps to `.all`.
public enum RBACResource: WireEnum {
    case aiGatewayKey
    case aiProvider
    case aiModelPrice
    case aiSeat
    case aibridgeInterception
    case apiKey
    case assignOrgRole
    case assignRole
    case auditLog
    case boundaryLog
    case boundaryUsage
    case chat
    case chatAutomation
    case chatModelConfig
    case chatProject
    case chatProjectMemory
    case connectionLog
    case cryptoKey
    case debugInfo
    case deploymentConfig
    case deploymentStats
    case file
    case group
    case groupMember
    case idpsyncSettings
    case inboxNotification
    case license
    case mcpServerConfig
    case notificationMessage
    case notificationPreference
    case notificationTemplate
    case oauth2App
    case oauth2AppCodeToken
    case oauth2AppSecret
    case organization
    case organizationMember
    case organizationSkill
    case prebuiltWorkspace
    case provisionerDaemon
    case provisionerJobs
    case replicas
    case system
    case tailnetCoordinator
    case template
    case usageEvent
    case user
    case userSecret
    case userSkill
    case webpushSubscription
    case all
    case workspace
    case workspaceAgentDevcontainers
    case workspaceAgentResourceMonitor
    case workspaceBuildOrchestration
    case workspaceDormant
    case workspaceProxy
    case workspaceSecret
    case unknown(String)

    public static let knownCases: [RBACResource] = [
        .aiGatewayKey, .aiProvider, .aiModelPrice, .aiSeat, .aibridgeInterception, .apiKey,
        .assignOrgRole, .assignRole, .auditLog, .boundaryLog, .boundaryUsage, .chat, .chatAutomation,
        .chatModelConfig, .chatProject, .chatProjectMemory, .connectionLog, .cryptoKey,
        .debugInfo, .deploymentConfig, .deploymentStats, .file, .group, .groupMember,
        .idpsyncSettings, .inboxNotification, .license, .mcpServerConfig,
        .notificationMessage, .notificationPreference, .notificationTemplate, .oauth2App,
        .oauth2AppCodeToken, .oauth2AppSecret, .organization, .organizationMember,
        .organizationSkill, .prebuiltWorkspace, .provisionerDaemon, .provisionerJobs,
        .replicas, .system, .tailnetCoordinator, .template, .usageEvent, .user,
        .userSecret, .userSkill, .webpushSubscription, .all, .workspace,
        .workspaceAgentDevcontainers, .workspaceAgentResourceMonitor,
        .workspaceBuildOrchestration, .workspaceDormant, .workspaceProxy, .workspaceSecret,
    ]

    public var rawValue: String {
        switch self {
        case .aiGatewayKey: "ai_gateway_key"
        case .aiProvider: "ai_provider"
        case .aiModelPrice: "ai_model_price"
        case .aiSeat: "ai_seat"
        case .aibridgeInterception: "aibridge_interception"
        case .apiKey: "api_key"
        case .assignOrgRole: "assign_org_role"
        case .assignRole: "assign_role"
        case .auditLog: "audit_log"
        case .boundaryLog: "boundary_log"
        case .boundaryUsage: "boundary_usage"
        case .chat: "chat"
        case .chatAutomation: "chat_automation"
        case .chatModelConfig: "chat_model_config"
        case .chatProject: "chat_project"
        case .chatProjectMemory: "chat_project_memory"
        case .connectionLog: "connection_log"
        case .cryptoKey: "crypto_key"
        case .debugInfo: "debug_info"
        case .deploymentConfig: "deployment_config"
        case .deploymentStats: "deployment_stats"
        case .file: "file"
        case .group: "group"
        case .groupMember: "group_member"
        case .idpsyncSettings: "idpsync_settings"
        case .inboxNotification: "inbox_notification"
        case .license: "license"
        case .mcpServerConfig: "mcp_server_config"
        case .notificationMessage: "notification_message"
        case .notificationPreference: "notification_preference"
        case .notificationTemplate: "notification_template"
        case .oauth2App: "oauth2_app"
        case .oauth2AppCodeToken: "oauth2_app_code_token"
        case .oauth2AppSecret: "oauth2_app_secret"
        case .organization: "organization"
        case .organizationMember: "organization_member"
        case .organizationSkill: "organization_skill"
        case .prebuiltWorkspace: "prebuilt_workspace"
        case .provisionerDaemon: "provisioner_daemon"
        case .provisionerJobs: "provisioner_jobs"
        case .replicas: "replicas"
        case .system: "system"
        case .tailnetCoordinator: "tailnet_coordinator"
        case .template: "template"
        case .usageEvent: "usage_event"
        case .user: "user"
        case .userSecret: "user_secret"
        case .userSkill: "user_skill"
        case .webpushSubscription: "webpush_subscription"
        case .all: "*"
        case .workspace: "workspace"
        case .workspaceAgentDevcontainers: "workspace_agent_devcontainers"
        case .workspaceAgentResourceMonitor: "workspace_agent_resource_monitor"
        case .workspaceBuildOrchestration: "workspace_build_orchestration"
        case .workspaceDormant: "workspace_dormant"
        case .workspaceProxy: "workspace_proxy"
        case .workspaceSecret: "workspace_secret"
        case .unknown(let value): value
        }
    }
}

/// The parts of `AppearanceConfig` (codersdk/deployment.go) the app reads.
public struct AppearanceConfig: Codable, Hashable, Sendable {
    public var docsURL: String?
    public var supportLinks: [LinkConfig]?

    enum CodingKeys: String, CodingKey {
        case docsURL = "docs_url"
        case supportLinks = "support_links"
    }

    public init(docsURL: String? = nil, supportLinks: [LinkConfig]? = nil) {
        self.docsURL = docsURL
        self.supportLinks = supportLinks
    }

    /// The first support link of each name, else the deployment's docs. Those
    /// for the web's navbar are among them, because the app has no navbar.
    public var panelLinks: [LinkConfig] {
        var names: Set<String> = []
        let links = (supportLinks ?? []).compactMap { link -> LinkConfig? in
            var link = link
            link.name = link.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return link.url != nil && !link.name.isEmpty && names.insert(link.name).inserted ? link : nil
        }
        if !links.isEmpty { return links }
        return [LinkConfig(name: "Documentation", target: docsURL ?? "")].filter { $0.url != nil }
    }
}

/// `LinkConfig` from codersdk/deployment.go.
public struct LinkConfig: Codable, Hashable, Sendable {
    public var name: String
    public var target: String
    public var icon: String?
    public var location: String?

    public init(name: String, target: String, icon: String? = nil, location: String? = nil) {
        self.name = name
        self.target = target
        self.icon = icon
        self.location = location
    }

    /// Nil unless it is a web address. The deployment writes the target, and
    /// the system would hand any other scheme to an app on the device.
    public var url: URL? {
        guard let url = URL(string: target), ["http", "https"].contains(url.scheme?.lowercased()),
              url.host()?.isEmpty == false, url.user() == nil, url.password() == nil
        else { return nil }
        return url
    }
}

/// `BuildInfoResponse` from codersdk/deployment.go.
public struct BuildInfoResponse: Codable, Hashable, Sendable {
    public var externalURL: String
    public var version: String
    public var dashboardURL: String
    public var telemetry: Bool
    public var oauth2Provider: Bool
    public var workspaceProxy: Bool
    public var agentAPIVersion: String
    public var provisionerAPIVersion: String
    public var upgradeMessage: String
    public var deploymentID: String
    public var webpushPublicKey: String?

    enum CodingKeys: String, CodingKey {
        case externalURL = "external_url"
        case version
        case dashboardURL = "dashboard_url"
        case telemetry
        case oauth2Provider = "oauth2_provider"
        case workspaceProxy = "workspace_proxy"
        case agentAPIVersion = "agent_api_version"
        case provisionerAPIVersion = "provisioner_api_version"
        case upgradeMessage = "upgrade_message"
        case deploymentID = "deployment_id"
        case webpushPublicKey = "webpush_public_key"
    }
}

/// `GetUsersResponse` from codersdk/users.go, with what a picker shows.
public struct GetUsersResponse: Codable, Hashable, Sendable {
    public var users: [MinimalUser]

    public init(users: [MinimalUser]) { self.users = users }
}

/// `User` (`User extends ReducedUser extends MinimalUser` in
/// reference/types/auth.ts), flattened into one struct.
public struct User: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var username: String
    public var name: String?
    public var avatarURL: String?
    public var email: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var lastSeenAt: Timestamp?
    public var status: UserStatus
    public var loginType: LoginType
    public var isServiceAccount: Bool?
    public var themePreference: String?
    public var organizationIDs: [String]
    public var roles: [SlimRole]
    public var hasAISeat: Bool

    enum CodingKeys: String, CodingKey {
        case id, username, name
        case avatarURL = "avatar_url"
        case email
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastSeenAt = "last_seen_at"
        case status
        case loginType = "login_type"
        case isServiceAccount = "is_service_account"
        case themePreference = "theme_preference"
        case organizationIDs = "organization_ids"
        case roles
        case hasAISeat = "has_ai_seat"
    }
}

/// `SlimRole`: a role without its permission set.
public struct SlimRole: Codable, Hashable, Sendable {
    public var name: String
    public var displayName: String
    public var organizationID: String?

    enum CodingKeys: String, CodingKey {
        case name
        case displayName = "display_name"
        case organizationID = "organization_id"
    }
}

/// `Organization` (`Organization extends MinimalOrganization`), flattened.
public struct Organization: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var displayName: String
    public var icon: String
    public var description: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var isDefault: Bool
    public var defaultOrgMemberRoles: [String]

    enum CodingKeys: String, CodingKey {
        case id, name
        case displayName = "display_name"
        case icon, description
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case isDefault = "is_default"
        case defaultOrgMemberRoles = "default_org_member_roles"
    }
}

/// `AuthorizationRequest`: one or more permission checks keyed by an
/// arbitrary caller-chosen string.
public struct AuthorizationRequest: Codable, Hashable, Sendable {
    public var checks: [String: AuthorizationCheck]

    public init(checks: [String: AuthorizationCheck]) {
        self.checks = checks
    }
}

/// `AuthorizationCheck`.
public struct AuthorizationCheck: Codable, Hashable, Sendable {
    public var object: AuthorizationObject
    public var action: RBACAction

    public init(object: AuthorizationObject, action: RBACAction) {
        self.object = object
        self.action = action
    }
}

/// `AuthorizationObject`: a set of resources a permission check applies to.
public struct AuthorizationObject: Codable, Hashable, Sendable {
    public var resourceType: RBACResource
    public var ownerID: String?
    public var organizationID: String?
    public var resourceID: String?
    public var anyOrg: Bool?

    enum CodingKeys: String, CodingKey {
        case resourceType = "resource_type"
        case ownerID = "owner_id"
        case organizationID = "organization_id"
        case resourceID = "resource_id"
        case anyOrg = "any_org"
    }

    public init(
        resourceType: RBACResource,
        ownerID: String? = nil,
        organizationID: String? = nil,
        resourceID: String? = nil,
        anyOrg: Bool? = nil
    ) {
        self.resourceType = resourceType
        self.ownerID = ownerID
        self.organizationID = organizationID
        self.resourceID = resourceID
        self.anyOrg = anyOrg
    }
}

/// `AuthorizationResponse`: check key to allowed.
public typealias AuthorizationResponse = [String: Bool]