import Foundation

/// `Workspace` from codersdk/workspaces.go (reference/types/workspaces.ts).
///
/// Optional properties are fields marked `?` or `| null` in the TypeScript
/// declaration. Required fields stay non-optional so a payload that breaks the
/// contract fails loudly in fixture tests.
public struct Workspace: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var ownerID: String
    public var ownerName: String
    public var ownerAvatarURL: String
    public var organizationID: String
    public var organizationName: String
    public var templateID: String
    public var templateName: String
    public var templateDisplayName: String
    public var templateIcon: String
    public var templateAllowUserCancelWorkspaceJobs: Bool
    public var templateActiveVersionID: String
    public var templateRequireActiveVersion: Bool
    public var templateUseClassicParameterFlow: Bool
    public var latestBuild: WorkspaceBuild
    public var latestAppStatus: WorkspaceAppStatus?
    public var outdated: Bool
    public var name: String
    public var autostartSchedule: String?
    public var ttlMs: Int64?
    public var lastUsedAt: Timestamp
    public var deletingAt: Timestamp?
    public var dormantAt: Timestamp?
    public var health: WorkspaceHealth
    public var automaticUpdates: AutomaticUpdates
    public var allowRenames: Bool
    public var favorite: Bool
    public var nextStartAt: Timestamp?
    public var isPrebuild: Bool
    public var sharedWith: [SharedWorkspaceActor]?
    /// False when the user cannot read the template or it is deleted. The
    /// template's settings then hold zero values. Older servers leave it out.
    public var templateLoaded: Bool?

    public var isTemplateAvailable: Bool { templateLoaded != false }

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case ownerID = "owner_id"
        case ownerName = "owner_name"
        case ownerAvatarURL = "owner_avatar_url"
        case organizationID = "organization_id"
        case organizationName = "organization_name"
        case templateID = "template_id"
        case templateName = "template_name"
        case templateDisplayName = "template_display_name"
        case templateIcon = "template_icon"
        case templateAllowUserCancelWorkspaceJobs = "template_allow_user_cancel_workspace_jobs"
        case templateActiveVersionID = "template_active_version_id"
        case templateRequireActiveVersion = "template_require_active_version"
        case templateUseClassicParameterFlow = "template_use_classic_parameter_flow"
        case latestBuild = "latest_build"
        case latestAppStatus = "latest_app_status"
        case outdated, name
        case autostartSchedule = "autostart_schedule"
        case ttlMs = "ttl_ms"
        case lastUsedAt = "last_used_at"
        case deletingAt = "deleting_at"
        case dormantAt = "dormant_at"
        case health
        case automaticUpdates = "automatic_updates"
        case allowRenames = "allow_renames"
        case favorite
        case nextStartAt = "next_start_at"
        case isPrebuild = "is_prebuild"
        case sharedWith = "shared_with"
        case templateLoaded = "template_loaded"
    }
}

/// `WorkspacesResponse`.
public struct WorkspacesResponse: Codable, Hashable, Sendable {
    public var workspaces: [Workspace]
    public var count: Int

    public init(workspaces: [Workspace], count: Int) {
        self.workspaces = workspaces
        self.count = count
    }
}

/// `WorkspaceBuild`: an at-point representation of a workspace state.
public struct WorkspaceBuild: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var workspaceID: String
    public var workspaceName: String
    public var workspaceOwnerID: String
    public var workspaceOwnerName: String
    public var workspaceOwnerAvatarURL: String?
    public var templateVersionID: String
    public var templateVersionName: String
    public var buildNumber: Int
    public var transition: WorkspaceTransition
    public var initiatorID: String
    public var initiatorName: String
    public var job: ProvisionerJob
    public var reason: BuildReason
    public var resources: [WorkspaceResource]
    public var deadline: Timestamp?
    public var maxDeadline: Timestamp?
    public var deadlineChange: WorkspaceDeadlineChange?
    public var status: WorkspaceStatus
    public var dailyCost: Int
    public var matchedProvisioners: MatchedProvisioners?
    public var templateVersionPresetID: String?
    public var hasExternalAgent: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case workspaceID = "workspace_id"
        case workspaceName = "workspace_name"
        case workspaceOwnerID = "workspace_owner_id"
        case workspaceOwnerName = "workspace_owner_name"
        case workspaceOwnerAvatarURL = "workspace_owner_avatar_url"
        case templateVersionID = "template_version_id"
        case templateVersionName = "template_version_name"
        case buildNumber = "build_number"
        case transition
        case initiatorID = "initiator_id"
        case initiatorName = "initiator_name"
        case job, reason, resources, deadline
        case maxDeadline = "max_deadline"
        case deadlineChange = "deadline_change"
        case status
        case dailyCost = "daily_cost"
        case matchedProvisioners = "matched_provisioners"
        case templateVersionPresetID = "template_version_preset_id"
        case hasExternalAgent = "has_external_agent"
    }
}

