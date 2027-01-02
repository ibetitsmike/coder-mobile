import CoderModels
import DesignKit
import Foundation
import QueryCache
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Compaction settings (docs/06 section 9.5)")
struct CompactionSettingsTests {
    // MARK: Fixtures

    let orgA = "6f1c2a0e-0000-4000-8000-0000000000a0"
    let orgB = "6f1c2a0e-0000-4000-8000-0000000000b0"

    func chatModel(
        id: String,
        organizationID: String,
        contextLimit: Int = 200_000,
        threshold: Int = 75,
        enabled: Bool = true
    ) throws -> ChatModel {
        try decodeJSON(ChatModel.self, [
            "id": id,
            "organization_id": organizationID,
            "ai_provider_id": "provider-1",
            "model": "test-model",
            "display_name": "Test Model",
            "enabled": enabled,
            "is_default": true,
            "context_limit": contextLimit,
            "compression_threshold": threshold,
            "created_at": "2026-06-01T00:00:00Z",
            "updated_at": "2026-06-01T00:00:00Z",
        ])
    }

    nonisolated func modelsResponse(_ models: [ChatModel], providerEnabled: Bool = true) throws -> OrganizationChatModelsResponse {
        let entries = models.map { model -> Any in
            try! JSONSerialization.jsonObject(with: try! JSONEncoder().encode(model))
        }
        return try decodeJSON(OrganizationChatModelsResponse.self, [
            "models": entries,
            "providers": [[
                "id": "provider-1", "type": "anthropic", "display_name": "Anthropic", "icon": "",
                "enabled": providerEnabled, "has_api_key": true, "has_user_api_key": false,
                "has_effective_api_key": true, "allow_user_api_key": true, "available": true,
            ]],
            "unsupported_providers": [String](),
        ])
    }

    nonisolated func overrides(_ modelID: String?) throws -> ChatModelOverridesResponse {
        let entries: [[String: String]] = modelID.map { [
            ["context": "compaction", "model_config_id": $0],
        ] } ?? []
        return try decodeJSON(ChatModelOverridesResponse.self, ["overrides": entries])
    }

    func thresholds(_ overrides: [String: Int]) -> UserChatCompactionThresholds {
        UserChatCompactionThresholds(thresholds: overrides.map {
            UserChatCompactionThreshold(modelConfigID: $0.key, thresholdPercent: $0.value)
        })
    }

    func providerKeys() throws -> [UserAIProviderKeyConfig] {
        [try decodeJSON(UserAIProviderKeyConfig.self, [
            "provider": [
                "id": "provider-1", "type": "anthropic", "name": "anthropic",
                "display_name": "Anthropic", "icon": "", "enabled": true, "deleted": false,
            ],
            "has_user_api_key": false, "has_provider_api_key": true, "byok_enabled": true,
        ])]
    }

    /// A model loaded for two organizations; both fetches serve the same
    /// response, and the compaction override points at `overrideModelID`.
    func makeCompactionModel(
        orgModels: [ChatModel],
        thresholdOverrides: [String: Int] = [:],
        overrideModelID: String? = nil,
        providerEnabled: Bool = true,
        providerKeys loadKeys: (@Sendable () async throws -> [UserAIProviderKeyConfig])? = nil,
        log: CallLog? = nil,
        overrideSave: (@Sendable (String, Int) async throws -> Void)? = nil,
        overrideDelete: (@Sendable (String) async throws -> Void)? = nil
    ) -> CompactionSettingsModel {
        let keys = try! providerKeys()
        let organizationOverrides = try! overrides(overrideModelID)
        let thresholdsData = thresholds(thresholdOverrides)
        return CompactionSettingsModel(
            cache: QueryCache(sleep: { _ in }),
            service: makeService { service in
                service.organizations = {
                    [try! organization(orgA, name: "Alpha", isDefault: true), try! organization(orgB, name: "Beta")]
                }
                service.chatModels = { [orgModels] organizationID in
                    log?.append("models \(organizationID)")
                    return try modelsResponse(
                        orgModels.filter { $0.organizationID == organizationID },
                        providerEnabled: providerEnabled
                    )
                }
                service.compactionThresholds = { [thresholdsData] in
                    log?.append("thresholds")
                    return thresholdsData
                }
                service.providerKeys = { try await loadKeys?() ?? keys }
                service.organizationModelOverrides = { [organizationOverrides] organizationID in
                    log?.append("overrides \(organizationID)")
                    return organizationID == orgA ? organizationOverrides
                        : try overrides(nil)
                }
                service.updateCompactionThreshold = { modelID, percent in
                    log?.append("save \(modelID) \(percent)")
                    try await overrideSave?(modelID, percent)
                }
                service.deleteCompactionThreshold = { modelID in
                    log?.append("reset \(modelID)")
                    try await overrideDelete?(modelID)
                }
            }
        )
    }

