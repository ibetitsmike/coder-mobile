import CoderAPI
import CoderModels
import Foundation

extension ComposerModel {
    /// `modelsQuery.error`, shown under the top bar even beside earlier
    /// data (`AgentChatPageView.tsx:624-626`).
    public var modelCatalogError: ErrorAlertContent? {
        guard !isOffline, let organizationID,
              let error = cache.state(.organizationChatModels(organizationID: organizationID)).error else { return nil }
        return ErrorAlertContent(error)
    }

    /// `hasResolvedModelData` (`AgentChatPage.tsx:462-463`).
    private var hasResolvedModelData: Bool {
        !isModelCatalogLoading && modelCatalog != nil && modelCatalogError == nil
    }

    /// `unavailableModelNotice` (`AgentChatPage.tsx:464-478`).
    public var unavailableModelNotice: String? {
        guard !isOffline, hasResolvedModelData else { return nil }
        let options = modelOptions
        let isUserFixable = hasUserFixableProviders(modelCatalog)
        if isUnavailableHistoricalModelID(chat?.lastModelConfigID, options: options) {
            if !options.isEmpty { return L10n.string("model.notice.unavailable.selected") }
            return L10n.string(isUserFixable ? "model.notice.unavailable.apiKey" : "model.notice.unavailable.disabled")
        }
        guard options.isEmpty else { return nil }
        return L10n.string(isUserFixable ? "model.notice.none.apiKey" : "model.notice.none.disabled")
    }

    /// `getModelSelectorHelp` (`ModelSelectorHelp.tsx:10-37`).
    public var showsAPIKeysHelp: Bool {
        !isOffline && showsModelSelectorHelp(isLoading: isModelCatalogLoading, options: modelOptions, catalog: modelCatalog)
    }
}

/// `getModelSelectorHelp`'s rule: the catalog has models, none usable, and
/// a provider needs only the user's API key.
func showsModelSelectorHelp(isLoading: Bool, options: [ModelSelectorOption], catalog: OrganizationChatModelsResponse?) -> Bool {
    !isLoading && options.isEmpty && hasConfiguredModelsInCatalog(catalog) && hasUserFixableProviders(catalog)
}
