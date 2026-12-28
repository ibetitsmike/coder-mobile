import Foundation

// Types the workspace screens read beside `Workspace` (docs/08). Template,
// TemplateVersion and Region mirror `site/src/api/typesGenerated.ts` at the
// pinned commit and keep only the fields the app reads; decoding ignores the
// rest.

/// `Template`, the fields the workspace screens read (docs/08 sections 1.6,
/// 3.3 and 4.3).
public struct Template: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var organizationID: String
    public var organizationName: String
    public var organizationDisplayName: String
    public var name: String
    public var displayName: String
    public var icon: String
    public var activeVersionID: String
    public var buildTimeStats: [String: TransitionStats]
    public var deprecated: Bool
    public var deprecationMessage: String
    public var requireActiveVersion: Bool
    public var allowUserCancelWorkspaceJobs: Bool
    /// `max_port_share_level`: the widest level a port of this template's
    /// workspaces may be shared at.
    public var maxPortShareLevel: WorkspaceAgentPortShareLevel?
    public var description: String?
    /// `active_user_count`: below zero while the server has no count.
    public var activeUserCount: Int?
    public var useClassicParameterFlow: Bool?
    public var allowUserAutostart: Bool?
    public var allowUserAutostop: Bool?
    public var autostartRequirement: TemplateAutostartRequirement?
    public var defaultTTLMs: Int64?
    public var activityBumpMs: Int64?
    public var browserOnly: Bool

    /// `display_name || name`.
    public var title: String { displayName.isEmpty ? name : displayName }

    /// The days on which the template lets a workspace start by itself.
    public var autostartDays: Set<Weekday> {
        guard let days = autostartRequirement?.daysOfWeek else { return Set(Weekday.allCases) }
        return Set(days.compactMap { Weekday(rawValue: $0.lowercased()) })
    }

    public init(
        id: String,
        organizationID: String,
        organizationName: String,
        organizationDisplayName: String = "",
        name: String,
        displayName: String = "",
        icon: String = "",
        activeVersionID: String,
        buildTimeStats: [String: TransitionStats] = [:],
        deprecated: Bool = false,
        deprecationMessage: String = "",
        requireActiveVersion: Bool = false,
        allowUserCancelWorkspaceJobs: Bool = false,
        maxPortShareLevel: WorkspaceAgentPortShareLevel? = nil,
        description: String? = nil,
        activeUserCount: Int? = nil,
        useClassicParameterFlow: Bool? = nil,
        allowUserAutostart: Bool? = nil,
        allowUserAutostop: Bool? = nil,
        autostartRequirement: TemplateAutostartRequirement? = nil,
        defaultTTLMs: Int64? = nil,
        activityBumpMs: Int64? = nil,
        browserOnly: Bool = false
    ) {
        self.id = id
        self.organizationID = organizationID
        self.organizationName = organizationName
        self.organizationDisplayName = organizationDisplayName
        self.name = name
        self.displayName = displayName
        self.icon = icon
        self.activeVersionID = activeVersionID
        self.buildTimeStats = buildTimeStats
        self.deprecated = deprecated
        self.deprecationMessage = deprecationMessage
        self.requireActiveVersion = requireActiveVersion
        self.allowUserCancelWorkspaceJobs = allowUserCancelWorkspaceJobs
        self.maxPortShareLevel = maxPortShareLevel
        self.description = description
        self.activeUserCount = activeUserCount
        self.useClassicParameterFlow = useClassicParameterFlow
        self.allowUserAutostart = allowUserAutostart
        self.allowUserAutostop = allowUserAutostop
        self.autostartRequirement = autostartRequirement
        self.defaultTTLMs = defaultTTLMs
        self.activityBumpMs = activityBumpMs
        self.browserOnly = browserOnly
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            organizationID: try container.decode(String.self, forKey: .organizationID),
            organizationName: try container.decode(String.self, forKey: .organizationName),
            organizationDisplayName: try container.decode(String.self, forKey: .organizationDisplayName),
            name: try container.decode(String.self, forKey: .name),
            displayName: try container.decode(String.self, forKey: .displayName),
            icon: try container.decode(String.self, forKey: .icon),
            activeVersionID: try container.decode(String.self, forKey: .activeVersionID),
            buildTimeStats: try container.decode([String: TransitionStats].self, forKey: .buildTimeStats),
            deprecated: try container.decode(Bool.self, forKey: .deprecated),
            deprecationMessage: try container.decode(String.self, forKey: .deprecationMessage),
            requireActiveVersion: try container.decode(Bool.self, forKey: .requireActiveVersion),
            allowUserCancelWorkspaceJobs: try container.decode(Bool.self, forKey: .allowUserCancelWorkspaceJobs),
            maxPortShareLevel: try container.decodeIfPresent(WorkspaceAgentPortShareLevel.self, forKey: .maxPortShareLevel),
            description: try container.decodeIfPresent(String.self, forKey: .description),
            activeUserCount: try container.decodeIfPresent(Int.self, forKey: .activeUserCount),
            useClassicParameterFlow: try container.decodeIfPresent(Bool.self, forKey: .useClassicParameterFlow),
            allowUserAutostart: try container.decodeIfPresent(Bool.self, forKey: .allowUserAutostart),
            allowUserAutostop: try container.decodeIfPresent(Bool.self, forKey: .allowUserAutostop),
            autostartRequirement: try container.decodeIfPresent(TemplateAutostartRequirement.self, forKey: .autostartRequirement),
            defaultTTLMs: try container.decodeIfPresent(Int64.self, forKey: .defaultTTLMs),
            activityBumpMs: try container.decodeIfPresent(Int64.self, forKey: .activityBumpMs),
            browserOnly: try container.decodeIfPresent(Bool.self, forKey: .browserOnly) ?? false
        )
    }

    /// `build_time_stats[transition]` (`TemplateBuildTimeStats`).
    public func buildTimeStats(for transition: WorkspaceTransition) -> TransitionStats? {
        buildTimeStats[transition.rawValue]
    }

    enum CodingKeys: String, CodingKey {
        case id
        case organizationID = "organization_id"
        case organizationName = "organization_name"
        case organizationDisplayName = "organization_display_name"
        case name
        case displayName = "display_name"
        case icon
        case activeVersionID = "active_version_id"
        case buildTimeStats = "build_time_stats"
        case deprecated
        case deprecationMessage = "deprecation_message"
        case requireActiveVersion = "require_active_version"
        case allowUserCancelWorkspaceJobs = "allow_user_cancel_workspace_jobs"
        case maxPortShareLevel = "max_port_share_level"
        case description
        case activeUserCount = "active_user_count"
        case useClassicParameterFlow = "use_classic_parameter_flow"
        case allowUserAutostart = "allow_user_autostart"
        case allowUserAutostop = "allow_user_autostop"
        case autostartRequirement = "autostart_requirement"
        case defaultTTLMs = "default_ttl_ms"
        case activityBumpMs = "activity_bump_ms"
        case browserOnly = "browser_only"
    }
}