/// `WorkspaceDeadlineChange` (coder/coder#31279), why the stop time last
/// changed; reason and type stay strings, because newer servers may send others.
public struct WorkspaceDeadlineChange: Codable, Hashable, Sendable {
    public var reason: String?
    public var changedAt: Timestamp?
    public var changedBy: Actor?
    public var sources: [Source]?

    public struct Actor: Codable, Hashable, Sendable {
        public var username: String
    }

    public struct Source: Codable, Hashable, Sendable {
        public var type: String
        public var displayName: String?

        enum CodingKeys: String, CodingKey {
            case type
            case displayName = "display_name"
        }
    }

    enum CodingKeys: String, CodingKey {
        case reason, sources
        case changedAt = "changed_at"
        case changedBy = "changed_by"
    }

    public var activityNames: [String] {
        let types: Set<String> = ["app", "connection", "chat_heartbeat", "chat_workspace_upload"]
        var names: [String] = []
        for source in sources ?? [] where types.contains(source.type) {
            if let name = source.displayName, !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        return names
    }
}

/// `WorkspaceResource`: a resource used to create a workspace, for instance
/// containers, images, volumes.
public struct WorkspaceResource: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var createdAt: Timestamp
    public var jobID: String
    public var workspaceTransition: WorkspaceTransition
    public var type: String
    public var name: String
    public var hide: Bool
    public var icon: String
    public var agents: [WorkspaceAgent]?
    public var metadata: [WorkspaceResourceMetadata]?
    public var dailyCost: Int

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case jobID = "job_id"
        case workspaceTransition = "workspace_transition"
        case type, name, hide, icon, agents, metadata
        case dailyCost = "daily_cost"
    }
}

/// `WorkspaceResourceMetadata`.
public struct WorkspaceResourceMetadata: Codable, Hashable, Sendable {
    public var key: String
    public var value: String
    public var sensitive: Bool
}

/// `WorkspaceAgent`.
public struct WorkspaceAgent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var parentID: String?
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var firstConnectedAt: Timestamp?
    public var lastConnectedAt: Timestamp?
    public var disconnectedAt: Timestamp?
    public var startedAt: Timestamp?
    public var readyAt: Timestamp?
    public var status: WorkspaceAgentStatus
    public var lifecycleState: WorkspaceAgentLifecycle
    public var name: String
    public var resourceID: String
    public var instanceID: String?
    public var architecture: String
    public var environmentVariables: [String: String]
    public var operatingSystem: String
    public var logsLength: Int
    public var logsOverflowed: Bool
    public var directory: String?
    public var expandedDirectory: String?
    public var version: String
    public var apiVersion: String
    public var apps: [WorkspaceApp]
    public var latency: [String: DERPRegion]?
    public var connectionTimeoutSeconds: Int
    public var troubleshootingURL: String
    public var subsystems: [AgentSubsystem]
    public var health: WorkspaceAgentHealth
    public var displayApps: [DisplayApp]
    public var logSources: [WorkspaceAgentLogSource]
    public var scripts: [WorkspaceAgentScript]
    public var metadata: [WorkspaceAgentMetadata]?
    public var startupScriptBehavior: WorkspaceAgentStartupScriptBehavior

    enum CodingKeys: String, CodingKey {
        case id
        case parentID = "parent_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case firstConnectedAt = "first_connected_at"
        case lastConnectedAt = "last_connected_at"
        case disconnectedAt = "disconnected_at"
        case startedAt = "started_at"
        case readyAt = "ready_at"
        case status
        case lifecycleState = "lifecycle_state"
        case name
        case resourceID = "resource_id"
        case instanceID = "instance_id"
        case architecture
        case environmentVariables = "environment_variables"
        case operatingSystem = "operating_system"
        case logsLength = "logs_length"
        case logsOverflowed = "logs_overflowed"
        case directory
        case expandedDirectory = "expanded_directory"
        case version
        case apiVersion = "api_version"
        case apps, latency
        case connectionTimeoutSeconds = "connection_timeout_seconds"
        case troubleshootingURL = "troubleshooting_url"
        case subsystems, health
        case displayApps = "display_apps"
        case logSources = "log_sources"
        case scripts, metadata
        case startupScriptBehavior = "startup_script_behavior"
    }
}

