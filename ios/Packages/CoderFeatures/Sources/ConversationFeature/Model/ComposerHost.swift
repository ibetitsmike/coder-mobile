import CoderAPI
import CoderModels
import QueryCache

/// What the conversation composer and the new chat page know about models and
/// sending beyond the "/" menu.
@MainActor
protocol ComposerHost: SlashMenuHost {
    var setup: AgentSetupModel { get }
    var isOffline: Bool { get }
    var modelCatalog: OrganizationChatModelsResponse? { get }
    var modelOptions: [ModelSelectorOption] { get }
    var selectedModel: ModelSelectorOption? { get }
}

extension ComposerHost {
    /// The notice above the composer; `modelCount` waits for the catalog
    /// (`AgentChatPage.tsx:234-247`, `AgentCreateForm.tsx:644-655`).
    var setupNotice: AgentSetupNotice? {
        guard !isOffline else { return nil }
        let catalog = modelCatalog
        return setup.notice(catalog: catalog, modelCount: catalog == nil ? nil : modelOptions.count)
    }

    /// `agent_chat_send_shortcut`, `modifier_enter` until it loads.
    var sendShortcut: AgentChatSendShortcut {
        effectiveSendShortcut(
            stored: cache.data(.preferenceSettings, as: UserPreferenceSettings.self)?.agentChatSendShortcut,
            isLoading: cache.state(.preferenceSettings).status == .pending
        )
    }

    /// The inline image budget of the selected model's provider.
    var imageBudgetBytes: Int { imageBudgetForProvider(selectedModel?.provider) }

    /// A send leaves failed uploads out. Of two notices the workspace files' stays.
    func warnAboutSkippedUploads(_ attachments: [ComposerAttachment]) {
        let failed = attachments.filter(\.isFailed)
        for (route, key) in [(ComposerAttachment.Route.chatFile, "composer.attachmentsSkipped"), (.workspace, "composer.workspaceFilesSkipped")] {
            let count = failed.filter { $0.route == route }.count
            if count > 0 { showNotice(L10n.format(count == 1 ? "\(key).one" : "\(key).other", count), style: .warning) }
        }
    }
}

func mediaTypes(of attachments: [ComposerAttachment]) -> [String: String] {
    Dictionary(attachments.compactMap { file in file.fileID.map { ($0, file.mediaType) } }, uniquingKeysWith: { first, _ in first })
}

/// A failed create or send as the chat shows it (`AgentCreateForm.tsx:952-980`,
/// `handleRequestError` in `AgentChatPage.tsx:530-553`).
func chatDetailError(_ error: any Error) -> ChatDetailError {
    let response: APIErrorResponse? = if let apiError = error as? APIError, case .http(_, let response, _) = apiError { response } else { nil }
    let kind: ChatErrorKind = switch response?.kind {
    case "hook_denied": .hookDenied
    case "hook_dispatch_failed": .hookDispatchFailed
    default: .generic
    }
    return ChatDetailError(
        message: errorMessage(error, fallback: L10n.string("composer.error.unexpected")),
        detail: nonEmpty(response?.detail?.trimmingCharacters(in: .whitespacesAndNewlines)),
        kind: kind
    )
}