/// `TemplateAutostartRequirement`.
public struct TemplateAutostartRequirement: Codable, Hashable, Sendable {
    public var daysOfWeek: [String]?
    public init(daysOfWeek: [String]?) { self.daysOfWeek = daysOfWeek }
    enum CodingKeys: String, CodingKey { case daysOfWeek = "days_of_week" }
}

/// `TransitionStats`: historical build durations in milliseconds, null for a
/// template without builds.
public struct TransitionStats: Codable, Hashable, Sendable {
    public var p50: Int64?
    public var p95: Int64?

    public init(p50: Int64?, p95: Int64?) {
        self.p50 = p50
        self.p95 = p95
    }

    enum CodingKeys: String, CodingKey {
        case p50 = "P50"
        case p95 = "P95"
    }
}

/// `TemplateVersion`, the fields the update dialog reads (docs/08 section 3.3).
public struct TemplateVersion: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var templateID: String?
    public var name: String
    public var message: String
    public var archived: Bool

    public init(id: String, templateID: String? = nil, name: String, message: String, archived: Bool = false) {
        self.id = id
        self.templateID = templateID
        self.name = name
        self.message = message
        self.archived = archived
    }

    enum CodingKeys: String, CodingKey {
        case id
        case templateID = "template_id"
        case name, message, archived
    }
}

