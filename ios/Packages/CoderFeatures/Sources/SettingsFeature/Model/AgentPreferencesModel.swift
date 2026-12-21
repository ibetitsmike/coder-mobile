import CoderModels
import DesignKit
import Observation
import QueryCache

@MainActor
@Observable
public final class AgentPreferencesModel: AgentPreferences {
    public let userID: String
    public let isDemo: Bool
    public var toast: CoderToast?
    public var overviewToast: CoderToast?
    private let cache: QueryCache
    private let queries: QueryObservations
    private let service: AgentSettingsService
    private var pending: [Change] = []

    public init(cache: QueryCache, service: AgentSettingsService, userID: String, isDemo: Bool) {
        self.cache = cache
        self.queries = QueryObservations(cache: cache)
        self.service = service
        self.userID = userID
        self.isDemo = isDemo
    }

    public func loadIfNeeded() {
        queries.observe(QueryDefinition(key: .preferenceSettings, fetch: service.preferences))
    }

    private var saved: UserPreferenceSettings? { cache.data(.preferenceSettings) }

    public var canRetry: Bool {
        let state = cache.state(.preferenceSettings)
        return saved == nil && state.error != nil && !state.isFetching
    }

    public func retry() { cache.invalidate(.key(.preferenceSettings)) }

    public var favoriteModelIDs: [String]? {
        guard var ids = saved?.favoriteModelIDs else { return nil }
        for change in pending { change.apply(to: &ids) }
        return ids
    }

    public var overviewSectionOrder: [String]? {
        for case .order(let ids) in pending.reversed() { return ids }
        return saved?.chatOverviewSectionOrder
    }

    public func toggleFavorite(_ id: String) {
        guard let ids = favoriteModelIDs else { return }
        enqueue(.star(id, !ids.contains(id)))
    }

    public func saveOverviewSectionOrder(_ ids: [String]) {
        guard let order = overviewSectionOrder, order != ids else { return }
        enqueue(.order(ids))
    }

    private enum Change {
        case star(String, Bool)
        case order([String])

        func apply(to ids: inout [String]) {
            guard case .star(let id, let favorite) = self else { return }
            if favorite {
                if !ids.contains(id) { ids.append(id) }
            } else {
                ids.removeAll { $0 == id }
            }
        }
    }

    // The API replaces whole lists. Shared windows serialize writes here;
    // each star choice uses a fresh server list rather than cached favorites.
    private func enqueue(_ change: Change) {
        pending.append(change)
        guard pending.count == 1 else { return }
        Task {
            while let first = pending.first {
                do {
                    try await save(first)
                } catch {
                    switch first {
                    case .star: toast = CoderToast(style: .error, text: L10n.string("agents.favorites.failed"))
                    case .order: overviewToast = CoderToast(style: .error, text: L10n.string("agents.order.failed"))
                    }
                }
                pending.removeFirst()
            }
        }
    }

    private func save(_ change: Change) async throws {
        let request: UpdateUserPreferenceSettingsRequest
        switch change {
        case .star:
            let fresh = try await service.preferences()
            guard var ids = fresh.favoriteModelIDs else {
                cache.setData(.preferenceSettings) { _ in fresh }
                return
            }
            change.apply(to: &ids)
            request = .init(favoriteModelIDs: ids)
        case .order(let ids):
            request = .init(chatOverviewSectionOrder: ids)
        }
        let response = try await service.updatePreferences(request)
        cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { current in
            var settings = current ?? response
            switch change {
            case .star: settings.favoriteModelIDs = response.favoriteModelIDs
            case .order: settings.chatOverviewSectionOrder = response.chatOverviewSectionOrder
            }
            return settings
        }
        cache.invalidate(.key(.preferenceSettings))
    }
}