/// `WorkspaceAgentHealth`.
public struct WorkspaceAgentHealth: Codable, Hashable, Sendable {
    public var healthy: Bool
    public var reason: String?
}

/// `DERPRegion`: one entry of `WorkspaceAgent.latency`, keyed by region name.
public struct DERPRegion: Codable, Hashable, Sendable {
    public var preferred: Bool
    public var latencyMs: Double

    enum CodingKeys: String, CodingKey {
        case preferred
        case latencyMs = "latency_ms"
    }
}

/// `WorkspaceAgentMetadata`: one reported dynamic metadata entry. The
/// `description` property name matches the wire field.
public struct WorkspaceAgentMetadata: Codable, Hashable, Sendable {
    public var result: WorkspaceAgentMetadataResult
    public var description: WorkspaceAgentMetadataDescription
}

/// `WorkspaceAgentMetadataResult`.
public struct WorkspaceAgentMetadataResult: Codable, Hashable, Sendable {
    public var collectedAt: Timestamp
    public var age: Int
    public var value: String
    public var error: String

    enum CodingKeys: String, CodingKey {
        case collectedAt = "collected_at"
        case age, value, error
    }
}

/// `WorkspaceAgentMetadataDescription`.
public struct WorkspaceAgentMetadataDescription: Codable, Hashable, Sendable {
    public var displayName: String
    public var key: String
    public var script: String
    public var interval: Int
    public var timeout: Int

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case key, script, interval, timeout
    }
}

/// `WorkspaceApp`.
public struct WorkspaceApp: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var url: String?
    public var external: Bool
    public var slug: String
    public var displayName: String?
    public var command: String?
    public var icon: String?
    public var subdomain: Bool
    public var subdomainName: String?
    public var sharingLevel: WorkspaceAppSharingLevel
    public var healthcheck: Healthcheck?
    public var health: WorkspaceAppHealth
    public var group: String?
    public var hidden: Bool
    public var openIn: WorkspaceAppOpenIn
    public var tooltip: String?
    public var statuses: [WorkspaceAppStatus]

    enum CodingKeys: String, CodingKey {
        case id, url, external, slug
        case displayName = "display_name"
        case command, icon, subdomain
        case subdomainName = "subdomain_name"
        case sharingLevel = "sharing_level"
        case healthcheck, health, group, hidden
        case openIn = "open_in"
        case tooltip, statuses
    }
}

/// `WorkspaceAppStatus`.
public struct WorkspaceAppStatus: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var createdAt: Timestamp
    public var workspaceID: String
    public var agentID: String
    public var appID: String
    public var state: WorkspaceAppStatusState
    public var message: String
    public var uri: String
    public var icon: String
    public var needsUserAttention: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case workspaceID = "workspace_id"
        case agentID = "agent_id"
        case appID = "app_id"
        case state, message, uri, icon
        case needsUserAttention = "needs_user_attention"
    }
}

/// `Healthcheck`: the configuration for checking app health.
public struct Healthcheck: Codable, Hashable, Sendable {
    public var url: String
    public var interval: Int
    public var threshold: Int
}

/// `WorkspaceHealth`.
public struct WorkspaceHealth: Codable, Hashable, Sendable {
    public var healthy: Bool
    public var failingAgents: [String]

    enum CodingKeys: String, CodingKey {
        case healthy
        case failingAgents = "failing_agents"
    }
}

/// `SharedWorkspaceActor`: one actor a workspace is shared with.
public struct SharedWorkspaceActor: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var actorType: SharedWorkspaceActorType
    public var name: String
    public var avatarURL: String?
    public var roles: [WorkspaceRole]

    enum CodingKeys: String, CodingKey {
        case id
        case actorType = "actor_type"
        case name
        case avatarURL = "avatar_url"
        case roles
    }
}

