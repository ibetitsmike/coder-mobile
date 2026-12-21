#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import SettingsFeature
import SwiftUI

/// Model and provider names long enough to overflow every place that shows
/// one: a Bedrock inference profile ID with no spaces, a spaced name with
/// details in parentheses, and long provider names of both kinds.
@MainActor
enum LongModelNamesHarness {
    nonisolated static let screenIDs = [
        "Debug-LongModel-Composer", "Debug-LongModel-ComposerSpaced", "Debug-LongModel-Sheet",
        "Debug-LongModel-NewChat", "Debug-LongModel-Context", "Debug-LongModel-Settings", "Debug-LongModel-Secrets",
    ]

    static let unbroken = "us.anthropic.claude-sonnet-5-5-20261120-v2:0-thinking-1m-context"
    static let unbrokenSibling = "us.anthropic.claude-sonnet-5-5-20261120-v2:0-thinking-200k-context"
    static let spaced = "Qwen3.8 Coder 480B A35B Instruct Turbo (FP8, 1M context, EU West)"
    static let spacedProvider = "Amazon Bedrock (us-east-1 cross-region inference profile)"
    static let unbrokenProvider = "openai-compatible-internal-gateway-production-eu-west-2"

    private static let unbrokenID = "6f1c2a0e-0000-4000-8000-00000000e001"
    private static let spacedID = "6f1c2a0e-0000-4000-8000-00000000e002"
    private static let shortID = "6f1c2a0e-0000-4000-8000-00000000e003"
    private static let sibling = "6f1c2a0e-0000-4000-8000-00000000e004"
    private static let bedrock = "6f1c2a0e-0000-4000-8000-00000000e101"
    private static let gateway = "6f1c2a0e-0000-4000-8000-00000000e102"

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-LongModel-Composer":
            return ComposerBriefHarness.conversation(model: unbrokenID, effort: "xhigh", models: catalog())
        case "Debug-LongModel-ComposerSpaced":
            return ComposerBriefHarness.conversation(model: spacedID, effort: "medium", models: catalog())
        case "Debug-LongModel-Sheet":
            UserDefaults.standard.register(defaults: ["CoderOpenModelPicker": "open"])
            return ComposerBriefHarness.conversation(model: unbrokenID, effort: "xhigh", models: catalog())
        case "Debug-LongModel-NewChat":
            return AnyView(HarnessNewChat(models: ConversationHarness.modelCatalog(now: Date(), modelName: unbroken)))
        case "Debug-LongModel-Context":
            UserDefaults.standard.register(defaults: ["CoderContextSheet": "context"])
            return ConversationHarness.contextScreen(["dirty": false], modelName: unbroken)
        case "Debug-LongModel-Settings":
            return AnyView(HarnessSettings(section: .agents, service: settingsService()))
        case "Debug-LongModel-Secrets":
            return AnyView(HarnessSettings(section: .secrets, service: settingsService()))
        default:
            return nil
        }
    }

    private static func model(_ id: String, _ provider: String, _ name: String, efforts: [String]?, isDefault: Bool = false) -> [String: Any] {
        let now = AgentsHarness.stamp(Date())
        var object: [String: Any] = [
            "id": id, "organization_id": AgentsHarness.organizationID, "ai_provider_id": provider,
            "model": name.lowercased().replacingOccurrences(of: " ", with: "-"), "display_name": name,
            "enabled": true, "is_default": isDefault, "context_limit": 1_000_000, "compression_threshold": 75,
            "created_at": now, "updated_at": now,
        ]
        if let efforts {
            object["reasoning_efforts"] = efforts
            object["model_config"] = ["reasoning_effort": ["default": efforts.last ?? ""]]
        }
        return object
    }

    private static func provider(_ id: String, _ type: String, _ name: String) -> [String: Any] {
        [
            "id": id, "type": type, "display_name": name, "icon": "", "enabled": true,
            "has_api_key": true, "has_user_api_key": false, "has_effective_api_key": true,
            "allow_user_api_key": true, "available": true,
        ]
    }

    /// `ids`: the unbroken, the short and the spaced model's.
    static func catalog(
        ids: [String] = [unbrokenID, shortID, spacedID], bedrockID: String = bedrock, gatewayID: String = gateway
    ) -> OrganizationChatModelsResponse {
        AgentsHarness.decode(OrganizationChatModelsResponse.self, [
            "models": [
                model(ids[0], bedrockID, unbroken, efforts: ["low", "medium", "high", "xhigh"]),
                model(ids[1], bedrockID, "Haiku 5.5", efforts: nil, isDefault: true),
                model(ids[2], gatewayID, spaced, efforts: ["low", "medium", "high"]),
                model(sibling, bedrockID, unbrokenSibling, efforts: ["low", "medium", "high", "xhigh"]),
            ],
            "providers": [provider(bedrockID, "bedrock", spacedProvider), provider(gatewayID, "openai-compat", unbrokenProvider)],
            "unsupported_providers": [],
        ])
    }

    private static func settingsService() -> AgentSettingsService {
        func key(_ id: String, _ type: String, _ name: String) -> [String: Any] {
            [
                "provider": ["id": id, "type": type, "name": type, "display_name": name, "icon": "", "enabled": true, "deleted": false],
                "has_user_api_key": true, "has_provider_api_key": false, "byok_enabled": true,
            ]
        }
        let keys = AgentsHarness.decode([UserAIProviderKeyConfig].self, [
            key(SettingsHarness.anthropicID, "bedrock", spacedProvider),
            key(SettingsHarness.openAIID, "openai-compat", unbrokenProvider),
        ])
        return SettingsHarness.service(
            models: catalog(ids: SettingsHarness.modelIDs, bedrockID: SettingsHarness.anthropicID, gatewayID: SettingsHarness.openAIID),
            providerKeys: keys
        )
    }
}
#endif
