import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// The context sheet's Compact capsule and threshold card. The captured
/// chat runs GLM-5.3 Flash, whose own threshold is 75%.
@MainActor
@Suite("Compact and the threshold in the context sheet")
struct ContextCompactionTests {
    private func started(_ chat: [String: Any] = [:], overrides modelConfigID: String? = nil, messages: [[String: Any]]? = nil) async throws -> ComposerFixture {
        let fixture = try ComposerFixture(chat: chat, messages: messages)
        try await fixture.start()
        let rows = modelConfigID.map { "[{\"context\":\"compaction\",\"model_config_id\":\"\($0)\"}]" } ?? "[]"
        let overrides = try WireJSON.decoder.decode(ChatModelOverridesResponse.self, from: Data("{\"overrides\":\(rows)}".utf8))
        fixture.cache.setData(
            .organizationChatModelOverrides(organizationID: fixture.server.chat.organizationID),
            as: ChatModelOverridesResponse.self
        ) { _ in overrides }
        return fixture
    }

    private func saveThreshold(_ fixture: ComposerFixture, _ percent: Int?) {
        fixture.cache.setData(.userCompactionThresholds, as: UserChatCompactionThresholds.self) { _ in
            UserChatCompactionThresholds(thresholds: percent.map { [UserChatCompactionThreshold(modelConfigID: glmID, thresholdPercent: $0)] } ?? [])
        }
    }

    @Test(arguments: ["waiting", "error"])
    func compactEnabledForIdleOrErroredOwner(status: String) async throws {
        let fixture = try await started(["status": status])
        defer { fixture.stop() }
        #expect(fixture.composer.contextCompactAvailability == .enabled)
    }

    @Test func compactDisabledWhileRunning() async throws {
        let fixture = try await started(["status": "running"])
        defer { fixture.stop() }
        #expect(fixture.composer.contextCompactAvailability == .disabled)
        #expect(await fixture.composer.compactFromContext() == false)
        #expect(fixture.server.calls.isEmpty)
    }

    @Test func compactHiddenForViewerAndArchived() async throws {
        let viewer = try await started(["status": "waiting", "owner_id": "6f1c2a0e-0000-4000-8000-000000000002"])
        defer { viewer.stop() }
        #expect(viewer.composer.contextCompactAvailability == .hidden)
        #expect(viewer.composer.contextCompactionSetting == nil)
        let archived = try await started(["status": "waiting", "archived": true])
        defer { archived.stop() }
        #expect(archived.composer.contextCompactAvailability == .hidden)
        #expect(archived.composer.contextCompactionSetting == nil)
    }

    @Test func compactCallsServiceAndClearsTheChatError() async throws {
        let fixture = try await started(["status": "error"])
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch { $0.clientError = ChatDetailError(message: "Turn failed.") }
        store.cachedErrorReason = ChatDetailError(message: "Turn failed.")
        #expect(await fixture.composer.compactFromContext())
        #expect(fixture.server.calls == [.compact])
        #expect(store.state.clientError == nil)
        #expect(store.cachedErrorReason == nil)
        #expect(fixture.composer.compactError == nil)
        #expect(!fixture.composer.isCompacting)
    }

    @Test func compactFailureShowsServerMessage() async throws {
        let fixture = try await started(["status": "waiting"])
        defer { fixture.stop() }
        fixture.server.fail("compact", with: APIError.http(status: 409, response: APIErrorResponse(message: "Nothing to compact."), body: nil))
        #expect(await fixture.composer.compactFromContext() == false)
        #expect(fixture.composer.compactError == "Nothing to compact.")
        #expect(fixture.composer.notice == nil)
        fixture.composer.clearContextSheetErrors()
        #expect(fixture.composer.compactError == nil)
    }

    @Test func thresholdSourceIsSavedDefaultOrOrganization() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        saveThreshold(fixture, nil)
        let byDefault = try #require(fixture.composer.contextCompactionSetting)
        #expect(byDefault.modelID == glmID)
        #expect(byDefault.percent == 75)
        #expect(byDefault.source == .modelDefault)
        #expect(!byDefault.isSaved)

        saveThreshold(fixture, 60)
        let saved = try #require(fixture.composer.contextCompactionSetting)
        #expect(saved.percent == 60)
        #expect(saved.source == .saved)
        #expect(saved.isSaved)