/// `ProvisionerJob`: the job executed by the provisioning daemon.
public struct ProvisionerJob: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var createdAt: Timestamp
    public var startedAt: Timestamp?
    public var completedAt: Timestamp?
    public var canceledAt: Timestamp?
    public var error: String?
    public var errorCode: JobErrorCode?
    public var status: ProvisionerJobStatus
    public var workerID: String?
    public var workerName: String?
    public var fileID: String
    public var tags: [String: String]
    public var queuePosition: Int
    public var queueSize: Int
    public var organizationID: String
    public var initiatorID: String
    public var input: ProvisionerJobInput
    public var type: ProvisionerJobType
    public var availableWorkers: [String]?
    public var metadata: ProvisionerJobMetadata
    public var logsOverflowed: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case canceledAt = "canceled_at"
        case error
        case errorCode = "error_code"
        case status
        case workerID = "worker_id"
        case workerName = "worker_name"
        case fileID = "file_id"
        case tags
        case queuePosition = "queue_position"
        case queueSize = "queue_size"
        case organizationID = "organization_id"
        case initiatorID = "initiator_id"
        case input, type
        case availableWorkers = "available_workers"
        case metadata
        case logsOverflowed = "logs_overflowed"
    }
}

/// `ProvisionerJobInput`.
public struct ProvisionerJobInput: Codable, Hashable, Sendable {
    public var templateVersionID: String?
    public var workspaceBuildID: String?
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case templateVersionID = "template_version_id"
        case workspaceBuildID = "workspace_build_id"
        case error
    }
}

/// `ProvisionerJobMetadata`.
public struct ProvisionerJobMetadata: Codable, Hashable, Sendable {
    public var templateVersionName: String
    public var templateID: String
    public var templateName: String
    public var templateDisplayName: String
    public var templateIcon: String
    public var workspaceID: String?
    public var workspaceName: String?
    public var workspaceBuildTransition: WorkspaceTransition?

    enum CodingKeys: String, CodingKey {
        case templateVersionName = "template_version_name"
        case templateID = "template_id"
        case templateName = "template_name"
        case templateDisplayName = "template_display_name"
        case templateIcon = "template_icon"
        case workspaceID = "workspace_id"
        case workspaceName = "workspace_name"
        case workspaceBuildTransition = "workspace_build_transition"
    }
}

/// `ProvisionerJobLog`.
public struct ProvisionerJobLog: Codable, Hashable, Sendable, Identifiable {
    public var id: Int64
    public var createdAt: Timestamp
    public var logSource: LogSource
    public var logLevel: LogLevel
    public var stage: String
    public var output: String

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case logSource = "log_source"
        case logLevel = "log_level"
        case stage, output
    }
}

/// `WorkspaceAgentLogSource`.
public struct WorkspaceAgentLogSource: Codable, Hashable, Sendable, Identifiable {
    public var workspaceAgentID: String
    public var id: String
    public var createdAt: Timestamp
    public var displayName: String
    public var icon: String

    enum CodingKeys: String, CodingKey {
        case workspaceAgentID = "workspace_agent_id"
        case id
        case createdAt = "created_at"
        case displayName = "display_name"
        case icon
    }
}

/// `WorkspaceAgentScript`.
public struct WorkspaceAgentScript: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var logSourceID: String
    public var logPath: String
    public var script: String
    public var cron: String
    public var runOnStart: Bool
    public var runOnStop: Bool
    public var startBlocksLogin: Bool
    public var timeout: Int
    public var displayName: String
    public var resourceAddress: String
    public var dependencies: [WorkspaceAgentScriptDependency]?
    public var exitCode: Int?
    public var status: WorkspaceAgentScriptStatus?

    enum CodingKeys: String, CodingKey {
        case id
        case logSourceID = "log_source_id"
        case logPath = "log_path"
        case script, cron
        case runOnStart = "run_on_start"
        case runOnStop = "run_on_stop"
        case startBlocksLogin = "start_blocks_login"
        case timeout
        case displayName = "display_name"
        case resourceAddress = "resource_address"
        case dependencies
        case exitCode = "exit_code"
        case status
    }
}

/// `WorkspaceAgentScriptDependency`: a prerequisite script and the outcome it
/// must reach.
public struct WorkspaceAgentScriptDependency: Codable, Hashable, Sendable {
    public var prerequisiteResourceAddress: String
    public var requirement: WorkspaceAgentScriptDependencyRequirement

