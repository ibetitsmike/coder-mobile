import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// The "Agents" section: personal model overrides for root, general and
/// explore agents (docs/06 section 9.2,
/// `AgentSettingsUserAgentsPage(View).tsx`, `PersonalModelOverrideRow.tsx`).
@MainActor
@Observable
public final class ModelOverridesModel {
    public typealias Context = ChatPersonalModelOverrideContext

    /// One row's form values (`PersonalOverrideFormValues`).
    public struct Values: Equatable, Sendable {
        public var mode: ChatPersonalModelOverrideMode
        public var modelConfigID: String
        public var reasoningEffort: String
    }

    public static let contexts: [Context] = [.root, .general, .explore]

    public let cache: QueryCache
    @ObservationIgnored let service: AgentSettingsService
    public var toast: CoderToast?
    /// Nil follows the default organization, else the first.
    public private(set) var selectedOrganizationID: String?
    /// Rows the user changed and has not saved. A row without a draft
    /// follows the server (`enableReinitialize: !hasDraft`).
    public private(set) var drafts: [Context: Values] = [:]
    /// One mutation serves every row, so a save disables all of them.
    public private(set) var isSaving = false

    @ObservationIgnored private let queries: QueryObservations

    public init(cache: QueryCache, service: AgentSettingsService) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
    }

    public func start() {
        guard let organizationID = selectedOrganization?.id else { return }
        let overrides = service.personalOverrides
        queries.observe(QueryDefinition(key: .userChatPersonalModelOverrides(organizationID: organizationID)) {
            try await overrides(organizationID)
        })
        let models = service.chatModels
        queries.observe(QueryDefinition(key: .organizationChatModels(organizationID: organizationID)) {
            try await models(organizationID)
        })
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    // MARK: Organization

    public var organizations: [Organization] { cache.data(.organizations, as: [Organization].self) ?? [] }

    /// `selectModelOrganization` (`organizationModels.tsx:58-77`).
    public var selectedOrganization: Organization? {
        organizations.first { $0.id == selectedOrganizationID }
            ?? organizations.first(where: \.isDefault)
            ?? organizations.first
    }

    public var showsOrganizationPicker: Bool { organizations.count > 1 && selectedOrganization != nil }

    public func label(_ organization: Organization) -> String {
        AgentSettingsModel.organizationLabel(organization, among: organizations)
    }

    /// The web remounts the view per organization, which drops drafts.
    public func selectOrganization(_ id: String) {
        guard id != selectedOrganization?.id else { return }
        selectedOrganizationID = id
        drafts = [:]
        start()
    }

    // MARK: Data

    private var overridesKey: QueryKey? {
        selectedOrganization.map { .userChatPersonalModelOverrides(organizationID: $0.id) }
    }

    private var modelsKey: QueryKey? {
        selectedOrganization.map { .organizationChatModels(organizationID: $0.id) }
    }

    public var overrides: UserChatPersonalModelOverridesResponse? {
        overridesKey.flatMap { cache.data($0, as: UserChatPersonalModelOverridesResponse.self) }
    }

    private var catalog: OrganizationChatModelsResponse? {
        modelsKey.flatMap { cache.data($0, as: OrganizationChatModelsResponse.self) }
    }

    public var models: [ChatModel] { catalog?.models ?? [] }

    public var modelOptions: [ModelSelectorOption] {
        guard let organization = selectedOrganization else { return [] }
        return CoderModels.modelOptions(from: catalog, organizationID: organization.id)
    }

    public var overridesError: (any Error)? {
        guard let key = overridesKey, overrides == nil else { return nil }
        return cache.state(key).error
    }

    public var modelsError: (any Error)? {
        guard let key = modelsKey, catalog == nil else { return nil }
        return cache.state(key).error
    }

    public var isRetryingOverrides: Bool { overridesKey.map { cache.state($0).isFetching } ?? false }

    public func retryOverrides() {
        guard let key = overridesKey else { return }
        cache.invalidate(.key(key))
    }

    /// No data and no error yet for either query.
    public var isLoading: Bool {
        guard let overridesKey, let modelsKey else { return false }
        let overridesPending = overrides == nil && cache.state(overridesKey).error == nil
        let modelsPending = catalog == nil && cache.state(modelsKey).error == nil
        return overridesPending || modelsPending
    }

    // MARK: Notices

    public var overridesEnabled: Bool { overrides?.enabled ?? true }

    public var showsNoOrganizationNotice: Bool { selectedOrganization == nil }

    public var showsNoModelsNotice: Bool {
        selectedOrganization != nil && !isLoading && modelsError == nil && modelOptions.isEmpty
    }

    /// The page disables every row while loading, when overrides are off, or
    /// without an organization.
    private var isPageDisabled: Bool { isLoading || !overridesEnabled || selectedOrganization == nil }

    // MARK: Rows

    public func savedOverride(_ context: Context) -> ChatPersonalModelOverride? {
        switch context {
        case .root: overrides?.root
        case .general: overrides?.general
        case .explore: overrides?.explore
        case .unknown: nil
        }
    }

    /// `toFormValues`.
    public func savedValues(_ context: Context) -> Values {
        guard let saved = savedOverride(context) else {
            return Values(mode: Self.defaultMode(context), modelConfigID: "", reasoningEffort: "")
        }
        let isModel = saved.mode == .model
        return Values(
            mode: saved.mode,
            modelConfigID: isModel ? saved.modelConfigID : "",
            reasoningEffort: isModel ? saved.reasoningEffort ?? "" : ""
        )
    }

    public func values(_ context: Context) -> Values { drafts[context] ?? savedValues(context) }

    static func defaultMode(_ context: Context) -> ChatPersonalModelOverrideMode {
        context == .root ? .chatDefault : .deploymentDefault
    }

    /// `getDefaultModeOptions`, shown under "Defaults" before the models.
    public func defaultOptions(_ context: Context) -> [ModelSelectorOption] {
        let modes: [ChatPersonalModelOverrideMode] = context == .root ? [.chatDefault] : [.deploymentDefault, .chatDefault]
        return modes.map { mode in
            let text = mode == .deploymentDefault
                ? L10n.format("agents.option.organizationDefault", deploymentDefaultDescription(context))
                : L10n.format("agents.option.chatDefault", chatDefaultDescription(context))
            return ModelSelectorOption(
                id: mode.rawValue,
                provider: "defaults",
                providerID: "defaults",
                providerLabel: L10n.string("agents.option.defaults"),
                model: mode.rawValue,
                displayName: text
            )
        }
    }

    /// `getChatDefaultDescription`.
    private func chatDefaultDescription(_ context: Context) -> String {
        guard context == .root else { return L10n.string("agents.option.currentChatModel") }
        return models.first { $0.isDefault }.map { CoderModels.modelLabel($0) } ?? L10n.string("agents.option.modelDefinitionDefault")
    }

    /// `getDeploymentDefaultDescription`.
    private func deploymentDefaultDescription(_ context: Context) -> String {
        let deploymentDefault: ChatModelOverrideResponse? = switch context {
        case .general: overrides?.deploymentDefaults.general
        case .explore: overrides?.deploymentDefaults.explore
        default: nil
        }
        guard let deploymentDefault else { return L10n.string("agents.option.loadingOrganizationDefault") }
        let modelID = deploymentDefault.modelConfigID.trimmingCharacters(in: .whitespacesAndNewlines)
        if modelID.isEmpty { return L10n.string("agents.option.chatDefaultFallback") }
        return modelLabel(id: modelID) ?? L10n.format("agents.unavailableModel", modelID)
    }

    private func modelLabel(id: String) -> String? {
        models.first { $0.id == id }.map { CoderModels.modelLabel($0) }
    }

    /// The picker value: the model ID in `model` mode, else the mode.
    public func selection(_ context: Context) -> String {
        let values = values(context)
        return values.mode == .model ? values.modelConfigID : values.mode.rawValue
    }

    public func selectedOption(_ context: Context) -> ModelSelectorOption? {
        let id = selection(context)
        return (defaultOptions(context) + modelOptions).first { $0.id == id }
    }

    /// The effort shown for the selected model, if it offers any.
    public func reasoningEffort(_ context: Context) -> String? {
        let values = values(context)
        guard values.mode == .model, let option = modelOptions.first(where: { $0.id == values.modelConfigID }) else { return nil }
        return pickReasoningEffort(values.reasoningEffort, efforts: option.reasoningEfforts ?? [], defaultValue: option.reasoningEffortDefault)
    }

    public func reasoningEfforts(_ context: Context) -> [String] {
        let values = values(context)
        guard values.mode == .model else { return [] }
        return modelOptions.first { $0.id == values.modelConfigID }?.reasoningEfforts ?? []
    }

    public func select(_ context: Context, _ value: String) {
        let mode = ChatPersonalModelOverrideMode(rawValue: value)
        if mode == .chatDefault || mode == .deploymentDefault {
            change(context, Values(mode: mode, modelConfigID: "", reasoningEffort: ""))
            return
        }
        let option = modelOptions.first { $0.id == value }
        let effort = option.flatMap {
            pickReasoningEffort(nil, efforts: $0.reasoningEfforts ?? [], defaultValue: $0.reasoningEffortDefault)
        }
        change(context, Values(mode: .model, modelConfigID: value, reasoningEffort: effort ?? ""))
    }

    public func selectEffort(_ context: Context, _ effort: String) {
        var values = values(context)
        values.reasoningEffort = effort
        change(context, values)
    }

    private func change(_ context: Context, _ values: Values) {
        drafts[context] = values == savedValues(context) ? nil : values
    }

    /// `isFormDisabled`.
    public func isDisabled(_ context: Context) -> Bool {
        isPageDisabled || isSaving || savedOverride(context) == nil
    }

    /// `canSaveSelection`: changed, and in `model` mode a model that is
    /// still an option.
    public func canSave(_ context: Context) -> Bool {
        guard !isDisabled(context), drafts[context] != nil else { return false }
        let values = values(context)
        guard values.mode == .model else { return true }
        return !values.modelConfigID.trimmingCharacters(in: .whitespaces).isEmpty && !isUnavailableSelection(context)
    }

    private func isUnavailableSelection(_ context: Context) -> Bool {
        let values = values(context)
        return values.mode == .model
            && !values.modelConfigID.trimmingCharacters(in: .whitespaces).isEmpty
            && !modelOptions.contains { $0.id == values.modelConfigID }
    }

    /// The picker's text when nothing in the list matches.
    public func placeholder(_ context: Context) -> String {
        if showsInvalidRootDeploymentDefault(context) { return L10n.string("agents.invalidOrganizationDefault") }
        if isUnavailableSelection(context) {
            let id = values(context).modelConfigID
            return modelLabel(id: id).map { L10n.format("agents.unavailableLabel", $0) }
                ?? L10n.format("agents.unavailableModel", id)
        }
        return L10n.string("agents.select")
    }

    public func showsInvalidRootDeploymentDefault(_ context: Context) -> Bool {
        context == .root && savedOverride(context)?.mode == .deploymentDefault
    }

    public func showsUnavailableSavedModel(_ context: Context) -> Bool {
        guard let saved = savedOverride(context), saved.mode == .model, saved.isSet,
              !saved.modelConfigID.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return !modelOptions.contains { $0.id == saved.modelConfigID }
    }

    public func showsLoadingModels(_ context: Context) -> Bool { isLoading && modelOptions.isEmpty }

    // MARK: Save

    /// `toUpdateRequest`.
    static func request(_ values: Values) -> UpdateUserChatPersonalModelOverrideRequest {
        guard values.mode == .model else {
            return UpdateUserChatPersonalModelOverrideRequest(mode: values.mode, modelConfigID: "")
        }
        return UpdateUserChatPersonalModelOverrideRequest(
            mode: .model,
            modelConfigID: values.modelConfigID,
            reasoningEffort: values.reasoningEffort.isEmpty ? nil : values.reasoningEffort
        )
    }

    public func save(_ context: Context) async {
        guard canSave(context), let organization = selectedOrganization else { return }
        let values = values(context)
        let request = Self.request(values)
        let key = QueryKey.userChatPersonalModelOverrides(organizationID: organization.id)
        isSaving = true
        defer { isSaving = false }
        do {
            try await service.updatePersonalOverride(organization.id, context, request)
            // Keep the confirmed save even if the refetch fails
            // (`queries/chats.ts:2848-2864`).
            cache.setData(key, as: UserChatPersonalModelOverridesResponse.self) { current in
                current.map { Self.applying(request, context: context, to: $0) }
            }
            cache.invalidate(.key(key))
            if selectedOrganization?.id == organization.id { drafts[context] = nil }
            toast = CoderToast(style: .success, text: toastText(context, organization: organization, success: true))
        } catch {
            let fallback = toastText(context, organization: organization, success: false)
            let apiError = error as? APIError
            toast = CoderToast(style: .error, text: apiError?.message ?? fallback, description: apiError?.detail)
        }
    }

    static func applying(
        _ request: UpdateUserChatPersonalModelOverrideRequest,
        context: Context,
        to response: UserChatPersonalModelOverridesResponse
    ) -> UserChatPersonalModelOverridesResponse {
        var response = response
        let saved = ChatPersonalModelOverride(
            context: context,
            mode: request.mode,
            modelConfigID: request.modelConfigID,
            reasoningEffort: request.reasoningEffort,
            isSet: true
        )
        switch context {
        case .root: response.root = saved
        case .general: response.general = saved
        case .explore: response.explore = saved
        case .unknown: break
        }
        return response
    }

    /// `overrideSaveToast` (`AgentSettingsUserAgentsPage.tsx:23-50`).
    func toastText(_ context: Context, organization: Organization, success: Bool) -> String {
        let title = Self.title(context)
        guard organizations.count > 1 else {
            return success ? L10n.format("agents.saved", title) : L10n.format("agents.saveFailed", title)
        }
        let label = label(organization)
        return success ? L10n.format("agents.savedInOrganization", title, label) : L10n.format("agents.saveFailedInOrganization", title, label)
    }

    /// `PERSONAL_OVERRIDE_COPY`.
    public static func title(_ context: Context) -> String {
        switch context {
        case .root: L10n.string("agents.root.title")
        case .general: L10n.string("agents.general.title")
        case .explore: L10n.string("agents.explore.title")
        case .unknown(let raw): raw
        }
    }

    public static func description(_ context: Context) -> String {
        switch context {
        case .root: L10n.string("agents.root.description")
        case .general: L10n.string("agents.general.description")
        case .explore: L10n.string("agents.explore.description")
        case .unknown: ""
        }
    }
}
