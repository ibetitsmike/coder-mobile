import Foundation

// Mirrors the string unions in codersdk workspace files
// (reference/types/workspaces.ts).

public enum WorkspaceStatus: WireEnum {
    case canceled
    case canceling
    case deleted
    case deleting
    case failed
    case pending
    case running
    case starting
    case stopped
    case stopping
    case unknown(String)

    public static let knownCases: [WorkspaceStatus] = [
        .canceled, .canceling, .deleted, .deleting, .failed,
        .pending, .running, .starting, .stopped, .stopping,
    ]

    public var rawValue: String {
        switch self {
        case .canceled: "canceled"
        case .canceling: "canceling"
        case .deleted: "deleted"
        case .deleting: "deleting"
        case .failed: "failed"
        case .pending: "pending"
        case .running: "running"
        case .starting: "starting"
        case .stopped: "stopped"
        case .stopping: "stopping"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceTransition: WireEnum {
    case delete
    case start
    case stop
    case unknown(String)

    public static let knownCases: [WorkspaceTransition] = [.delete, .start, .stop]

    public var rawValue: String {
        switch self {
        case .delete: "delete"
        case .start: "start"
        case .stop: "stop"
        case .unknown(let value): value
        }
    }
}

public enum BuildReason: WireEnum {
    case autodelete
    case autostart
    case autostop
    case cli
    case dashboard
    case dormancy
    case initiator
    case jetbrainsConnection
    case sshConnection
    case vscodeConnection
    case unknown(String)

    public static let knownCases: [BuildReason] = [
        .autodelete, .autostart, .autostop, .cli, .dashboard, .dormancy,
        .initiator, .jetbrainsConnection, .sshConnection, .vscodeConnection,
    ]

    public var rawValue: String {
        switch self {
        case .autodelete: "autodelete"
        case .autostart: "autostart"
        case .autostop: "autostop"
        case .cli: "cli"
        case .dashboard: "dashboard"
        case .dormancy: "dormancy"
        case .initiator: "initiator"
        case .jetbrainsConnection: "jetbrains_connection"
        case .sshConnection: "ssh_connection"
        case .vscodeConnection: "vscode_connection"
        case .unknown(let value): value
        }
    }
}

/// `ProvisionerLogLevel`: the only value the wire allows today.
public enum ProvisionerLogLevel: WireEnum {
    case debug
    case unknown(String)

    public static let knownCases: [ProvisionerLogLevel] = [.debug]

    public var rawValue: String {
        switch self {
        case .debug: "debug"
        case .unknown(let value): value
        }
    }
}

/// `CreateWorkspaceBuildReason`.
public enum CreateWorkspaceBuildReason: WireEnum {
    case cli
    case dashboard
    case jetbrainsConnection
    case sshConnection
    case vscodeConnection
    case unknown(String)

    public static let knownCases: [CreateWorkspaceBuildReason] = [
        .cli, .dashboard, .jetbrainsConnection, .sshConnection, .vscodeConnection,
    ]

    public var rawValue: String {
        switch self {
        case .cli: "cli"
        case .dashboard: "dashboard"
        case .jetbrainsConnection: "jetbrains_connection"
        case .sshConnection: "ssh_connection"
        case .vscodeConnection: "vscode_connection"
        case .unknown(let value): value
        }
    }
}

/// `ProvisionerJobStatus`. The wire value "unknown" maps to `unknownStatus`,
/// because `unknown(String)` is this protocol's fallback for new values.
public enum ProvisionerJobStatus: WireEnum {
    case canceled
    case canceling
    case failed
    case pending
    case running
    case succeeded
    case unknownStatus
    case unknown(String)

    public static let knownCases: [ProvisionerJobStatus] = [
        .canceled, .canceling, .failed, .pending, .running, .succeeded, .unknownStatus,
    ]

    public var rawValue: String {
        switch self {
        case .canceled: "canceled"
        case .canceling: "canceling"
        case .failed: "failed"
        case .pending: "pending"
        case .running: "running"
        case .succeeded: "succeeded"
        case .unknownStatus: "unknown"
        case .unknown(let value): value
        }
    }
}

public enum ProvisionerJobType: WireEnum {
    case templateVersionDryRun
    case templateVersionImport
    case workspaceBuild
    case unknown(String)

    public static let knownCases: [ProvisionerJobType] = [
        .templateVersionDryRun, .templateVersionImport, .workspaceBuild,
    ]

    public var rawValue: String {
        switch self {
        case .templateVersionDryRun: "template_version_dry_run"
        case .templateVersionImport: "template_version_import"
        case .workspaceBuild: "workspace_build"
        case .unknown(let value): value
        }
    }
}

public enum JobErrorCode: WireEnum {
    case insufficientQuota
    case missingTemplateParameter
    case requiredTemplateVariables
    case unknown(String)

    public static let knownCases: [JobErrorCode] = [
        .insufficientQuota, .missingTemplateParameter, .requiredTemplateVariables,
    ]

    public var rawValue: String {
        switch self {
        case .insufficientQuota: "INSUFFICIENT_QUOTA"
        case .missingTemplateParameter: "MISSING_TEMPLATE_PARAMETER"
        case .requiredTemplateVariables: "REQUIRED_TEMPLATE_VARIABLES"
        case .unknown(let value): value
        }
    }
}

public enum LogLevel: WireEnum {
    case debug
    case error
    case info
    case trace
    case warn
    case unknown(String)

    public static let knownCases: [LogLevel] = [.debug, .error, .info, .trace, .warn]

    public var rawValue: String {
        switch self {
        case .debug: "debug"
        case .error: "error"
        case .info: "info"
        case .trace: "trace"
        case .warn: "warn"
        case .unknown(let value): value
        }
    }
}

public enum LogSource: WireEnum {
    case provisioner
    case provisionerDaemon
    case unknown(String)

    public static let knownCases: [LogSource] = [.provisioner, .provisionerDaemon]

    public var rawValue: String {
        switch self {
        case .provisioner: "provisioner"
        case .provisionerDaemon: "provisioner_daemon"
        case .unknown(let value): value
        }
    }
}

public enum AgentSubsystem: WireEnum {
    case envbox
    case envbuilder
    case exectrace
    case unknown(String)

    public static let knownCases: [AgentSubsystem] = [.envbox, .envbuilder, .exectrace]

    public var rawValue: String {
        switch self {
        case .envbox: "envbox"
        case .envbuilder: "envbuilder"
        case .exectrace: "exectrace"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAgentStatus: WireEnum {
    case connected
    case connecting
    case disconnected
    case timeout
    case unknown(String)

    public static let knownCases: [WorkspaceAgentStatus] = [
        .connected, .connecting, .disconnected, .timeout,
    ]

    public var rawValue: String {
        switch self {
        case .connected: "connected"
        case .connecting: "connecting"
        case .disconnected: "disconnected"
        case .timeout: "timeout"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAgentLifecycle: WireEnum {
    case created
    case off
    case ready
    case shutdownError
    case shutdownTimeout
    case shuttingDown
    case startError
    case startTimeout
    case starting
    case unknown(String)

    public static let knownCases: [WorkspaceAgentLifecycle] = [
        .created, .off, .ready, .shutdownError, .shutdownTimeout,
        .shuttingDown, .startError, .startTimeout, .starting,
    ]

    public var rawValue: String {
        switch self {
        case .created: "created"
        case .off: "off"
        case .ready: "ready"
        case .shutdownError: "shutdown_error"
        case .shutdownTimeout: "shutdown_timeout"
        case .shuttingDown: "shutting_down"
        case .startError: "start_error"
        case .startTimeout: "start_timeout"
        case .starting: "starting"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAgentStartupScriptBehavior: WireEnum {
    case blocking
    case nonBlocking
    case unknown(String)

    public static let knownCases: [WorkspaceAgentStartupScriptBehavior] = [.blocking, .nonBlocking]

    public var rawValue: String {
        switch self {
        case .blocking: "blocking"
        case .nonBlocking: "non-blocking"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAgentScriptStatus: WireEnum {
    case canceled
    case exitFailure
    case ok
    case pipesLeftOpen
    case skipped
    case timedOut
    case unknown(String)

    public static let knownCases: [WorkspaceAgentScriptStatus] = [
        .canceled, .exitFailure, .ok, .pipesLeftOpen, .skipped, .timedOut,
    ]

    public var rawValue: String {
        switch self {
        case .canceled: "canceled"
        case .exitFailure: "exit_failure"
        case .ok: "ok"
        case .pipesLeftOpen: "pipes_left_open"
        case .skipped: "skipped"
        case .timedOut: "timed_out"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAgentScriptDependencyRequirement: WireEnum {
    case completion
    case success
    case unknown(String)

    public static let knownCases: [WorkspaceAgentScriptDependencyRequirement] = [.completion, .success]

    public var rawValue: String {
        switch self {
        case .completion: "completion"
        case .success: "success"
        case .unknown(let value): value
        }
    }
}

public enum DisplayApp: WireEnum {
    case portForwardingHelper
    case sshHelper
    case vscode
    case vscodeInsiders
    case webTerminal
    case unknown(String)

    public static let knownCases: [DisplayApp] = [
        .portForwardingHelper, .sshHelper, .vscode, .vscodeInsiders, .webTerminal,
    ]

    public var rawValue: String {
        switch self {
        case .portForwardingHelper: "port_forwarding_helper"
        case .sshHelper: "ssh_helper"
        case .vscode: "vscode"
        case .vscodeInsiders: "vscode_insiders"
        case .webTerminal: "web_terminal"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAgentPortShareLevel: WireEnum {
    case authenticated
    case organization
    case owner
    case `public`
    case unknown(String)

    public static let knownCases: [WorkspaceAgentPortShareLevel] = [
        .authenticated, .organization, .owner, .`public`,
    ]

    public var rawValue: String {
        switch self {
        case .authenticated: "authenticated"
        case .organization: "organization"
        case .owner: "owner"
        case .`public`: "public"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAgentPortShareProtocol: WireEnum {
    case http
    case https
    case unknown(String)

    public static let knownCases: [WorkspaceAgentPortShareProtocol] = [.http, .https]

    public var rawValue: String {
        switch self {
        case .http: "http"
        case .https: "https"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAppHealth: WireEnum {
    case disabled
    case healthy
    case initializing
    case unhealthy
    case unknown(String)

    public static let knownCases: [WorkspaceAppHealth] = [
        .disabled, .healthy, .initializing, .unhealthy,
    ]

    public var rawValue: String {
        switch self {
        case .disabled: "disabled"
        case .healthy: "healthy"
        case .initializing: "initializing"
        case .unhealthy: "unhealthy"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAppOpenIn: WireEnum {
    case slimWindow
    case tab
    case unknown(String)

    public static let knownCases: [WorkspaceAppOpenIn] = [.slimWindow, .tab]

    public var rawValue: String {
        switch self {
        case .slimWindow: "slim-window"
        case .tab: "tab"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAppSharingLevel: WireEnum {
    case authenticated
    case organization
    case owner
    case `public`
    case unknown(String)

    public static let knownCases: [WorkspaceAppSharingLevel] = [
        .authenticated, .organization, .owner, .`public`,
    ]

    public var rawValue: String {
        switch self {
        case .authenticated: "authenticated"
        case .organization: "organization"
        case .owner: "owner"
        case .`public`: "public"
        case .unknown(let value): value
        }
    }
}

public enum WorkspaceAppStatusState: WireEnum {
    case complete
    case failure
    case idle
    case working
    case unknown(String)

    public static let knownCases: [WorkspaceAppStatusState] = [.complete, .failure, .idle, .working]

    public var rawValue: String {
        switch self {
        case .complete: "complete"
        case .failure: "failure"
        case .idle: "idle"
        case .working: "working"
        case .unknown(let value): value
        }
    }
}

public enum AutomaticUpdates: WireEnum {
    case always
    case never
    case unknown(String)

    public static let knownCases: [AutomaticUpdates] = [.always, .never]

    public var rawValue: String {
        switch self {
        case .always: "always"
        case .never: "never"
        case .unknown(let value): value
        }
    }
}

public enum SharedWorkspaceActorType: WireEnum {
    case group
    case user
    case unknown(String)

    public static let knownCases: [SharedWorkspaceActorType] = [.group, .user]

    public var rawValue: String {
        switch self {
        case .group: "group"
        case .user: "user"
        case .unknown(let value): value
        }
    }
}

/// `WorkspaceRole`. The empty string maps to `.none`.
public enum WorkspaceRole: WireEnum {
    case admin
    case none
    case use
    case unknown(String)

    public static let knownCases: [WorkspaceRole] = [.admin, .none, .use]

    public var rawValue: String {
        switch self {
        case .admin: "admin"
        case .none: ""
        case .use: "use"
        case .unknown(let value): value
        }
    }
}