    enum CodingKeys: String, CodingKey {
        case prerequisiteResourceAddress = "prerequisite_resource_address"
        case requirement
    }
}

/// `WorkspaceAgentListeningPort`.
public struct WorkspaceAgentListeningPort: Codable, Hashable, Sendable {
    public var processName: String
    public var network: String
    public var port: Int

    enum CodingKeys: String, CodingKey {
        case processName = "process_name"
        case network, port
    }
}

/// `WorkspaceAgentListeningPortsResponse`.
public struct WorkspaceAgentListeningPortsResponse: Codable, Hashable, Sendable {
    public var ports: [WorkspaceAgentListeningPort]
}

/// `WorkspaceAgentPortShares`: the ports an agent shares.
public struct WorkspaceAgentPortShares: Codable, Hashable, Sendable {
    public var shares: [WorkspaceAgentPortShare]
}

/// `WorkspaceAgentPortShare`: one shared port of a workspace agent.
public struct WorkspaceAgentPortShare: Codable, Hashable, Sendable {
    public var workspaceID: String
    public var agentName: String
    public var port: Int
    public var shareLevel: WorkspaceAgentPortShareLevel
    public var shareProtocol: WorkspaceAgentPortShareProtocol

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case agentName = "agent_name"
        case port
        case shareLevel = "share_level"
        case shareProtocol = "protocol"
    }
}

/// `UpsertWorkspaceAgentPortShareRequest`: shares a port, or changes its
/// level or protocol.
public struct UpsertWorkspaceAgentPortShareRequest: Encodable, Hashable, Sendable {
    public var agentName: String
    public var port: Int
    public var shareLevel: WorkspaceAgentPortShareLevel
    public var shareProtocol: WorkspaceAgentPortShareProtocol

    public init(agentName: String, port: Int, shareLevel: WorkspaceAgentPortShareLevel, shareProtocol: WorkspaceAgentPortShareProtocol) {
        self.agentName = agentName
        self.port = port
        self.shareLevel = shareLevel
        self.shareProtocol = shareProtocol
    }

    enum CodingKeys: String, CodingKey {
        case agentName = "agent_name"
        case port
        case shareLevel = "share_level"
        case shareProtocol = "protocol"
    }
}

/// `DeleteWorkspaceAgentPortShareRequest`: stops sharing a port.
public struct DeleteWorkspaceAgentPortShareRequest: Encodable, Hashable, Sendable {
    public var agentName: String
    public var port: Int

    public init(agentName: String, port: Int) {
        self.agentName = agentName
        self.port = port
    }

    enum CodingKeys: String, CodingKey {
        case agentName = "agent_name"
        case port
    }
}

/// `SSHConfigResponse`: the host name prefix and suffix and the options for
/// the generated SSH config.
public struct SSHConfigResponse: Codable, Hashable, Sendable {
    public var hostnamePrefix: String
    public var hostnameSuffix: String
    public var sshConfigOptions: [String: String]

    enum CodingKeys: String, CodingKey {
        case hostnamePrefix = "hostname_prefix"
        case hostnameSuffix = "hostname_suffix"
        case sshConfigOptions = "ssh_config_options"
    }
}

/// `MatchedProvisioners`: provisioner daemons available to take a job.
public struct MatchedProvisioners: Codable, Hashable, Sendable {
    public var count: Int
    public var available: Int
    public var mostRecentlySeen: Timestamp?

    enum CodingKeys: String, CodingKey {
        case count, available
        case mostRecentlySeen = "most_recently_seen"
    }
}

/// `PostWorkspaceUsageRequest`: one usage report for an app on an agent.
/// `app_name` is free form; the web's terminals send `reconnecting-pty`.
public struct PostWorkspaceUsageRequest: Codable, Hashable, Sendable {
    public var agentID: String
    public var appName: String

    public init(agentID: String, appName: String) {
        self.agentID = agentID
        self.appName = appName
    }

    enum CodingKeys: String, CodingKey {
        case agentID = "agent_id"
        case appName = "app_name"
    }
}

/// `IssueReconnectingPTYSignedTokenRequest`: the proxy PTY URL a signed
/// token is asked for.
public struct IssueReconnectingPTYSignedTokenRequest: Codable, Hashable, Sendable {
    public var url: String
    public var agentID: String

    public init(url: String, agentID: String) {
        self.url = url
        self.agentID = agentID
    }
}