/// `Region`, a workspace proxy as `GET /api/v2/regions` lists it (docs/08 section 4.7).
public struct Region: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var displayName: String
    public var iconURL: String
    public var healthy: Bool
    public var pathAppURL: String
    public var wildcardHostname: String

    public init(
        id: String,
        name: String,
        displayName: String,
        iconURL: String = "",
        healthy: Bool,
        pathAppURL: String,
        wildcardHostname: String
    ) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.iconURL = iconURL
        self.healthy = healthy
        self.pathAppURL = pathAppURL
        self.wildcardHostname = wildcardHostname
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case displayName = "display_name"
        case iconURL = "icon_url"
        case healthy
        case pathAppURL = "path_app_url"
        case wildcardHostname = "wildcard_hostname"
    }
}

/// `RegionsResponse<Region>`.
public struct RegionsResponse: Codable, Hashable, Sendable {
    public var regions: [Region]

    public init(regions: [Region]) {
        self.regions = regions
    }
}

/// `UpdateWorkspaceDormancy`: false activates a dormant workspace.
public struct UpdateWorkspaceDormancy: Codable, Hashable, Sendable {
    public var dormant: Bool

    public init(dormant: Bool) {
        self.dormant = dormant
    }
}

/// `TimingStage`.
public enum TimingStage: WireEnum {
    case apply
    case connect
    case cron
    case graph
    case initialize
    case plan
    case start
    case stop
    case unknown(String)

    public static let knownCases: [TimingStage] = [.apply, .connect, .cron, .graph, .initialize, .plan, .start, .stop]

    public var rawValue: String {
        switch self {
        case .apply: "apply"
        case .connect: "connect"
        case .cron: "cron"
        case .graph: "graph"
        case .initialize: "init"
        case .plan: "plan"
        case .start: "start"
        case .stop: "stop"
        case .unknown(let value): value
        }
    }
}

/// `ProvisionerTiming`.
public struct ProvisionerTiming: Codable, Hashable, Sendable {
    public var jobID: String
    public var startedAt: Timestamp
    public var endedAt: Timestamp
    public var stage: TimingStage
    public var source: String
    public var action: String
    public var resource: String

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case stage, source, action, resource
    }
}

/// `AgentScriptTiming`.
public struct AgentScriptTiming: Codable, Hashable, Sendable {
    public var startedAt: Timestamp
    public var endedAt: Timestamp
    public var exitCode: Int
    public var stage: TimingStage
    public var status: WorkspaceAgentScriptStatus
    public var displayName: String
    public var workspaceAgentID: String
    public var workspaceAgentName: String

    enum CodingKeys: String, CodingKey {
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case exitCode = "exit_code"
        case stage, status
        case displayName = "display_name"
        case workspaceAgentID = "workspace_agent_id"
        case workspaceAgentName = "workspace_agent_name"
    }
}

/// `AgentConnectionTiming`.
public struct AgentConnectionTiming: Codable, Hashable, Sendable {
    public var startedAt: Timestamp
    public var endedAt: Timestamp
    public var stage: TimingStage
    public var workspaceAgentID: String
    public var workspaceAgentName: String

    enum CodingKeys: String, CodingKey {
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case stage
        case workspaceAgentID = "workspace_agent_id"
        case workspaceAgentName = "workspace_agent_name"
    }
}

/// `WorkspaceBuildTimings` (docs/08 section 4.9).
public struct WorkspaceBuildTimings: Codable, Hashable, Sendable {
    public var provisionerTimings: [ProvisionerTiming]
    public var agentScriptTimings: [AgentScriptTiming]
    public var agentConnectionTimings: [AgentConnectionTiming]

    public init(
        provisionerTimings: [ProvisionerTiming] = [],
        agentScriptTimings: [AgentScriptTiming] = [],
        agentConnectionTimings: [AgentConnectionTiming] = []
    ) {
        self.provisionerTimings = provisionerTimings
        self.agentScriptTimings = agentScriptTimings
        self.agentConnectionTimings = agentConnectionTimings
    }