        // 80% of Opus's 200K window comes before 75% of GLM's 256K one.
        let organization = try await started(overrides: opusID)
        defer { organization.stop() }
        saveThreshold(organization, nil)
        let bound = try #require(organization.composer.contextCompactionSetting)
        #expect(bound.source == .organization)
        #expect(bound.percent == 75)
    }

    @Test func thresholdSaveOnReleasePutsAndInvalidatesUserThresholds() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        saveThreshold(fixture, nil)
        await fixture.composer.saveCompactionThreshold(40)
        #expect(fixture.server.calls == [.updateThreshold(glmID, 40)])
        let setting = try #require(fixture.composer.contextCompactionSetting)
        #expect(setting.percent == 40)
        #expect(setting.source == .saved)
        #expect(fixture.composer.contextCompactionLabel == "Compacts at 40%")
        #expect(fixture.cache.state(.userCompactionThresholds).isInvalidated)
    }

    @Test func thresholdSaveFailureKeepsTheSavedValue() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        saveThreshold(fixture, 60)
        fixture.server.fail("updateThreshold", with: APIError.http(status: 500, response: nil, body: nil))
        await fixture.composer.saveCompactionThreshold(40)
        #expect(fixture.composer.contextCompactionSetting?.percent == 60)
        #expect(fixture.composer.compactionThresholdError == "Failed to save the compaction threshold.")
    }

    @Test func thresholdHundredReadsOff() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        saveThreshold(fixture, 100)
        #expect(fixture.composer.contextCompactionSetting?.percent == 100)
        #expect(fixture.composer.contextCompactionPercent == nil)
        #expect(contextCompactionHeadline(100) == "Compaction off")
        #expect(contextCompactionValue(100) == "Off")
        #expect(contextCompactionHeadline(40) == "Compacts at 40%")
        #expect(contextCompactionValue(40) == "40%")
    }

    @Test func thresholdResetDeletes() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        saveThreshold(fixture, 60)
        await fixture.composer.resetCompactionThreshold()
        #expect(fixture.server.calls == [.deleteThreshold(glmID)])
        let setting = try #require(fixture.composer.contextCompactionSetting)
        #expect(setting.source == .modelDefault)
        #expect(setting.percent == 75)
        #expect(!setting.isSaved)

        // Nothing saved, nothing to delete.
        await fixture.composer.resetCompactionThreshold()
        #expect(fixture.server.calls == [.deleteThreshold(glmID)])
    }

    @Test func organizationOverrideCaptionNamesTheUsersSetting() async throws {
        let fixture = try await started(overrides: opusID)
        defer { fixture.stop() }
        saveThreshold(fixture, nil)
        let composer = fixture.composer
        let setting = try #require(composer.contextCompactionSetting)
        let organization = composer.contextOrganizationCompactionPercent
        // 80% of Opus's 200K window is 61% of GLM's 256K window.
        let atRest = contextCompactionDisplay(setting, percent: 75, isDragging: false, organizationPercent: organization)
        #expect(atRest.headline == "Compacts at 61%")
        #expect(atRest.source == "Organization override")
        #expect(atRest.caption == "Your setting: 75%. The organization override compacts sooner, so it applies.")
        #expect(composer.contextCompactionLabel == "Compacts at 61% (organization override)")

        // Below the override's point the user's threshold would bind; a tie keeps the user's.
        let lower = contextCompactionDisplay(setting, percent: 50, isDragging: true, organizationPercent: organization)
        #expect(lower.headline == "Compacts at 50%")
        #expect(lower.source == "Saved for \(setting.modelName)")
        #expect(lower.caption == nil)
        #expect(contextCompactionDisplay(setting, percent: 61, isDragging: true, organizationPercent: 61).caption == nil)

        let off = contextCompactionDisplay(setting, percent: 100, isDragging: true, organizationPercent: organization)
        #expect(off.headline == "Compacts at 61%")
        #expect(off.caption == "Your setting: Off. The organization override still applies.")
    }

    @Test func overrideWithoutUsageTakesTheModelsWindow() async throws {
        let fixture = try await started(overrides: opusID, messages: [])
        defer { fixture.stop() }
        saveThreshold(fixture, 100)
        let composer = fixture.composer
        #expect(composer.contextUsage == nil)
        let setting = try #require(composer.contextCompactionSetting)
        let display = contextCompactionDisplay(
            setting, percent: setting.percent, isDragging: false, organizationPercent: composer.contextOrganizationCompactionPercent
        )
        #expect(display.headline == "Compacts at 61%")
        #expect(display.caption == "Your setting: Off. The organization override still applies.")
        #expect(composer.contextCompactionLabel == nil)
    }

    @Test func draggingPastTheOverrideHandsItTheThreshold() async throws {
        let fixture = try await started(overrides: opusID)
        defer { fixture.stop() }
        saveThreshold(fixture, 40)
        let setting = try #require(fixture.composer.contextCompactionSetting)
        #expect(setting.source == .saved)
        let organization = fixture.composer.contextOrganizationCompactionPercent
        #expect(contextCompactionDisplay(setting, percent: 40, isDragging: false, organizationPercent: organization).caption == nil)
        let higher = contextCompactionDisplay(setting, percent: 70, isDragging: true, organizationPercent: organization)
        #expect(higher.source == "Organization override")
        #expect(higher.caption == "Your setting: 70%. The organization override compacts sooner, so it applies.")
    }
}
