import CoderModels
import QueryCache
import Synchronization
import Testing
@testable import SettingsFeature

@MainActor
struct AgentPreferencesTests {
    private let cache = QueryCache(sleep: { _ in })
    private let stored = UserPreferenceSettings(
        thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .auto,
        collapseAssistantSteps: false, agentChatSendShortcut: .enter,
        chatOverviewSectionOrder: [], favoriteModelIDs: ["old"]
    )

    private func model(_ service: AgentSettingsService) -> AgentPreferencesModel {
        AgentPreferencesModel(cache: cache, service: service, userID: "me", isDemo: false)
    }

    @Test func serializedChoicesPreserveOtherDevicesAndHiddenModels() async {
        cache.setData(.preferenceSettings) { _ in stored }
        var fresh = stored
        fresh.favoriteModelIDs = ["old", "remote"]
        let server = Mutex(fresh)
        let writes = Mutex([UpdateUserPreferenceSettingsRequest]())
        let preferences = model(makeService {
            $0.preferences = { server.withLock { $0 } }
            $0.updatePreferences = { request in
                writes.withLock { $0.append(request) }
                return server.withLock { data in
                    if let ids = request.favoriteModelIDs { data.favoriteModelIDs = ids }
                    if let order = request.chatOverviewSectionOrder { data.chatOverviewSectionOrder = order }
                    return data
                }
            }
        })
        preferences.toggleFavorite("new")
        preferences.toggleFavorite("old")
        preferences.saveOverviewSectionOrder(["subagents", "attachments"])
        preferences.toggleFavorite("new")
        #expect(preferences.favoriteModelIDs == [])
        #expect(preferences.overviewSectionOrder == ["subagents", "attachments"])
        await until { preferences.favoriteModelIDs == ["remote"] && writes.withLock { $0.count == 4 } }
        #expect(writes.withLock { $0 } == [
            .init(favoriteModelIDs: ["old", "remote", "new"]),
            .init(favoriteModelIDs: ["remote", "new"]),
            .init(chatOverviewSectionOrder: ["subagents", "attachments"]),
            .init(favoriteModelIDs: ["remote"]),
        ])
        #expect(cache.state(.preferenceSettings).isInvalidated)
    }

    @Test func failedEditsRollBackAndShowErrors() async {
        let original = stored
        cache.setData(.preferenceSettings) { _ in original }
        let preferences = model(makeService { $0.preferences = { original } })
        preferences.toggleFavorite("old")
        preferences.saveOverviewSectionOrder(["attachments"])
        #expect(preferences.favoriteModelIDs == [])
        #expect(preferences.overviewSectionOrder == ["attachments"])
        await until { preferences.overviewToast != nil }
        #expect(preferences.toast?.text == "Failed to save favorite models.")
        #expect(preferences.overviewToast?.text == "Failed to save section order.")
        #expect(preferences.favoriteModelIDs == ["old"])
        #expect(preferences.overviewSectionOrder == [])
    }

    @Test func retryKeepsControlsDisabledOnLegacyServers() async {
        var old = stored
        old.favoriteModelIDs = nil
        old.chatOverviewSectionOrder = nil
        let legacy = old
        let available = Mutex(false)
        let preferences = model(makeService {
            $0.preferences = {
                guard available.withLock({ $0 }) else { throw StubFailure() }
                return legacy
            }
        })
        preferences.loadIfNeeded()
        await until { preferences.canRetry }
        available.withLock { $0 = true }
        preferences.retry()
        await until { cache.hasData(.preferenceSettings) }
        #expect(!preferences.canRetry)
        preferences.toggleFavorite("a")
        preferences.saveOverviewSectionOrder(["repositories"])
        #expect(preferences.favoriteModelIDs == nil)
        #expect(preferences.overviewSectionOrder == nil)
    }
}
