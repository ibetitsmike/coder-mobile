#if DEBUG
import CoderAPI
import ConversationFeature
import DesignKit
import SwiftUI

/// The open chat's model notices and the API keys help
/// (`AgentChatPage.tsx:461-478`, `AgentChatPageView.tsx:624-643`,
/// `ModelSelectorHelp.tsx:10-37`).
@MainActor
enum ModelNoticeHarness {
    nonisolated static let screenIDs = [
        "Debug-Model-Unavailable", "Debug-Model-UnavailableNoOptions", "Debug-Model-NoneUsable",
        "Debug-Model-CatalogError", "Debug-Model-UnavailableArchived", "Debug-NewChat-APIKeysHelp",
    ]

    /// A model config the catalog no longer lists.
    private static let removedModel: [String: Any] = ["last_model_config_id": "5c1b2f0e-0000-4000-8000-00000000d052"]

    static func screen(_ id: String) -> AnyView? {
        let now = Date()
        let userFixable = ConversationHarness.modelCatalog(now: now, unavailableReason: "user_api_key_required")
        let view: AnyView
        switch id {
        case "Debug-Model-Unavailable":
            view = AnyView(HarnessConversation(model: ConversationHarness.model(chatExtra: removedModel)))
        case "Debug-Model-UnavailableNoOptions":
            view = AnyView(HarnessConversation(
                model: ConversationHarness.model(queued: false, idle: true, chatExtra: removedModel),
                composer: { ConversationHarness.composer(for: $0, models: userFixable) }
            ))
        case "Debug-Model-NoneUsable":
            view = AnyView(HarnessConversation(
                model: ConversationHarness.model(queued: false, idle: true, chatExtra: ["last_model_config_id": ""]),
                composer: {
                    ConversationHarness.composer(for: $0, models: ConversationHarness.modelCatalog(now: now, unavailableReason: "missing_api_key"))
                }
            ))
        case "Debug-Model-CatalogError":
            // `httpapi.ResourceForbiddenResponse`.
            let forbidden = APIError.http(
                status: 403,
                response: APIErrorResponse(
                    message: "Forbidden.",
                    detail: "You don't have permission to view this content. If you believe this is a mistake, please contact your administrator or try signing in with different credentials."
                ),
                body: nil
            )
            view = AnyView(HarnessConversation(
                model: ConversationHarness.model(queued: false, idle: true),
                composer: { ConversationHarness.composer(for: $0, modelsError: forbidden) }
            ).environment(\.openWorkspaces, OpenWorkspacesAction {}))
        case "Debug-Model-UnavailableArchived":
            var extra = removedModel
            extra["archived"] = true
            view = AnyView(HarnessConversation(model: ConversationHarness.model(queued: false, idle: true, chatExtra: extra)))
        case "Debug-NewChat-APIKeysHelp":
            view = AnyView(HarnessNewChat(model: NewChatHarness.model(prompt: "", models: userFixable)))
        default:
            return nil
        }
        return AnyView(view.environment(\.openAPIKeysSettings, OpenAPIKeysSettingsAction {}))
    }
}
#endif