    enum CodingKeys: String, CodingKey {
        case provisionerTimings = "provisioner_timings"
        case agentScriptTimings = "agent_script_timings"
        case agentConnectionTimings = "agent_connection_timings"
    }
}

/// `WorkspaceAgentLog`, one line of an agent's startup log (`Download logs…`).
public struct WorkspaceAgentLog: Codable, Hashable, Sendable, Identifiable {
    public var id: Int64
    public var createdAt: Timestamp
    public var output: String
    public var level: LogLevel
    public var sourceID: String

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case output, level
        case sourceID = "source_id"
    }
}

/// `DynamicParametersRequest`.
public struct DynamicParametersRequest: Codable, Hashable, Sendable {
    public var id: Int
    public var inputs: [String: String]
    /// Nil defaults to the signed-in user on the server.
    public var ownerID: String?

    public init(id: Int, inputs: [String: String], ownerID: String?) {
        self.id = id
        self.inputs = inputs
        self.ownerID = ownerID
    }

    enum CodingKeys: String, CodingKey {
        case id, inputs
        case ownerID = "owner_id"
    }
}

/// `DynamicParametersResponse`, with the parameter fields the app reads.
public struct DynamicParametersResponse: Codable, Hashable, Sendable {
    public var id: Int
    public var diagnostics: [FriendlyDiagnostic]
    public var parameters: [PreviewParameter]

    public init(id: Int, diagnostics: [FriendlyDiagnostic] = [], parameters: [PreviewParameter]) {
        self.id = id
        self.diagnostics = diagnostics
        self.parameters = parameters
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        diagnostics = try c.decodeIfPresent([FriendlyDiagnostic].self, forKey: .diagnostics) ?? []
        parameters = try c.decodeIfPresent([PreviewParameter].self, forKey: .parameters) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case id, diagnostics, parameters
    }
}

/// `FriendlyDiagnostic`.
public struct FriendlyDiagnostic: Codable, Hashable, Sendable {
    public enum Severity: String, Codable, Hashable, Sendable {
        case error
        case warning
    }

    public var severity: Severity
    public var summary: String
    public var detail: String
    /// `extra.code`; `required` marks a missing required value.
    public var code: String

    public init(severity: Severity, summary: String, detail: String = "", code: String = "") {
        self.severity = severity
        self.summary = summary
        self.detail = detail
        self.code = code
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        severity = try c.decodeIfPresent(Severity.self, forKey: .severity) ?? .error
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        code = try c.decodeIfPresent(Extra.self, forKey: .extra)?.code ?? ""
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(severity, forKey: .severity)
        try c.encode(summary, forKey: .summary)
        try c.encode(detail, forKey: .detail)
        try c.encode(Extra(code: code), forKey: .extra)
    }

    private struct Extra: Codable {
        var code: String
    }

    enum CodingKeys: String, CodingKey {
        case severity, summary, detail, extra
    }
}

/// `PreviewParameter`: the fields the ephemeral parameters dialog and the
/// parameters form read. Fields past `ephemeral` decode with the `init`
/// defaults when absent.
public struct PreviewParameter: Codable, Hashable, Sendable {
    public var name: String
    public var displayName: String
    public var description: String
    public var ephemeral: Bool
    public var value: NullHCLString
    public var options: [PreviewParameterOption]
    public var mutable: Bool
    public var required: Bool
    public var order: Int
    public var formType: String
    public var styling: PreviewParameterStyling
    /// `string`, `number`, `bool` or `list(string)`.
    public var type: String
    public var validations: [PreviewParameterValidation]
    public var diagnostics: [FriendlyDiagnostic]

