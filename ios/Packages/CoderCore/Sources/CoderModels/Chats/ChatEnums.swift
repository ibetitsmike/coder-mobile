import Foundation

// Mirrors the string unions in codersdk/chats.go (reference/types/agents.ts).

/// `ChatStatus`. An unknown value is treated as `waiting` for display, as the
/// web does (docs/09, Status vocabulary).
public enum ChatStatus: WireEnum {
    case error
    case interrupting
    case paused
    case requiresAction
    case running
    case waiting
    case unknown(String)

    public static let knownCases: [ChatStatus] = [.error, .interrupting, .paused, .requiresAction, .running, .waiting]

    public var rawValue: String {
        switch self {
        case .error: "error"
        case .interrupting: "interrupting"
        case .paused: "paused"
        case .requiresAction: "requires_action"
        case .running: "running"
        case .waiting: "waiting"
        case .unknown(let value): value
        }
    }
}

public enum ChatTitleSource: WireEnum {
    case fallback
    case generated
    case user
    case unknown(String)

    public static let knownCases: [ChatTitleSource] = [.fallback, .generated, .user]

    public var rawValue: String {
        switch self {
        case .fallback: "fallback"
        case .generated: "generated"
        case .user: "user"
        case .unknown(let value): value
        }
    }
}

public enum ChatPlanMode: WireEnum {
    case plan
    case unknown(String)

    public static let knownCases: [ChatPlanMode] = [.plan]

    public var rawValue: String {
        switch self {
        case .plan: "plan"
        case .unknown(let value): value
        }
    }
}

public enum ChatClientType: WireEnum {
    case api
    case ui
    case unknown(String)

    public static let knownCases: [ChatClientType] = [.api, .ui]

    public var rawValue: String {
        switch self {
        case .api: "api"
        case .ui: "ui"
        case .unknown(let value): value
        }
    }
}

public enum ChatErrorKind: WireEnum {
    case auth
    case config
    case contentFilter
    case generic
    case hookDenied
    case hookDispatchFailed
    case missingKey
    case overloaded
    case providerDisabled
    case rateLimit
    case streamSilenceTimeout
    case timeout
    case usageLimit
    case unknown(String)

    public static let knownCases: [ChatErrorKind] = [
        .auth, .config, .contentFilter, .generic, .hookDenied, .hookDispatchFailed, .missingKey,
        .overloaded, .providerDisabled, .rateLimit, .streamSilenceTimeout, .timeout, .usageLimit,
    ]

    public var rawValue: String {
        switch self {
        case .auth: "auth"
        case .config: "config"
        case .contentFilter: "content_filter"
        case .generic: "generic"
        case .hookDenied: "hook_denied"
        case .hookDispatchFailed: "hook_dispatch_failed"
        case .missingKey: "missing_key"
        case .overloaded: "overloaded"
        case .providerDisabled: "provider_disabled"
        case .rateLimit: "rate_limit"
        case .streamSilenceTimeout: "stream_silence_timeout"
        case .timeout: "timeout"
        case .usageLimit: "usage_limit"
        case .unknown(let value): value
        }
    }
}

public enum ChatContextResourceKind: WireEnum {
    case acpHarness
    case instructionFile
    case mcpConfig
    case mcpServer
    case skill
    case unknown(String)

    public static let knownCases: [ChatContextResourceKind] = [.acpHarness, .instructionFile, .mcpConfig, .mcpServer, .skill]

    public var rawValue: String {
        switch self {
        case .acpHarness: "acp_harness"
        case .instructionFile: "instruction_file"
        case .mcpConfig: "mcp_config"
        case .mcpServer: "mcp_server"
        case .skill: "skill"
        case .unknown(let value): value
        }
    }
}

public enum ChatContextResourceStatus: WireEnum {
    case excluded
    case invalid
    case ok
    case oversize
    case unreadable
    case unknown(String)

    public static let knownCases: [ChatContextResourceStatus] = [.excluded, .invalid, .ok, .oversize, .unreadable]

    public var rawValue: String {
        switch self {
        case .excluded: "excluded"
        case .invalid: "invalid"
        case .ok: "ok"
        case .oversize: "oversize"
        case .unreadable: "unreadable"
        case .unknown(let value): value
        }
    }
}
