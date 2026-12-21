#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import SwiftUI

/// The composer brief's screens with its sample catalog: three Anthropic
/// models, one local model and nine behind an AI gateway.
@MainActor
enum ComposerBriefHarness {
    static let opusID = "6f1c2a0e-0000-4000-8000-00000000b001"
    static let haikuID = "6f1c2a0e-0000-4000-8000-00000000b002"
    static let localID = "6f1c2a0e-0000-4000-8000-00000000b003"
    static let kimiID = "6f1c2a0e-0000-4000-8000-00000000b004"
    static let qwenID = "6f1c2a0e-0000-4000-8000-00000000b005"

    private static let anthropic = "6f1c2a0e-0000-4000-8000-00000000c001"
    private static let local = "6f1c2a0e-0000-4000-8000-00000000c002"
    private static let gateway = "6f1c2a0e-0000-4000-8000-00000000c003"

    nonisolated static let screenIDs = [
        "Composer-Idle", "Composer-ModelSheet", "Composer-ModelSearch", "Composer-Typing",
        "Composer-Working", "Composer-Queued", "Composer-LongName", "Composer-NewChatLongName", "Composer-NoEffort", "Composer-PlanFirst", "Composer-Loading",
    ]

    @MainActor
    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Composer-Idle":
            return conversation()
        case "Composer-ModelSheet":
            UserDefaults.standard.register(defaults: ["CoderOpenModelPicker": "open"])
            return conversation()
        case "Composer-ModelSearch":
            UserDefaults.standard.register(defaults: ["CoderOpenModelPicker": "son"])
            return conversation(model: AgentsHarness.sonnetID, effort: "max")
        case "Composer-Typing":
            return conversation(text: "Assign Dana as the owner and tighten the nesting depth section before review.")
        case "Composer-Working":
            return conversation(idle: false)
        case "Composer-Queued":
            return conversation(idle: false, queued: true, text: "Compare against this version")
        case "Composer-LongName":
            return conversation(model: qwenID, effort: "medium")
        case "Composer-NewChatLongName":
            return AnyView(HarnessNewChat(models: ConversationHarness.modelCatalog(now: Date(), modelName: "Qwen3.8 235B A22B Instruct")))
        case "Composer-NoEffort":
            return conversation(model: localID, effort: nil, usage: ["input_tokens": 182_000, "output_tokens": 6_000, "context_limit": 200_000])
        case "Composer-PlanFirst":
            return conversation(model: kimiID, effort: "high", plan: true)
        case "Composer-Loading":
            return conversation(loadsCatalog: false)
        default:
            return nil
        }
    }

    static func conversation(
        model modelID: String = opusID,
        effort: String? = "xhigh",
        idle: Bool = true,
        queued: Bool = false,
        text: String = "",
        plan: Bool = false,
        usage: [String: Any] = ["input_tokens": 10_000, "output_tokens": 6_000, "context_limit": 200_000],
        loadsCatalog: Bool = true,
        models: OrganizationChatModelsResponse = catalog()
    ) -> AnyView {
        var extra: [String: Any] = ["last_model_config_id": modelID]
        if let effort { extra["last_reasoning_effort"] = effort }
        if plan { extra["plan_mode"] = "plan" }
        let drafts = DraftStorage.inMemory()
        drafts.write(RecentModels.key(userID: AgentsHarness.userID), [opusID, kimiID, localID].joined(separator: "\n"))
        let conversation = ConversationHarness.model(queued: queued, idle: idle, chatExtra: extra, usage: usage)
        return AnyView(HarnessConversation(model: conversation, composer: { conversation in
            let composer = ConversationHarness.composer(
                for: conversation,
                models: models,
                modelsNeverLoad: !loadsCatalog,
                drafts: drafts
            )
            composer.text = text
            return composer
        }))
    }

    static func catalog() -> OrganizationChatModelsResponse {
        let now = AgentsHarness.stamp(Date())
        func model(_ id: String, _ provider: String, _ name: String, efforts: [String]? = nil, effortDefault: String? = nil, isDefault: Bool = false) -> [String: Any] {
            var object: [String: Any] = [
                "id": id, "organization_id": AgentsHarness.organizationID, "ai_provider_id": provider,
                "model": name.lowercased().replacingOccurrences(of: " ", with: "-"), "display_name": name,
                "enabled": true, "is_default": isDefault, "context_limit": 200_000, "compression_threshold": 75,
                "created_at": now, "updated_at": now,
            ]
            if let efforts {
                object["reasoning_efforts"] = efforts
                object["model_config"] = ["reasoning_effort": ["default": effortDefault ?? efforts.last ?? ""]]
            }
            return object
        }
        func provider(_ id: String, _ type: String, _ name: String) -> [String: Any] {
            [
                "id": id, "type": type, "display_name": name, "icon": "", "enabled": true,
                "has_api_key": true, "has_user_api_key": false, "has_effective_api_key": true,
                "allow_user_api_key": false, "available": true,
            ]
        }
        let four = ["low", "medium", "high", "xhigh"]
        let gatewayModels = ["DeepSeek V5", "GLM-5.3", "GPT-6", "Llama 5 70B", "Mistral Large 4", "Muse 2", "Qwen 4 Coder"].enumerated().map { index, name in
            model(String(format: "6f1c2a0e-0000-4000-8000-00000000d%03d", index), gateway, name)
        }
        return AgentsHarness.decode(OrganizationChatModelsResponse.self, [
            "models": [
                model(haikuID, anthropic, "Haiku 5.5"),
                model(opusID, anthropic, "Opus 5.5", efforts: four, effortDefault: "high", isDefault: true),
                model(AgentsHarness.sonnetID, anthropic, "Sonnet 5.5", efforts: ["none", "minimal", "low", "medium", "high", "xhigh", "max"], effortDefault: "high"),
                model(localID, local, "Local-1 (all local)"),
                model(kimiID, gateway, "Kimi K3.1 Pro", efforts: ["low", "medium", "high"], effortDefault: "high"),
                model(qwenID, gateway, "Qwen3.8 235B A22B Instruct", efforts: ["low", "medium", "high"], effortDefault: "medium"),
            ] + gatewayModels,
            "providers": [
                provider(anthropic, "anthropic", "Anthropic"),
                provider(local, "openai-compat", "Local"),
                provider(gateway, "openai-compat", "AI Gateway"),
            ],
            "unsupported_providers": [],
        ])
    }
}
#endif