    public init(
        name: String,
        displayName: String = "",
        description: String = "",
        ephemeral: Bool,
        value: NullHCLString = NullHCLString(),
        options: [PreviewParameterOption] = [],
        mutable: Bool = true,
        required: Bool = false,
        order: Int = 0,
        formType: String = "",
        styling: PreviewParameterStyling = PreviewParameterStyling(),
        type: String = "string",
        validations: [PreviewParameterValidation] = [],
        diagnostics: [FriendlyDiagnostic] = []
    ) {
        self.name = name
        self.displayName = displayName
        self.description = description
        self.ephemeral = ephemeral
        self.value = value
        self.options = options
        self.mutable = mutable
        self.required = required
        self.order = order
        self.formType = formType
        self.styling = styling
        self.type = type
        self.validations = validations
        self.diagnostics = diagnostics
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        ephemeral = try c.decodeIfPresent(Bool.self, forKey: .ephemeral) ?? false
        value = try c.decodeIfPresent(NullHCLString.self, forKey: .value) ?? NullHCLString()
        options = try c.decodeIfPresent([PreviewParameterOption].self, forKey: .options) ?? []
        mutable = try c.decodeIfPresent(Bool.self, forKey: .mutable) ?? true
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        formType = try c.decodeIfPresent(String.self, forKey: .formType) ?? ""
        styling = try c.decodeIfPresent(PreviewParameterStyling.self, forKey: .styling) ?? PreviewParameterStyling()
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "string"
        validations = try c.decodeIfPresent([PreviewParameterValidation].self, forKey: .validations) ?? []
        diagnostics = try c.decodeIfPresent([FriendlyDiagnostic].self, forKey: .diagnostics) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case name
        case displayName = "display_name"
        case description, ephemeral, value, options, mutable, required, order
        case formType = "form_type"
        case styling, type, validations, diagnostics
    }
}

/// `PreviewParameterValidation`. Every field but the error is optional.
public struct PreviewParameterValidation: Codable, Hashable, Sendable {
    public var error: String
    public var regex: String?
    public var min: Int?
    public var max: Int?
    public var monotonic: String?

    public init(error: String = "", regex: String? = nil, min: Int? = nil, max: Int? = nil, monotonic: String? = nil) {
        self.error = error
        self.regex = regex
        self.min = min
        self.max = max
        self.monotonic = monotonic
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        error = try c.decodeIfPresent(String.self, forKey: .error) ?? ""
        regex = try c.decodeIfPresent(String.self, forKey: .regex)
        min = try c.decodeIfPresent(Int.self, forKey: .min)
        max = try c.decodeIfPresent(Int.self, forKey: .max)
        monotonic = try c.decodeIfPresent(String.self, forKey: .monotonic)
    }

    enum CodingKeys: String, CodingKey {
        case error = "validation_error"
        case regex = "validation_regex"
        case min = "validation_min"
        case max = "validation_max"
        case monotonic = "validation_monotonic"
    }
}

/// `NullHCLString`.
public struct NullHCLString: Codable, Hashable, Sendable {
    public var value: String
    public var valid: Bool

    public init(value: String = "", valid: Bool = false) {
        self.value = value
        self.valid = valid
    }
}

/// `PreviewParameterOption`.
public struct PreviewParameterOption: Codable, Hashable, Sendable {
    public var name: String
    public var description: String
    public var value: NullHCLString
    public var icon: String

    public init(name: String, description: String = "", value: NullHCLString, icon: String = "") {
        self.name = name
        self.description = description
        self.value = value
        self.icon = icon
    }
}

/// `PreviewParameterStyling`.
public struct PreviewParameterStyling: Codable, Hashable, Sendable {
    public var placeholder: String?
    public var disabled: Bool?
    /// A checkbox's label.
    public var label: String?
    public var maskInput: Bool?

    public init(placeholder: String? = nil, disabled: Bool? = nil, label: String? = nil, maskInput: Bool? = nil) {
        self.placeholder = placeholder
        self.disabled = disabled
        self.label = label
        self.maskInput = maskInput
    }

    enum CodingKeys: String, CodingKey {
        case placeholder, disabled, label
        case maskInput = "mask_input"
    }
}

/// `ResolveAutostartResponse`.
public struct ResolveAutostartResponse: Codable, Hashable, Sendable {
    public var parameterMismatch: Bool

    public init(parameterMismatch: Bool) {
        self.parameterMismatch = parameterMismatch
    }

    enum CodingKeys: String, CodingKey {
        case parameterMismatch = "parameter_mismatch"
    }
}
