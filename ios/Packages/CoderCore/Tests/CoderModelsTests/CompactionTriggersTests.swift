import Foundation
import Testing
@testable import CoderModels

private func chatModel(id: String, contextLimit: Int, compressionThreshold: Int, enabled: Bool = true) -> ChatModel {
    let json = """
    {"id":"\(id)","organization_id":"org-1","ai_provider_id":"provider-1","model":"\(id)","display_name":"\(id)","enabled":\(enabled),"is_default":false,"context_limit":\(contextLimit),"compression_threshold":\(compressionThreshold),"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}
    """
    return try! WireJSON.decoder.decode(ChatModel.self, from: Data(json.utf8))
}

private func providers(enabled: Bool = true, available: Bool = true) -> [String: ProviderInfo] {
    ["provider-1": ProviderInfo(provider: "anthropic", displayName: "Anthropic", icon: "", enabled: enabled, available: available)]
}

private func overrides(_ modelConfigID: String?) -> ChatModelOverridesResponse {
    let rows = modelConfigID.map { "[{\"context\":\"compaction\",\"model_config_id\":\"\($0)\"}]" } ?? "[]"
    return try! WireJSON.decoder.decode(ChatModelOverridesResponse.self, from: Data("{\"overrides\":\(rows)}".utf8))
}

/// The web's `mockChatModel` and `MockCompactionChatModel`.
private let chat = chatModel(id: "chat-model", contextLimit: 128_000, compressionThreshold: 80)
private let compaction = chatModel(id: "compaction-model", contextLimit: 20_000, compressionThreshold: 50)

private func resolve(
    _ data: ChatModelOverridesResponse?,
    failed: Bool = false,
    models: [ChatModel] = [chat, compaction],
    userThresholds: [UserChatCompactionThreshold]? = nil,
    providerInfo: [String: ProviderInfo] = providers()
) -> ResolvedCompactionThreshold? {
    resolveChatCompactionThreshold(
        modelID: chat.id,
        userThresholds: userThresholds,
        models: models,
        providerInfoByID: providerInfo,
        overrides: data,
        overridesFailed: failed
    )
}

/// `compactionTriggers.test.ts`.
@Suite("Compaction triggers")
struct CompactionTriggersTests {
    @Test("Binding source mirrors chatd's TestBindingCompactionTriggerSource", arguments: [
        (70, 200_000, 32_000, CompactionTriggerSource.organization),
        (70, 80_000, 80_000, .chat),
        (80, 100_000, 100_000, .chat),
        (100, 200_000, 32_000, .organization),
        (70, 0, 32_000, .organization),
        (70, 200_000, 0, .chat),
        (100, 200_000, 0, .chat),
        (0, 200_000, 32_000, .chat),
    ])
    func bindingSource(threshold: Int, chatLimit: Int, organizationLimit: Int, expected: CompactionTriggerSource) {
        let source = bindingCompactionTriggerSource(
            chat: CompactionTrigger(thresholdPercent: threshold, contextLimit: chatLimit),
            organization: CompactionTrigger(thresholdPercent: CompactionTrigger.overrideWindowPercent, contextLimit: organizationLimit)
        )
        #expect(source == expected)
    }

    @Test("The organization trigger is 80% of an enabled override model's window")
    func organizationTrigger() {
        let trigger = resolveOrganizationCompactionTrigger(modelConfigID: compaction.id, models: [compaction], providerInfoByID: providers())
        #expect(trigger?.pointTokens == 16_000)
        #expect(trigger?.trigger == CompactionTrigger(thresholdPercent: 80, contextLimit: 20_000))
        #expect(resolveOrganizationCompactionTrigger(modelConfigID: nil, models: [compaction], providerInfoByID: providers()) == nil)
        #expect(resolveOrganizationCompactionTrigger(modelConfigID: compaction.id, models: [], providerInfoByID: providers()) == nil)
        let disabled = chatModel(id: "compaction-model", contextLimit: 20_000, compressionThreshold: 50, enabled: false)
        #expect(resolveOrganizationCompactionTrigger(modelConfigID: compaction.id, models: [disabled], providerInfoByID: providers()) == nil)
    }

