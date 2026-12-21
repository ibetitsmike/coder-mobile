import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private func overrides(_ modelConfigID: String?) throws -> ChatModelOverridesResponse {
    let rows = modelConfigID.map { "[{\"context\":\"compaction\",\"model_config_id\":\"\($0)\"}]" } ?? "[]"
    return try WireJSON.decoder.decode(ChatModelOverridesResponse.self, from: Data("{\"overrides\":\(rows)}".utf8))
}

/// The captured chat runs GLM-5.3 Flash (256K window, compacts at 75%) and
/// has used 147,927 tokens, about 56% of it.
@MainActor
@Suite("Compaction threshold in the context popover (docs/07 section 3.11)")
struct ComposerCompactionTests {
    private func level(_ fixture: ComposerFixture) -> ContextUsageLevel {
        contextUsageLevel(
            percentUsed: fixture.composer.contextUsage.flatMap(contextUsagePercent),
            compactionPercent: fixture.composer.contextCompactionPercent
        )
    }

    @Test("Nothing shows while the organization overrides are pending; then the user threshold beats the model's")
    func overridesGate() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let organizationID = fixture.server.chat.organizationID
        fixture.cache.setData(.userCompactionThresholds, as: UserChatCompactionThresholds.self) { _ in
            UserChatCompactionThresholds(thresholds: [UserChatCompactionThreshold(modelConfigID: glmID, thresholdPercent: 60)])
        }
        #expect(fixture.composer.contextCompactionPercent == nil)
        #expect(fixture.composer.contextCompactionLabel == nil)
        #expect(level(fixture) == .normal)

        let none = try overrides(nil)
        fixture.cache.setData(.organizationChatModelOverrides(organizationID: organizationID), as: ChatModelOverridesResponse.self) { _ in none }
        #expect(fixture.composer.contextCompactionPercent == 60)
        #expect(fixture.composer.contextCompactionLabel == "Compacts at 60%")
        #expect(level(fixture) == .warning)
    }

    @Test("Without user thresholds the model's threshold applies, and 56% is below 90% of 75%")
    func modelThreshold() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let none = try overrides(nil)
        fixture.cache.setData(.organizationChatModelOverrides(organizationID: fixture.server.chat.organizationID), as: ChatModelOverridesResponse.self) { _ in none }
        #expect(fixture.composer.contextCompactionLabel == "Compacts at 75%")
        #expect(level(fixture) == .normal)
    }

    @Test("observeModels loads both queries: a lower organization override binds")
    func organizationOverride() async throws {
        let response = try overrides(opusID)
        let fixture = try ComposerFixture(
            compactionThresholds: { UserChatCompactionThresholds(thresholds: []) },
            modelOverrides: { _ in response }
        )
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let observe = Task { await composer.observeModels() }
        defer { observe.cancel() }
        // 80% of Opus's 200K window is 61% of GLM's 256K window.
        try await fixture.until { composer.contextCompactionLabel == "Compacts at 61% (organization override)" }
        #expect(level(fixture) == .warning)
    }

    @Test("A failed first overrides load keeps the model's threshold and says so")
    func overridesNotLoaded() async throws {
        let fixture = try ComposerFixture(modelOverrides: { _ in throw URLError(.notConnectedToInternet) })
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let observe = Task { await composer.observeModels() }
        defer { observe.cancel() }
        try await fixture.until { composer.contextCompactionLabel == "Compacts at 75% (organization override not loaded)" }
        #expect(composer.contextCompactionPercent == 75)
    }

    @Test("The labels' four shapes (compactionTriggers.ts:263-283)")
    func labels() {
        #expect(compactionThresholdLabel(.organization(pointTokens: 16_000), contextLimit: 200_000) == "Compacts at 8% (organization override)")
        #expect(compactionThresholdLabel(.organization(pointTokens: 16_000), contextLimit: 10_000) == nil)
        #expect(compactionThresholdLabel(.chat(percent: 70, source: .model, organizationOverrideNotLoaded: false), contextLimit: 200_000) == "Compacts at 70%")
        #expect(compactionThresholdLabel(.chat(percent: 70, source: .model, organizationOverrideNotLoaded: true), contextLimit: 200_000)
            == "Compacts at 70% (organization override not loaded)")
        #expect(compactionThresholdLabel(.chat(percent: 100, source: .user, organizationOverrideNotLoaded: false), contextLimit: 200_000) == nil)
        #expect(compactionThresholdLabel(.chat(percent: 100, source: .user, organizationOverrideNotLoaded: true), contextLimit: 200_000)
            == "Compaction off (organization override not loaded)")
    }
}
