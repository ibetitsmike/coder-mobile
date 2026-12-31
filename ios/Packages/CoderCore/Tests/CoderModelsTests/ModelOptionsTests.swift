import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

private func jsonArray(_ values: [String]) -> String {
    "[" + values.map { "\"\($0)\"" }.joined(separator: ",") + "]"
}

private func chatModel(_ json: String) -> ChatModel {
    try! WireJSON.decoder.decode(ChatModel.self, from: Data(json.utf8))
}

private func modelJSON(
    id: String,
    organizationID: String = "org-1",
    aiProviderID: String = "provider-1",
    model: String = "claude-opus",
    displayName: String = "Claude Opus",
    enabled: Bool = true,
    isDefault: Bool = false,
    modelConfig: String = "null",
    reasoningEfforts: [String]? = nil,
    defaultReasoningEffort: String? = nil
) -> String {
    """
    {"id":"\(id)","organization_id":"\(organizationID)","ai_provider_id":"\(aiProviderID)","model":"\(model)","display_name":"\(displayName)","enabled":\(enabled),"is_default":\(isDefault),"context_limit":200000,"compression_threshold":75,"model_config":\(modelConfig),
    "reasoning_efforts":\(reasoningEfforts.map(jsonArray) ?? "null"),
    \(defaultReasoningEffort.map { "\"default_reasoning_effort\":\"\($0)\"," } ?? "")
    "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}
    """
}

private func providerJSON(
    id: String,
    type: String = "anthropic",
    displayName: String = "Anthropic",
    enabled: Bool = true,
    available: Bool = true,
    unavailableReason: String? = nil
) -> String {
    """
    {"id":"\(id)","type":"\(type)","display_name":"\(displayName)","icon":"sparkle","enabled":\(enabled),"has_api_key":false,"has_user_api_key":false,"has_effective_api_key":false,"allow_user_api_key":true,"available":\(available)\(unavailableReason.map { ",\"unavailable_reason\":\"\($0)\"" } ?? "")}
    """
}

private func catalog(_ models: [String], _ providers: [String]) -> OrganizationChatModelsResponse {
    let json = """
    {"models":[\(models.joined(separator: ","))],"providers":[\(providers.joined(separator: ","))],"unsupported_providers":[]}
    """
    return try! WireJSON.decoder.decode(OrganizationChatModelsResponse.self, from: Data(json.utf8))
}

/// Mirrors `modelOptions.ts` and `reasoningEffort.ts` (`resolveReasoningEffort`).
@Suite("Model options")
struct ModelOptionsTests {
    @Test("Unrelated organization, disabled model, and disabled provider rows are dropped")
    func filtering() {
        let providers = [providerJSON(id: "provider-1")]
        let models = [
            modelJSON(id: "other-org", organizationID: "org-2"),
            modelJSON(id: "disabled-model", enabled: false),
            modelJSON(id: "disabled-provider", aiProviderID: "provider-2"),
        ]
        let options = modelOptions(
            from: catalog(models, providers),
            organizationID: "org-1"
        )
        #expect(options.map(\.id) == [])
    }

    @Test("A provider that is not available, has no row, or has a blank type is dropped")
    func providerAvailability() {
        let providers = [
            providerJSON(id: "provider-1", available: false),
            providerJSON(id: "provider-2", type: "  "),
        ]
        let models = [
            modelJSON(id: "unavailable", aiProviderID: "provider-1"),
            modelJSON(id: "blank-type", aiProviderID: "provider-2"),
            modelJSON(id: "missing-row", aiProviderID: "provider-3"),
        ]
        let options = modelOptions(from: catalog(models, providers), organizationID: "org-1")
        #expect(options.map(\.id) == [])
    }

