import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// "Secrets (API keys)" (docs/06 section 9.6). One panel per provider
/// config; a write refetches the key list and every organization's model list
/// (`queries/chats.ts:2954-2978`).
@MainActor
@Observable
public final class SecretsSettingsModel {
    public let cache: QueryCache
    @ObservationIgnored let service: AgentSettingsService
    public var toast: CoderToast?
    /// The unsent field contents per provider id.
    public private(set) var drafts: [String: String] = [:]
    /// Provider ids with a save or remove in flight.
    public private(set) var busy: Set<String> = []

    @ObservationIgnored private let queries: QueryObservations

    public init(cache: QueryCache, service: AgentSettingsService) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
    }

    public func start() {
        queries.observe(QueryDefinition(key: .userChatProviderConfigs, fetch: service.providerKeys))
        queries.observe(QueryDefinition(key: .organizations, fetch: service.organizations))
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    /// The "Enabled models" chips read every organization's model list, which
    /// can only be requested once the organizations are known
    /// (`AgentSettingsAPIKeysPage.tsx:8-12`).
    public func observeModelLists() {
        guard let organizations = cache.data(.organizations, as: [Organization].self) else { return }
        for organization in organizations {
            let organizationID = organization.id
            let fetch = service.chatModels
            queries.observe(QueryDefinition(key: .organizationChatModels(organizationID: organizationID)) {
                try await fetch(organizationID)
            })
        }
    }

    // MARK: Reads

    public var providers: [UserAIProviderKeyConfig]? { cache.data(.userChatProviderConfigs, as: [UserAIProviderKeyConfig].self) }
    public var providersState: QueryState { cache.state(.userChatProviderConfigs) }
    public var providersError: (any Error)? { providers == nil ? providersState.error : nil }

    public func retryProviders() { cache.invalidate(.key(.userChatProviderConfigs)) }

    public var organizationIDs: [String] { cache.data(.organizations, as: [Organization].self)?.map(\.id) ?? [] }

    public func models(organizationID: String) -> [ChatModel]? {
        cache.data(.organizationChatModels(organizationID: organizationID), as: OrganizationChatModelsResponse.self)?.models
    }
    public func modelsState(organizationID: String) -> QueryState {
        cache.state(.organizationChatModels(organizationID: organizationID))
    }

    /// The web's aggregated hook reports a failure of any organization's
    /// request (`useOrganizationChatModels.ts`).
    public var areModelsUnavailable: Bool {
        organizationIDs.contains { modelsState(organizationID: $0).error != nil }
    }
    var isModelsLoading: Bool {
        organizationIDs.contains { modelsState(organizationID: $0).isLoading }
    }

    /// The provider's enabled models across every organization
    /// (`AgentSettingsAPIKeysPageView.tsx:117-119`).
    public func enabledModels(_ provider: UserAIProviderKeyConfig) -> [ChatModel] {
        organizationIDs.flatMap { models(organizationID: $0) ?? [] }.filter {
            $0.enabled && $0.aiProviderID == provider.provider.id
        }
    }

    // MARK: Draft

    public func draft(_ provider: UserAIProviderKeyConfig) -> String { drafts[provider.provider.id] ?? "" }
    public func setDraft(_ provider: UserAIProviderKeyConfig, _ value: String) { drafts[provider.provider.id] = value }

    /// Save is enabled only for a new non-empty value on a provider that
    /// allows personal keys (`AgentSettingsAPIKeysPageView.tsx:120-124`).
    public func canSave(_ provider: UserAIProviderKeyConfig) -> Bool {
        guard provider.byokEnabled, !busy.contains(provider.provider.id) else { return false }
        return !draft(provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func canRemove(_ provider: UserAIProviderKeyConfig) -> Bool {
        provider.hasUserAPIKey && !busy.contains(provider.provider.id)
    }

    // MARK: Status

    /// The web's first-match table (`AgentSettingsAPIKeysPageView.tsx:30-61`).
    public enum ProviderStatus: Equatable, Sendable {
        case userKeysDisabled, keySaved, sharedKey, noKey

        public var label: String {
            switch self {
            case .userKeysDisabled: L10n.string("secrets.status.disabled")
            case .keySaved: L10n.string("secrets.status.saved")
            case .sharedKey: L10n.string("secrets.status.shared")
            case .noKey: L10n.string("secrets.status.none")
            }
        }

        public var note: String? {
            switch self {
            case .userKeysDisabled: L10n.string("secrets.note.disabled")
            case .keySaved: nil
            case .sharedKey: L10n.string("secrets.note.shared")
            case .noKey: L10n.string("secrets.note.none")
            }
        }
    }

    public func status(_ provider: UserAIProviderKeyConfig) -> ProviderStatus {
        if !provider.byokEnabled { return .userKeysDisabled }
        if provider.hasUserAPIKey { return .keySaved }
        if provider.hasProviderAPIKey { return .sharedKey }
        return .noKey
    }

    /// The remove confirmation's message depends on whether a shared
    /// deployment key exists (`AgentSettingsAPIKeysPageView.tsx:147-149`).
    public func removeMessage(_ provider: UserAIProviderKeyConfig) -> String {
        provider.hasProviderAPIKey ? L10n.string("secrets.remove.shared") : L10n.string("secrets.remove.personal")
    }

    // MARK: Writes

    public func save(_ provider: UserAIProviderKeyConfig) {
        let providerID = provider.provider.id
        let apiKey = draft(provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider.byokEnabled, !apiKey.isEmpty, !busy.contains(providerID) else { return }
        busy.insert(providerID)
        let send = service.saveProviderKey
        Task {
            do {
                try await send(providerID, apiKey)
                refetchAfterWrite()
                drafts[providerID] = nil
                toast = CoderToast(style: .success, text: L10n.string("secrets.toast.saved"))
            } catch {
                toast = Self.failureToast(error, fallback: L10n.string("secrets.toast.saveFailed"))
            }
            busy.remove(providerID)
        }
    }

    public func remove(_ provider: UserAIProviderKeyConfig) {
        guard provider.hasUserAPIKey else { return }
        let providerID = provider.provider.id
        busy.insert(providerID)
        let send = service.removeProviderKey
        Task {
            do {
                try await send(providerID)
                refetchAfterWrite()
                drafts[providerID] = nil
                toast = CoderToast(style: .success, text: L10n.string("secrets.toast.removed"))
            } catch {
                toast = Self.failureToast(error, fallback: L10n.string("secrets.toast.removeFailed"))
            }
            busy.remove(providerID)
        }
    }

    private func refetchAfterWrite() {
        cache.invalidate(.key(.userChatProviderConfigs))
        for organizationID in organizationIDs {
            cache.invalidate(.key(.organizationChatModels(organizationID: organizationID)))
        }
    }

    /// The server's message wins, else the web's fallback
    /// (`AgentSettingsAPIKeysPageView.tsx:108-110`).
    static func failureToast(_ error: any Error, fallback: String) -> CoderToast {
        let apiError = error as? APIError
        return CoderToast(style: .error, text: apiError?.message ?? fallback, description: apiError?.detail)
    }
}