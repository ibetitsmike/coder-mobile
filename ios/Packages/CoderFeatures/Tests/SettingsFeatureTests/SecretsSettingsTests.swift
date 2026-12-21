import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Secrets settings (docs/06 section 9.6)")
struct SecretsSettingsTests {
    func providerConfig(
        id: String = "prov-1", type: String = "openai", displayName: String = "OpenAI",
        byok: Bool, userKey: Bool = false, centralKey: Bool = false
    ) throws -> UserAIProviderKeyConfig {
        try decodeJSON(UserAIProviderKeyConfig.self, [
            "provider": [
                "id": id, "type": type, "name": type, "display_name": displayName,
                "icon": "", "enabled": true, "deleted": false,
            ],
            "has_user_api_key": userKey, "has_provider_api_key": centralKey, "byok_enabled": byok,
        ])
    }

    nonisolated static func chatModel(
        id: String, organizationID: String, providerID: String, enabled: Bool, displayName: String = "GPT"
    ) throws -> ChatModel {
        try decodeJSON(ChatModel.self, [
            "id": id, "organization_id": organizationID, "ai_provider_id": providerID,
            "model": "gpt", "display_name": displayName, "enabled": enabled, "is_default": false,
            "context_limit": 1000, "compression_threshold": 50,
            "created_at": "2026-06-15T11:00:00Z", "updated_at": "2026-06-15T11:00:00Z",
        ])
    }

    nonisolated static func modelsResponse(_ models: [ChatModel]) throws -> OrganizationChatModelsResponse {
        let objects = try models.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        return try decodeJSON(OrganizationChatModelsResponse.self, ["models": objects, "providers": [], "unsupported_providers": []])
    }