    @Test("A blank model name is dropped and ids and names are trimmed")
    func trimming() {
        let providers = [providerJSON(id: "provider-1")]
        let models = [
            modelJSON(id: "model-1", model: "  ", displayName: "  "),
            modelJSON(id: "  model-2  ", model: " claude-opus ", displayName: "  Claude Opus  "),
        ]
        let options = modelOptions(from: catalog(models, providers), organizationID: "org-1")
        #expect(options.map(\.id) == ["model-2"])
        let option = options[0]
        #expect(option.model == "claude-opus")
        #expect(option.displayName == "Claude Opus")
    }

    @Test("An empty display name falls back to the model name")
    func displayNameFallback() {
        let models = [modelJSON(id: "model-1", model: "claude-opus", displayName: "")]
        let options = modelOptions(from: catalog(models, [providerJSON(id: "provider-1")]), organizationID: "org-1")
        #expect(options.count == 1)
        #expect(options[0].displayName == "claude-opus")
    }

    @Test("Options are sorted by provider label then display name, stably")
    func sortOrder() {
        let providers = [
            providerJSON(id: "p-b", type: "openai", displayName: "Zeta"),
            providerJSON(id: "p-a", type: "anthropic", displayName: "Alpha"),
        ]
        let models = [
            modelJSON(id: "m-2", aiProviderID: "p-a", model: "x", displayName: "Second"),
            modelJSON(id: "m-1", aiProviderID: "p-a", model: "y", displayName: "First"),
            modelJSON(id: "m-3", aiProviderID: "p-b", model: "z", displayName: "Aardvark"),
        ]
        let options = modelOptions(from: catalog(models, providers), organizationID: "org-1")
        #expect(options.map(\.id) == ["m-1", "m-2", "m-3"])
        #expect(options[0].providerLabel == "Alpha")
        #expect(options[2].providerLabel == "Zeta")
    }

    @Test("The server-resolved default wins over raw settings, including an explicit none")
    func effectiveDefault() throws {
        let models = [
            modelJSON(
                id: "enabled", modelConfig: #"{"reasoning_effort":{"default":"high","max":"max"}}"#,
                reasoningEfforts: ["none", "high"], defaultReasoningEffort: "none"
            ),
            modelJSON(
                id: "disabled", modelConfig: #"{"capabilities":{"reasoning":false},"reasoning_effort":{"default":"high","max":"max"}}"#,
                reasoningEfforts: ["low", "high"]
            ),
        ]
        let options = modelOptions(from: catalog(models, [providerJSON(id: "provider-1")]), organizationID: "org-1")
        let enabled = try #require(options.first { $0.id == "enabled" })
        #expect(enabled.reasoningEffortDefault == "none")
        #expect(enabled.reasoningEfforts == ["none", "high"])
        let disabled = try #require(options.first { $0.id == "disabled" })
        #expect(disabled.reasoningEffortDefault == nil)
        #expect(disabled.reasoningEfforts == nil)
    }