    /// Starts the model and syncs once the organization list is cached, as
    /// the screen's onChange does.
    func start(_ model: CompactionSettingsModel) async {
        model.start()
        model.syncOrganizationQueries()
        await until { model.organizations != nil }
        model.syncOrganizationQueries()
    }

    // MARK: Validation

    @Test("A threshold that is not saved shows again until it is discarded")
    func keepsUnsavedThresholds() {
        var drafts: FormDrafts? = FormDrafts()
        weak let session = drafts
        func page() -> CompactionSettingsModel {
            CompactionSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService(), drafts: drafts!)
        }
        let onScreen = page()
        // Each render of the parent makes another one, which SwiftUI drops.
        _ = page()
        onScreen.setDraft("m1", "60")
        let again = page()
        #expect(again.drafts == ["m1": "60"])
        again.discardDrafts()
        #expect(page().drafts.isEmpty)
        drafts = nil
        #expect(session == nil)
    }

    @Test("A save that ends after the page opened again keeps what was typed there", arguments: ["70", "60"])
    func lateSaveKeepsNewerThresholds(typed: String) async {
        let drafts = FormDrafts()
        let (gate, open) = AsyncStream<Void>.makeStream()
        func page() -> CompactionSettingsModel {
            CompactionSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
                $0.updateCompactionThreshold = { _, _ in for await _ in gate { break } }
            }, drafts: drafts)
        }
        let first = page()
        first.setDraft("m1", "60")
        first.save("m1")
        let again = page()
        again.setDraft("m1", typed)
        again.setDraft("m2", "40")
        open.yield()
        await until { first.mutatingModels.isEmpty }
        #expect(again.drafts == (typed == "60" ? ["m2": "40"] : ["m1": "70", "m2": "40"]))
    }

    @Test("A threshold draft accepts whole numbers from 0 to 100 and holds 3 characters")
    func validation() async throws {
        let model = makeCompactionModel(orgModels: [try chatModel(id: "m1", organizationID: orgA)])
        await start(model)

        model.setDraft("m1", "abc")
        #expect(model.parsedDraft("m1") == nil)
        #expect(model.isInvalid("m1"))
        #expect(!model.canSave("m1"))

        model.setDraft("m1", "101")
        #expect(model.parsedDraft("m1") == nil)
        #expect(model.isInvalid("m1"))

        model.setDraft("m1", "1.5")
        #expect(model.isInvalid("m1"))

        model.setDraft("m1", "1000")
        #expect(model.draftValue("m1") == "100")
        #expect(model.parsedDraft("m1") == 100)
        #expect(!model.isInvalid("m1"))

        model.setDraft("m1", "0")
        #expect(model.parsedDraft("m1") == 0)

        model.setDraft("m1", "50")
        #expect(!model.isInvalid("m1"))
        #expect(model.canSave("m1"))
    }

    // MARK: Effective value

    @Test("Effective shows the draft or override, Off at 100 or above, and a binding organization override")
    func effectiveValue() async throws {
        let overrideModel = try chatModel(id: "org-model", organizationID: orgA, contextLimit: 200_000, threshold: 80)
        let chatRowModel = try chatModel(id: "m1", organizationID: orgA, contextLimit: 200_000, threshold: 90)
        let model = makeCompactionModel(
            orgModels: [overrideModel, chatRowModel],
            thresholdOverrides: ["m1": 100],
            overrideModelID: "org-model"
        )
        await start(model)
        await until {
            model.enabledModels.count == 2 && model.existingOverride("m1") == 100
                && model.organizationTrigger(for: orgA) != nil
        }

        // The chat trigger is off at 100, but the organization trigger still
        // binds: 80% of the override model's 200k window is 160k tokens, or
        // 80% of this model's window.
        #expect(model.effectiveValue("m1") == .percent("80%"))
        #expect(model.compactsAtText("m1") == L10n.format("compaction.context.compactsAt", "160K"))

        // Typing 90 keeps the organization trigger binding (160k below 180k).
        model.setDraft("m1", "90")
        #expect(model.effectiveValue("m1") == .percent("80%"))

        // The organization point past this model's window compacts nothing.
        let smallModel = try chatModel(id: "m2", organizationID: orgA, contextLimit: 100_000, threshold: 100)
        let small = makeCompactionModel(
            orgModels: [overrideModel, smallModel],
            overrideModelID: "org-model"
        )
        await start(small)
        await until { small.enabledModels.count == 2 && small.organizationTrigger(for: orgA) != nil }
        #expect(small.effectiveValue("m2") == .off)
        #expect(small.compactsAtText("m2") == nil)

        // Without an organization override, a saved 100 turns compaction off.
        let off = makeCompactionModel(
            orgModels: [try chatModel(id: "m1", organizationID: orgA, threshold: 75)],
            thresholdOverrides: ["m1": 100]
        )
        await start(off)
        await until { off.enabledModels.count == 1 && off.existingOverride("m1") == 100 }
        #expect(off.effectiveValue("m1") == .off)

        // Otherwise Effective is the model default.
        let plain = makeCompactionModel(
            orgModels: [try chatModel(id: "m1", organizationID: orgA, threshold: 75)]
        )
        await start(plain)
        await until { plain.enabledModels.count == 1 }
        #expect(plain.effectiveValue("m1") == .percent("75%"))
        #expect(plain.contextText("m1") == L10n.format("compaction.context.tokens", "200K"))
    }

    @Test("The organization trigger is settled when the rows show, before the provider key list loads")
    func organizationTriggerWithoutProviderKeys() async throws {
        let (keysGate, openKeys) = AsyncStream<Void>.makeStream()
        let model = makeCompactionModel(
            orgModels: [
                try chatModel(id: "org-model", organizationID: orgA, contextLimit: 200_000, threshold: 80),
                try chatModel(id: "m1", organizationID: orgA, contextLimit: 200_000, threshold: 90),
            ],
            thresholdOverrides: ["m1": 100],
            overrideModelID: "org-model",
            providerKeys: {
                for await _ in keysGate { break }
                return []
            }
        )
        await start(model)
        // The state at which the screen swaps its spinner for the rows.
        await until {
            !model.modelsLoading && model.enabledModels.count == 2 && model.existingOverride("m1") == 100
        }
        #expect(model.effectiveValue("m1") == .percent("80%"))
        #expect(model.compactsAtText("m1") == L10n.format("compaction.context.compactsAt", "160K"))
        openKeys.yield()
        openKeys.finish()

        // A disabled override provider falls back to the chat threshold.
        let disabled = makeCompactionModel(
            orgModels: [
                try chatModel(id: "org-model", organizationID: orgA, contextLimit: 200_000, threshold: 80),
                try chatModel(id: "m1", organizationID: orgA, contextLimit: 200_000, threshold: 90),
            ],
            overrideModelID: "org-model",
            providerEnabled: false
        )
        await start(disabled)
        await until { !disabled.modelsLoading && disabled.enabledModels.count == 2 }
        #expect(disabled.organizationTrigger(for: orgA) == nil)
        #expect(disabled.effectiveValue("m1") == .percent("90%"))
    }

    // MARK: Save rules

    @Test("Save is enabled only for a valid draft that differs from the saved override")
    func saveEnabledRules() async throws {
        let model = makeCompactionModel(
            orgModels: [try chatModel(id: "m1", organizationID: orgA, threshold: 75)],
            thresholdOverrides: ["m1": 50]
        )
        await start(model)
        await until { model.existingOverride("m1") == 50 }

        #expect(model.draftValue("m1") == "50")
        #expect(!model.canSave("m1"))
        #expect(!model.hasUnsavedDrafts)

        // Typing the saved value is not a draft.
        model.setDraft("m1", "50")
        #expect(!model.isDirty("m1"))
        #expect(!model.canSave("m1"))
        #expect(!model.hasUnsavedDrafts)

        model.setDraft("m1", "60")
        #expect(model.canSave("m1"))
        #expect(model.hasUnsavedDrafts)

        model.setDraft("m1", "abc")
        #expect(!model.canSave("m1"))
        #expect(model.hasUnsavedDrafts)

        // Clearing the field is a draft because an override exists.
        model.setDraft("m1", "")
        #expect(model.isDirty("m1"))
        #expect(!model.canSave("m1"))
        #expect(model.hasUnsavedDrafts)

        // Without an override, an empty field is not a draft.
        let plain = makeCompactionModel(
            orgModels: [try chatModel(id: "m1", organizationID: orgA, threshold: 75)]
        )
        await start(plain)
        await until { plain.enabledModels.count == 1 }
        plain.setDraft("m1", "")
        #expect(!plain.isDirty("m1"))
        #expect(!plain.hasUnsavedDrafts)
    }

    @Test("Save sends the parsed percent and refetches; Reset deletes the override")
    func saveAndResetCalls() async throws {
        let log = CallLog()
        let model = makeCompactionModel(
            orgModels: [try chatModel(id: "m1", organizationID: orgA, threshold: 75)],
            thresholdOverrides: ["m1": 50],
            log: log
        )
        await start(model)
        await until { model.enabledModels.count == 1 && model.existingOverride("m1") == 50 }

        model.setDraft("m1", "60")
        model.save("m1")
        await until { log.calls.contains("save m1 60") }
        await until { model.draftValue("m1") == "50" && model.showsSavedFor.contains("m1") }
        #expect(!model.hasUnsavedDrafts)

        model.reset("m1")
        await until { log.calls.contains("reset m1") }
        #expect(!model.hasUnsavedDrafts)

        // Reset only appears for a model with an override.
        model.reset("missing")
        #expect(!log.calls.contains { $0.hasPrefix("reset missing") })
    }

    @Test("A failed save shows the row error and keeps the draft")
    func saveFailure() async throws {
        let model = makeCompactionModel(
            orgModels: [try chatModel(id: "m1", organizationID: orgA, threshold: 75)],
            overrideSave: { _, _ in throw StubFailure() }
        )
        await start(model)
        await until { model.enabledModels.count == 1 }

        model.setDraft("m1", "60")
        model.save("m1")
        await until { model.rowErrors["m1"] == "Failed to save compaction threshold." }
        #expect(model.draftValue("m1") == "60")
    }

    // MARK: Organization picker

    @Test("The picker lists organizations with enabled models and defaults to the default organization")
    func organizationPicker() async throws {
        let both = makeCompactionModel(orgModels: [
            try chatModel(id: "m1", organizationID: orgA),
            try chatModel(id: "m2", organizationID: orgB),
        ])
        await start(both)
        await until { both.organizations?.count == 2 && both.enabledModels.count == 2 }
        #expect(both.organizationOptions.count == 2)
        #expect(both.activeOrganization?.id == orgA)
        #expect(both.visibleModels.map(\.id) == ["m1"])

        both.selectedOrganizationID = orgB
        #expect(both.activeOrganization?.id == orgB)
        #expect(both.visibleModels.map(\.id) == ["m2"])

        // A disabled model does not make its organization an option.
        let one = makeCompactionModel(orgModels: [
            try chatModel(id: "m1", organizationID: orgA),
            try chatModel(id: "m2", organizationID: orgB, enabled: false),
        ])
        await start(one)
        await until { one.organizations?.count == 2 && one.enabledModels.count == 1 }
        #expect(one.organizationOptions.count == 1)
        #expect(one.activeOrganization?.id == orgA)

        // No enabled models anywhere: no options, no rows.
        let none = makeCompactionModel(orgModels: [
            try chatModel(id: "m1", organizationID: orgA, enabled: false),
        ])
        await start(none)
        await until { none.organizations?.count == 2 }
        #expect(none.organizationOptions.isEmpty)
        #expect(none.enabledModels.isEmpty)
    }
}