    @Test("The status table picks the first match")
    func statusTable() throws {
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService())
        #expect(model.status(try providerConfig(byok: false)) == .userKeysDisabled)
        #expect(model.status(try providerConfig(byok: true, userKey: true, centralKey: true)) == .keySaved)
        #expect(model.status(try providerConfig(byok: true, centralKey: true)) == .sharedKey)
        #expect(model.status(try providerConfig(byok: true)) == .noKey)
    }

    @Test("Save is enabled only for a non-empty draft on a provider that allows personal keys")
    func saveEnabled() throws {
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService())
        let disabled = try providerConfig(byok: false)
        model.setDraft(disabled, "sk-1")
        #expect(!model.canSave(disabled))

        let enabled = try providerConfig(id: "prov-2", byok: true)
        #expect(!model.canSave(enabled))
        model.setDraft(enabled, "   ")
        #expect(!model.canSave(enabled))
        model.setDraft(enabled, "sk-1")
        #expect(model.canSave(enabled))
    }

    @Test("Save sends the trimmed key, refetches the key list and model lists, and toasts")
    func saveSends() async throws {
        let log = CallLog()
        let config = try providerConfig(byok: true)
        let org = try organization("org-1")
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.organizations = { [org] }
            $0.providerKeys = { log.append("keys"); return [config] }
            $0.chatModels = { orgID in
                log.append("models:\(orgID)")
                return try Self.emptyModels()
            }
            $0.saveProviderKey = { providerID, apiKey in
                log.append("save:\(providerID)=\(apiKey)")
            }
        })
        model.start()
        model.observeModelLists()
        await until { model.providers != nil && model.organizationIDs.count == 1 }
        model.observeModelLists()
        await until { model.models(organizationID: "org-1") != nil }

        let before = log.calls.count
        model.setDraft(config, "  sk-123  ")
        model.save(config)
        await until { model.busy.isEmpty }
        await until { log.calls.filter { $0 == "keys" }.count == 2 && log.calls.filter { $0 == "models:org-1" }.count == 2 }
        #expect(log.calls.dropFirst(before).first == "save:prov-1=sk-123")
        #expect(model.toast?.text == "API key saved.")
        #expect(model.draft(config).isEmpty)
    }

    @Test("A failed save shows the server message, else the web's fallback")
    func saveFails() async throws {
        let config = try providerConfig(byok: true)
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.providerKeys = { [config] }
            $0.saveProviderKey = { _, _ in
                throw APIError.http(status: 400, response: APIErrorResponse(message: "Key rejected."), body: nil)
            }
        })
        model.start()
        await until { model.providers != nil }

        model.setDraft(config, "sk-1")
        model.save(config)
        await until { model.busy.isEmpty }
        #expect(model.toast?.text == "Key rejected.")

        let failing = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.providerKeys = { [config] }
            $0.saveProviderKey = { _, _ in throw StubFailure() }
        })
        failing.start()
        await until { failing.providers != nil }
        failing.setDraft(config, "sk-1")
        failing.save(config)
        await until { failing.busy.isEmpty }
        #expect(failing.toast?.text == "Error saving API key.")
    }

    @Test("Remove confirms with the shared-key text, sends the call, and toasts")
    func removeSends() async throws {
        let log = CallLog()
        let config = try providerConfig(byok: true, userKey: true, centralKey: true)
        let withoutShared = try providerConfig(id: "prov-2", byok: true, userKey: true)
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.providerKeys = { log.append("keys"); return [config] }
            $0.removeProviderKey = { providerID in log.append("remove:\(providerID)") }
        })
        model.start()
        await until { model.providers != nil }

        #expect(model.removeMessage(config) == "Requests will fall back to the shared deployment key for this provider.")
        #expect(model.removeMessage(withoutShared) == "You will need to add a new key before you can use this provider again.")
        #expect(!model.canRemove(try providerConfig(byok: true)))

        model.remove(config)
        await until { model.busy.isEmpty }
        await until { log.calls.filter { $0 == "keys" }.count == 2 }
        #expect(log.calls.contains("remove:prov-1"))
        #expect(log.calls.filter { $0 == "keys" }.count == 2)
        #expect(model.toast?.text == "API key removed.")
    }

    @Test("A failed remove toasts the web's fallback")
    func removeFails() async throws {
        let config = try providerConfig(byok: true, userKey: true)
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.providerKeys = { [config] }
            $0.removeProviderKey = { _ in throw StubFailure() }
        })
        model.start()
        await until { model.providers != nil }

        model.remove(config)
        await until { model.busy.isEmpty }
        #expect(model.toast?.text == "Error removing API key.")
    }

    @Test("Enabled models come from every organization and match the provider")
    func enabledModels() async throws {
        let config = try providerConfig(id: "prov-1", byok: true)
        let other = try providerConfig(id: "prov-2", byok: true)
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.organizations = { [try organization("org-1"), try organization("org-2")] }
            $0.providerKeys = { [config, other] }
            $0.chatModels = { orgID in
                if orgID == "org-1" {
                    return try Self.modelsResponse([
                        try Self.chatModel(id: "m1", organizationID: "org-1", providerID: "prov-1", enabled: true),
                        try Self.chatModel(id: "m2", organizationID: "org-1", providerID: "prov-1", enabled: false),
                        try Self.chatModel(id: "m3", organizationID: "org-1", providerID: "prov-2", enabled: true),
                    ])
                }
                return try Self.modelsResponse([
                    try Self.chatModel(id: "m4", organizationID: "org-2", providerID: "prov-1", enabled: true, displayName: ""),
                ])
            }
        })
        model.start()
        model.observeModelLists()
        await until { model.organizationIDs.count == 2 }
        model.observeModelLists()
        await until { model.models(organizationID: "org-1") != nil && model.models(organizationID: "org-2") != nil }

        #expect(model.enabledModels(config).map(\.id) == ["m1", "m4"], "got \(model.enabledModels(config).map(\.id))")
        #expect(model.enabledModels(other).map(\.id) == ["m3"], "got \(model.enabledModels(other).map(\.id))")
        #expect(!model.areModelsUnavailable)
    }

    @Test("When a model list fails and the provider has no enabled models, the chips are unavailable")
    func modelsUnavailable() async throws {
        let config = try providerConfig(id: "prov-1", byok: true)
        let model = SecretsSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.organizations = { [try organization("org-1")] }
            $0.providerKeys = { [config] }
            $0.chatModels = { _ in throw StubFailure() }
        })
        model.start()
        model.observeModelLists()
        await until { model.organizationIDs.count == 1 }
        model.observeModelLists()
        await until { model.areModelsUnavailable }
        #expect(model.enabledModels(config).isEmpty)
        #expect(model.isModelsLoading == false)
    }

    nonisolated static func emptyModels() throws -> OrganizationChatModelsResponse {
        try decodeJSON(OrganizationChatModelsResponse.self, ["models": [], "providers": [], "unsupported_providers": []])
    }
}