    @Test("A legacy reasoning default is read from model_config.reasoning_effort.default and trimmed")
    func reasoningDefault() throws {
        let models = [
            modelJSON(
                id: "model-1",
                modelConfig: #"{"reasoning_effort":{"default":"  high  "}}"#,
                reasoningEfforts: ["low", "high"]
            ),
            modelJSON(id: "model-2", modelConfig: #"{"reasoning_effort":"high"}"#),
            modelJSON(id: "model-3", modelConfig: #"{"max_output_tokens":32000}"#, reasoningEfforts: []),
        ]
        let options = modelOptions(from: catalog(models, [providerJSON(id: "provider-1")]), organizationID: "org-1")
        let first = try #require(options.first(where: { $0.id == "model-1" }))
        #expect(first.reasoningEffortDefault == "high")
        #expect(first.reasoningEfforts == ["low", "high"])
        let second = try #require(options.first(where: { $0.id == "model-2" }))
        #expect(second.reasoningEffortDefault == nil)
        let third = try #require(options.first(where: { $0.id == "model-3" }))
        #expect(third.reasoningEffortDefault == nil)
        #expect(third.reasoningEfforts == nil)
    }

    @Test("resolveModelOptionID handles nil, blank, nil UUID and unknown references")
    func resolveOptionID() {
        let options = [
            ModelSelectorOption(id: "model-1", provider: "anthropic", providerID: "provider-1", model: "claude-opus", displayName: "Claude Opus"),
            ModelSelectorOption(id: "model-2", provider: "openai", providerID: "provider-2", model: "gpt-6", displayName: "GPT-6"),
        ]
        #expect(resolveModelOptionID(nil, options: options) == "")
        #expect(resolveModelOptionID("", options: options) == "")
        #expect(resolveModelOptionID(" ", options: options) == "")
        #expect(resolveModelOptionID(nilUUID, options: options) == "")
        #expect(resolveModelOptionID("gone", options: options) == "")
        #expect(resolveModelOptionID("model-2", options: options) == "model-2")
        #expect(resolveModelOptionID("  model-1  ", options: options) == "model-1")
    }

    @Test("Only a set reference that matches nothing counts as historically unavailable")
    func unavailableHistoricalID() {
        let options = [
            ModelSelectorOption(id: "model-1", provider: "anthropic", providerID: "provider-1", model: "claude-opus", displayName: "Claude Opus"),
        ]
        #expect(isUnavailableHistoricalModelID(nil, options: options) == false)
        #expect(isUnavailableHistoricalModelID("", options: options) == false)
        #expect(isUnavailableHistoricalModelID(nilUUID, options: options) == false)
        #expect(isUnavailableHistoricalModelID("model-1", options: options) == false)
        #expect(isUnavailableHistoricalModelID("removed-model", options: options) == true)
    }

    @Test("The default model ID must belong to the organization and resolve to an option")
    func usableDefaultModel() {
        let models = [
            chatModel(modelJSON(id: "model-1", organizationID: "org-1", isDefault: true)),
            chatModel(modelJSON(id: "model-2", organizationID: "org-2", isDefault: true)),
            chatModel(modelJSON(id: "model-3", organizationID: "org-1", enabled: false, isDefault: true)),
        ]
        let options = modelOptions(from: catalog([modelJSON(id: "model-1", isDefault: true)], [providerJSON(id: "provider-1")]), organizationID: "org-1")
        #expect(usableDefaultModelID(models: models, options: options, organizationID: "org-1") == "model-1")
        #expect(usableDefaultModelID(models: models, options: options, organizationID: "org-2") == "")
        #expect(usableDefaultModelID(models: models, options: options, organizationID: "") == "")
    }

    @Test("modelLabel prefers the trimmed display name, then the model, then the id")
    func labels() {
        #expect(modelLabel(chatModel(modelJSON(id: "id-1", model: "claude-opus", displayName: "  Claude Opus  "))) == "Claude Opus")
        #expect(modelLabel(chatModel(modelJSON(id: "id-1", model: "claude-opus", displayName: "   "))) == "claude-opus")
        #expect(modelLabel(chatModel(modelJSON(id: "id-1", model: "", displayName: ""))) == "id-1")
    }

    @Test("Placeholder follows the options, loading, and configuration branches")
    func placeholders() {
        let options = [
            ModelSelectorOption(id: "model-1", provider: "anthropic", providerID: "provider-1", model: "claude-opus", displayName: "Claude Opus"),
        ]
        #expect(modelSelectorPlaceholder(options: options, isLoading: false, hasConfiguredModels: false, catalog: nil) == .selectModel)
        #expect(modelSelectorPlaceholder(options: [], isLoading: true, hasConfiguredModels: false, catalog: nil) == .loadingModels)
        #expect(modelSelectorPlaceholder(options: [], isLoading: false, hasConfiguredModels: false, catalog: nil) == .noModelsConfigured)
        let withModels = catalog([modelJSON(id: "model-1")], [providerJSON(id: "provider-1")])
        #expect(modelSelectorPlaceholder(options: [], isLoading: false, hasConfiguredModels: true, catalog: withModels) == .noModelsAvailable)
        let keyless = catalog([], [providerJSON(id: "provider-1", unavailableReason: "user_api_key_required")])
        #expect(modelSelectorPlaceholder(options: [], isLoading: false, hasConfiguredModels: true, catalog: keyless) == .configureAPIKeys)
    }

    @Test("hasConfiguredModelsInCatalog and hasUserFixableProviders read the catalog")
    func catalogPredicates() {
        #expect(hasConfiguredModelsInCatalog(nil) == false)
        #expect(hasConfiguredModelsInCatalog(catalog([], [providerJSON(id: "provider-1")])) == false)
        #expect(hasConfiguredModelsInCatalog(catalog([modelJSON(id: "model-1")], [])) == true)
        #expect(hasUserFixableProviders(nil) == false)
        #expect(hasUserFixableProviders(catalog([], [providerJSON(id: "provider-1", unavailableReason: "fetch_failed")])) == false)
        #expect(hasUserFixableProviders(catalog([], [providerJSON(id: "provider-1", unavailableReason: "user_api_key_required")])) == true)
    }

    @Test("A missing level rounds up, clamping to the highest selectable level")
    func sparseEfforts() {
        let levels = ["minimal", "low", "high", "xhigh"]
        #expect(pickReasoningEffort("medium", efforts: levels, defaultValue: "low") == "high")
        #expect(pickReasoningEffort("max", efforts: levels, defaultValue: "low") == "xhigh")
        #expect(pickReasoningEffort("none", efforts: levels, defaultValue: "low") == "minimal")
        #expect(pickReasoningEffort(" High ", efforts: levels, defaultValue: "low") == "low")
        #expect(pickReasoningEffort("none", efforts: ["none", "high"], defaultValue: "high") == "none")
    }

    @Test("Unknown requests use the default or a legacy catalog's last effort")
    func reasoningEffortPicking() {
        let efforts = ["low", "medium", "high"]
        #expect(pickReasoningEffort("medium", efforts: efforts, defaultValue: "low") == "medium")
        #expect(pickReasoningEffort("bogus", efforts: efforts, defaultValue: "low") == "low")
        #expect(pickReasoningEffort("bogus", efforts: efforts, defaultValue: "bogus") == "high")
        #expect(pickReasoningEffort(nil, efforts: efforts, defaultValue: nil) == "high")
        #expect(pickReasoningEffort(nil, efforts: [], defaultValue: "low") == nil)
    }

    @Test("Reasoning effort picking follows the shared fallback cases")
    func sharedReasoningEffortFallback() throws {
        struct FixtureCases: Decodable {
            struct Case: Decodable {
                let name: String
                let requested: String?
                let efforts: [String]
                let `default`: String?
                let effort: String?
            }

            let cases: [Case]
        }

        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/effort-fallback.json"))
        let fixture = try WireJSON.decoder.decode(FixtureCases.self, from: data)
        #expect(!fixture.cases.isEmpty)
        for testCase in fixture.cases {
            let comment = Comment(rawValue: testCase.name)
            #expect(
                pickReasoningEffort(testCase.requested, efforts: testCase.efforts, defaultValue: testCase.default) == testCase.effort,
                comment
            )
        }
    }

    @Test("formatContextLimit matches the web's K and M rounding")
    func contextLimitLabels() {
        #expect(formatContextLimit(999) == "999")
        #expect(formatContextLimit(1_000) == "1K")
        #expect(formatContextLimit(256_000) == "256K")
        #expect(formatContextLimit(262_144) == "262K")
        #expect(formatContextLimit(1_000_000) == "1M")
        #expect(formatContextLimit(1_500_000) == "1.5M")
    }

    @Test("Context limit formatting handles large server numbers")
    func largeContextLimitLabels() {
        #expect(!formatContextLimit(Int.max).isEmpty)
        #expect(!formatContextLimit(1e300).isEmpty)
        #expect(formatContextLimit(200_000) == "200K")
        #expect(formatContextLimit(1_000_000) == "1M")
    }
}
