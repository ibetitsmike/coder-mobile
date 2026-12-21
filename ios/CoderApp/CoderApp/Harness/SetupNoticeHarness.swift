#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// The composer's setup notice for members and admins: no models, no
/// provider, unsupported providers only, and a disabled AI Gateway.
@MainActor
enum SetupNoticeHarness {
    static func screen(_ id: String) -> AnyView? {
        let now = Date()
        let empty = catalog()
        switch id {
        case "Debug-SetupNotice-Member":
            return conversation(models: empty, setup: .member)
        case "Debug-SetupNotice-Admin":
            return conversation(models: empty, setup: admin(providers: []))
        case "Debug-SetupNotice-AdminNoModel":
            return conversation(models: empty, setup: admin(providers: [anthropic]))
        case "Debug-SetupNotice-Unsupported":
            let unsupported = catalog(available: false, unsupported: [("copilot", "GitHub Copilot"), ("cursor", "Cursor")])
            return conversation(models: unsupported, setup: admin(providers: []))
        case "Debug-SetupNotice-GatewayDisabled":
            let disabled = Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: false)], hasLicense: true)
            return conversation(models: ConversationHarness.modelCatalog(now: now), setup: member(entitlements: disabled))
        case "Debug-Chat-GatewayDisabled":
            return gatewayChat { _ in false }
        case "Debug-Chat-GatewayRecovers":
            let enablesAt = now.addingTimeInterval(5)
            return gatewayChat { $0 >= enablesAt }
        case "Debug-SetupNotice-NewChat":
            return AnyView(HarnessNewChat(model: NewChatHarness.model(prompt: "", models: empty, setup: admin(providers: [anthropic]))))
        default:
            return nil
        }
    }

    private static func conversation(models: OrganizationChatModelsResponse, setup: AgentSetupService) -> AnyView {
        AnyView(HarnessConversation(
            model: ConversationHarness.model(queued: false, idle: true),
            composer: { ConversationHarness.composer(for: $0, models: models, setup: setup) }
        ))
    }

    /// A running turn whose stream would show the streamed text, behind
    /// entitlements that report the gateway enabled once `isEnabled` says so.
    /// The chat rereads them every 30 s and on returning to the foreground.
    private static func gatewayChat(isEnabled: @escaping @Sendable (Date) -> Bool) -> AnyView {
        let entitlements: @Sendable () async throws -> Entitlements = {
            Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: isEnabled(Date()))], hasLicense: true)
        }
        // One cache, as in the app, so the composer sees the reread.
        let cache = QueryCache()
        return AnyView(HarnessConversation(
            model: ConversationHarness.model(queued: false, entitlements: entitlements, cache: cache),
            composer: {
                ConversationHarness.composer(
                    for: $0, setup: AgentSetupService(
                        canConfigure: { false }, aiProviders: { [] }, entitlements: entitlements, deploymentURL: deploymentURL
                    ),
                    cache: cache
                )
            }
        ))
    }

    private static let deploymentURL = URL(string: "https://coder.example.com")!
    private static let providerID = "6f1c2a0e-0000-4000-8000-0000000000d0"
    private static let anthropic = AIProvider(id: providerID, type: "anthropic", name: "anthropic", displayName: "Anthropic", enabled: true)

    private static func admin(providers: [AIProvider]) -> AgentSetupService {
        AgentSetupService(canConfigure: { true }, aiProviders: { providers }, entitlements: nil, deploymentURL: deploymentURL)
    }

    private static func member(entitlements: Entitlements) -> AgentSetupService {
        AgentSetupService(canConfigure: { false }, aiProviders: { [] }, entitlements: { entitlements }, deploymentURL: deploymentURL)
    }

    /// The catalog's Anthropic provider without models; `available: false`
    /// leaves it unconfigured.
    private static func catalog(available: Bool = true, unsupported: [(String, String)] = []) -> OrganizationChatModelsResponse {
        AgentsHarness.decode(OrganizationChatModelsResponse.self, [
            "models": [],
            "providers": [[
                "id": providerID, "type": "anthropic", "display_name": "Anthropic", "icon": "", "enabled": available,
                "has_api_key": available, "has_user_api_key": false, "has_effective_api_key": available,
                "allow_user_api_key": false, "available": available,
            ]],
            "unsupported_providers": unsupported.map { ["provider": $0.0, "display_name": $0.1] },
        ])
    }
}
#endif