/// `IssueReconnectingPTYSignedTokenResponse`.
public struct IssueReconnectingPTYSignedTokenResponse: Codable, Hashable, Sendable {
    public var signedToken: String

    public init(signedToken: String) {
        self.signedToken = signedToken
    }

    enum CodingKeys: String, CodingKey {
        case signedToken = "signed_token"
    }
}

/// `WorkspaceBuildDebugEventRequest`: one "Debug with Coder Agents" click.
public struct WorkspaceBuildDebugEventRequest: Codable, Hashable, Sendable {
    public var id: String

    public init(id: String) {
        self.id = id
    }
}

/// `PutExtendWorkspaceRequest`: extends the deadline of the active build.
public struct PutExtendWorkspaceRequest: Codable, Hashable, Sendable {
    public var deadline: Timestamp

    public init(deadline: Timestamp) {
        self.deadline = deadline
    }
}

/// `UpdateWorkspaceAutostartRequest`: an empty schedule turns autostart off.
public struct UpdateWorkspaceAutostartRequest: Codable, Hashable, Sendable {
    public var schedule: String
    public init(schedule: String) { self.schedule = schedule }
}

/// `UpdateWorkspaceTTLRequest`: null turns autostop off.
public struct UpdateWorkspaceTTLRequest: Encodable, Hashable, Sendable {
    public var ttlMs: Int64?
    public init(ttlMs: Int64?) { self.ttlMs = ttlMs }
    enum CodingKeys: String, CodingKey { case ttlMs = "ttl_ms" }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ttlMs, forKey: .ttlMs)
    }
}

/// `CreateWorkspaceBuildRequest`: options to update the latest workspace build.
public struct CreateWorkspaceBuildRequest: Codable, Hashable, Sendable {
    public var templateVersionID: String?
    public var transition: WorkspaceTransition
    public var dryRun: Bool?
    public var state: String?
    public var orphan: Bool?
    public var richParameterValues: [WorkspaceBuildParameter]?
    public var secrets: [WorkspaceSecretInput]?
    public var logLevel: ProvisionerLogLevel?
    public var templateVersionPresetID: String?
    public var reason: CreateWorkspaceBuildReason?
    public var onSuccess: CreateWorkspaceBuildOnSuccessRequest?

    enum CodingKeys: String, CodingKey {
        case templateVersionID = "template_version_id"
        case transition
        case dryRun = "dry_run"
        case state, orphan
        case richParameterValues = "rich_parameter_values"
        case secrets
        case logLevel = "log_level"
        case templateVersionPresetID = "template_version_preset_id"
        case reason
        case onSuccess = "on_success"
    }
}

extension CreateWorkspaceBuildRequest {
    /// A build with only a transition, as `deleteWorkspace` sends (`api.ts:1436-1441`).
    public init(transition: WorkspaceTransition) {
        self.init(templateVersionID: nil, transition: transition)
    }
}

/// `CreateWorkspaceBuildOnSuccessRequest`: a follow-up build queued after the
/// parent build succeeds.
public struct CreateWorkspaceBuildOnSuccessRequest: Codable, Hashable, Sendable {
    public var templateVersionID: String?
    public var transition: WorkspaceTransition
    public var richParameterValues: [WorkspaceBuildParameter]?
    public var templateVersionPresetID: String?

    enum CodingKeys: String, CodingKey {
        case templateVersionID = "template_version_id"
        case transition
        case richParameterValues = "rich_parameter_values"
        case templateVersionPresetID = "template_version_preset_id"
    }
}

/// `WorkspaceBuildParameter`.
public struct WorkspaceBuildParameter: Codable, Hashable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// `WorkspaceSecretInput`: sets or removes a workspace secret as part of a
/// build request. A nil `value` removes the secret.
public struct WorkspaceSecretInput: Codable, Hashable, Sendable {
    public var name: String
    public var value: String?
    public var envName: String?
    public var filePath: String?
    public var ephemeral: Bool?

    enum CodingKeys: String, CodingKey {
        case name, value
        case envName = "env_name"
        case filePath = "file_path"
        case ephemeral
    }
}

extension WorkspaceBuild {
    /// `getWorkspaceAgents` (`site/src/utils/workspace.tsx:268-274`).
    public var agents: [WorkspaceAgent] { resources.flatMap { $0.agents ?? [] } }
}
