import Foundation

// Mirrors codersdk/chats.go model types (reference/types/agents.ts
// lines 1134-1157, 1365-1402, 2151-2157, 3003-3007).

/// `OrganizationChatModelsResponse`: the org chat model config collection.
public struct OrganizationChatModelsResponse: Codable, Hashable, Sendable {
    public var models: [ChatModel]
    public var providers: [ChatModelProviderDescriptor]
    public var unsupportedProviders: [ChatUnsupportedProvider]

    enum CodingKeys: String, CodingKey {
        case models, providers
        case unsupportedProviders = "unsupported_providers"
    }
}

/// `ChatModel`: an org-scoped model configuration.
public struct ChatModel: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var organizationID: String
    public var aiProviderID: String
    public var model: String
    public var displayName: String
    public var enabled: Bool
    public var isDefault: Bool
    public var contextLimit: Int
    public var compressionThreshold: Int
    public var modelConfig: JSONValue?
    public var reasoningEfforts: [String]?
    public var defaultReasoningEffort: String?
    public var computerUseProvider: ChatComputerUseProvider?
    public var createdAt: Timestamp
    public var updatedAt: Timestamp

    enum CodingKeys: String, CodingKey {
        case id
        case organizationID = "organization_id"
        case aiProviderID = "ai_provider_id"
        case model
        case displayName = "display_name"
        case enabled
        case isDefault = "is_default"
        case contextLimit = "context_limit"
        case compressionThreshold = "compression_threshold"
        case modelConfig = "model_config"
        case reasoningEfforts = "reasoning_efforts"
        case defaultReasoningEffort = "default_reasoning_effort"
        case computerUseProvider = "computer_use_provider"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

/// `ChatComputerUseProvider`: the computer use tool Coder sends for a model.
public enum ChatComputerUseProvider: WireEnum {
    case anthropic
    case openai
    case openaiCompat
    case unknown(String)

    public static let knownCases: [ChatComputerUseProvider] = [.anthropic, .openai, .openaiCompat]

    public var rawValue: String {
        switch self {
        case .anthropic: "anthropic"
        case .openai: "openai"
        case .openaiCompat: "openai-compat"
        case .unknown(let value): value
        }
    }
}

/// `ChatModelProviderDescriptor`: the capability metadata for one provider
/// that the Models UI needs; key material, base URLs and headers are never
/// exposed.
public struct ChatModelProviderDescriptor: Codable, Hashable, Sendable {
    public var id: String
    public var type: String
    public var displayName: String
    public var icon: String
    public var enabled: Bool
    public var hasAPIKey: Bool
    public var hasUserAPIKey: Bool
    public var hasEffectiveAPIKey: Bool
    public var allowUserAPIKey: Bool
    public var available: Bool
    public var unavailableReason: ChatModelProviderUnavailableReason?

    enum CodingKeys: String, CodingKey {
        case id, type
        case displayName = "display_name"
        case icon, enabled
        case hasAPIKey = "has_api_key"
        case hasUserAPIKey = "has_user_api_key"
        case hasEffectiveAPIKey = "has_effective_api_key"
        case allowUserAPIKey = "allow_user_api_key"
        case available
        case unavailableReason = "unavailable_reason"
    }
}

/// `ChatModelProviderUnavailableReason`. An unknown value keeps the wire
/// string so a new reason still renders instead of failing to decode.
public enum ChatModelProviderUnavailableReason: WireEnum {
    case fetchFailed
    case missingAPIKey
    case userAPIKeyRequired
    case unknown(String)

    public static let knownCases: [ChatModelProviderUnavailableReason] = [
        .fetchFailed, .missingAPIKey, .userAPIKeyRequired,
    ]

    public var rawValue: String {
        switch self {
        case .fetchFailed: "fetch_failed"
        case .missingAPIKey: "missing_api_key"
        case .userAPIKeyRequired: "user_api_key_required"
        case .unknown(let value): value
        }
    }
}

/// `ChatUnsupportedProvider`: a configured provider the Agents harness cannot
/// use.
public struct ChatUnsupportedProvider: Codable, Hashable, Sendable {
    public var provider: String
    public var displayName: String

    enum CodingKeys: String, CodingKey {
        case provider
        case displayName = "display_name"
    }
}