    @Test("A disabled provider drops the override in both scopes")
    func disabledProvider() {
        for scope in [CompactionTriggerScope.viewer, .organization] {
            #expect(resolveOrganizationCompactionTrigger(
                modelConfigID: compaction.id, models: [compaction], providerInfoByID: providers(enabled: false), scope: scope
            ) == nil)
        }
    }

    @Test("An unavailable provider drops the override only for the viewer")
    func unavailableProvider() {
        let unavailable = providers(available: false)
        #expect(resolveOrganizationCompactionTrigger(modelConfigID: compaction.id, models: [compaction], providerInfoByID: unavailable) == nil)
        #expect(resolveOrganizationCompactionTrigger(
            modelConfigID: compaction.id, models: [compaction], providerInfoByID: unavailable, scope: .organization
        )?.pointTokens == 16_000)
    }

    @Test("The organization point is returned when it binds")
    func organizationBinds() {
        #expect(resolve(overrides(compaction.id)) == .organization(pointTokens: 16_000))
    }

    @Test("The user threshold beats the model's and stays when the organization point is higher")
    func userThreshold() {
        let wide = chatModel(id: "compaction-model", contextLimit: 128_000, compressionThreshold: 50)
        let resolved = resolve(
            overrides(compaction.id),
            models: [chat, wide],
            userThresholds: [UserChatCompactionThreshold(modelConfigID: chat.id, thresholdPercent: 60)]
        )
        #expect(resolved == .chat(percent: 60, source: .user, organizationOverrideNotLoaded: false))
    }

    @Test("A disabled chat threshold or a zero chat window yields the organization trigger")
    func disabledChatTrigger() {
        let wide = chatModel(id: "compaction-model", contextLimit: 160_000, compressionThreshold: 50)
        let off = resolve(
            overrides(compaction.id),
            models: [chat, wide],
            userThresholds: [UserChatCompactionThreshold(modelConfigID: chat.id, thresholdPercent: 100)]
        )
        #expect(off == .organization(pointTokens: 128_000))
        let zero = chatModel(id: "chat-model", contextLimit: 0, compressionThreshold: 80)
        #expect(resolve(overrides(compaction.id), models: [zero, compaction]) == .organization(pointTokens: 16_000))
    }

    @Test("An unknown or unloaded model resolves nothing")
    func unknownModel() {
        #expect(resolve(overrides(compaction.id), models: [compaction]) == nil)
        #expect(resolveChatCompactionThreshold(
            modelID: chat.id, userThresholds: nil, models: nil, providerInfoByID: providers(),
            overrides: overrides(compaction.id), overridesFailed: false
        ) == nil)
    }

    @Test("Only a failed load with nothing cached flags the override as not loaded")
    func notLoaded() {
        let flagged = ResolvedCompactionThreshold.chat(percent: 80, source: .model, organizationOverrideNotLoaded: true)
        let plain = ResolvedCompactionThreshold.chat(percent: 80, source: .model, organizationOverrideNotLoaded: false)
        #expect(resolve(nil, failed: true) == flagged)
        #expect(resolve(overrides(nil), failed: true) == plain)
        #expect(resolve(overrides(compaction.id), failed: true) == .organization(pointTokens: 16_000))
        #expect(resolve(overrides(nil)) == plain)
        #expect(resolve(nil) == plain)
    }

    @Test("The percent is nil past the window or when compaction is off", arguments: [
        (ResolvedCompactionThreshold.organization(pointTokens: 16_000), 200_000, Double?.some(8)),
        (.organization(pointTokens: 10_000), 10_000, 100),
        (.organization(pointTokens: 16_000), 10_000, nil),
        (.organization(pointTokens: 16_000), 0, nil),
        (.organization(pointTokens: .nan), 10_000, nil),
        (.chat(percent: 0, source: .model, organizationOverrideNotLoaded: false), 200_000, 0),
        (.chat(percent: 70, source: .model, organizationOverrideNotLoaded: true), 200_000, 70),
        (.chat(percent: 100, source: .user, organizationOverrideNotLoaded: false), 200_000, nil),
        (.chat(percent: 100, source: .user, organizationOverrideNotLoaded: true), 200_000, nil),
    ])
    func percent(compaction: ResolvedCompactionThreshold, contextLimit: Int, expected: Double?) {
        #expect(compactionThresholdPercent(compaction, contextLimit: contextLimit) == expected)
    }

    @Test("Percents format in en-US with at most one fraction digit")
    func format() {
        #expect(formatCompactionPercent(100.0 / 3) == "33.3")
        #expect(formatCompactionPercent(80) == "80")
        #expect(formatCompactionPercent(51.2) == "51.2")
    }
}
