import CoderModels
import Foundation
import QueryCache
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Agents model overrides (docs/06 section 9.2)")
struct ModelOverridesTests {
    static let org = "org-1"
    static let sonnet = "model-sonnet"
    static let opus = "model-opus"

    func catalog(models: [(id: String, name: String, isDefault: Bool, efforts: [String])]? = nil) throws -> OrganizationChatModelsResponse {
        let rows = models ?? [(Self.sonnet, "Sonnet 5.5", true, ["low", "medium", "high"]), (Self.opus, "Opus 5", false, [])]
        return try decodeJSON(OrganizationChatModelsResponse.self, [
            "models": rows.map { row in
                [
                    "id": row.id, "organization_id": Self.org, "ai_provider_id": "provider-1", "model": row.id,
                    "display_name": row.name, "enabled": true, "is_default": row.isDefault, "context_limit": 200_000,
                    "compression_threshold": 70, "reasoning_efforts": row.efforts,
                    "created_at": "2026-06-15T11:00:00Z", "updated_at": "2026-06-15T11:00:00Z",
                ] as [String: Any]
            },
            "providers": [[
                "id": "provider-1", "type": "anthropic", "display_name": "Anthropic", "icon": "", "enabled": true,
                "has_api_key": true, "has_user_api_key": false, "has_effective_api_key": true,
                "allow_user_api_key": false, "available": true,
            ]],
            "unsupported_providers": [],
        ])
    }

    func overrides(
        enabled: Bool = true,
        root: (mode: String, model: String) = ("chat_default", ""),
        generalDefault: String = ModelOverridesTests.opus
    ) throws -> UserChatPersonalModelOverridesResponse {
        func row(_ context: String, _ mode: String, _ model: String) -> [String: Any] {
            ["context": context, "mode": mode, "model_config_id": model, "is_set": mode == "model"]
        }
        return try decodeJSON(UserChatPersonalModelOverridesResponse.self, [
            "enabled": enabled,
            "root": row("root", root.mode, root.model),
            "general": row("general", "deployment_default", ""),
            "explore": row("explore", "deployment_default", ""),
            "deployment_defaults": [
                "general": ["context": "general", "model_config_id": generalDefault],
                "explore": ["context": "explore", "model_config_id": ""],
            ],
        ])
    }

    func makeModel(
        organizations: [Organization]? = nil,
        overrides: UserChatPersonalModelOverridesResponse,
        catalog: OrganizationChatModelsResponse,
        log: CallLog = CallLog(),
        saveFails: Bool = false
    ) async throws -> ModelOverridesModel {
        let organizations = try organizations ?? [organization(Self.org, isDefault: true)]
        let cache = QueryCache(sleep: { _ in })
        cache.observe(QueryDefinition(key: .organizations) { organizations })
        let model = ModelOverridesModel(cache: cache, service: makeService {
            $0.personalOverrides = { _ in overrides }
            $0.chatModels = { _ in catalog }
            $0.updatePersonalOverride = { organizationID, context, request in
                log.append("\(organizationID) \(context.rawValue) \(request.mode.rawValue) \(request.modelConfigID) \(request.reasoningEffort ?? "nil")")
                if saveFails { throw StubFailure() }
            }
        })
        await until { !model.organizations.isEmpty }
        model.start()
        await until { !model.isLoading }
        return model
    }

    @Test("Default options name the organization and chat defaults the way the web does")
    func defaultOptions() async throws {
        let model = try await makeModel(overrides: overrides(), catalog: catalog())
        #expect(model.defaultOptions(.root).map(\.displayName) == ["Chat default: Sonnet 5.5"])
        #expect(model.defaultOptions(.general).map(\.displayName) == [
            "Organization default: Opus 5", "Chat default: Your current chat model",
        ])
        #expect(model.defaultOptions(.explore).first?.displayName == "Organization default: Chat default fallback")
        #expect(model.selectedOption(.general)?.id == "deployment_default")
        #expect(!model.canSave(.general))
    }

    @Test("Choosing a model picks its effort, Save sends it, and the row follows the server again")
    func saveModel() async throws {
        let log = CallLog()
        let model = try await makeModel(overrides: overrides(), catalog: catalog(), log: log)

        model.select(.root, Self.sonnet)
        #expect(model.reasoningEffort(.root) == "high")
        model.selectEffort(.root, "low")
        #expect(model.canSave(.root))
        await model.save(.root)

        #expect(log.calls == ["org-1 root model model-sonnet low"])
        #expect(model.drafts[.root] == nil)
        #expect(model.savedOverride(.root)?.isSet == true)
        #expect(model.selection(.root) == Self.sonnet)
        #expect(model.toast?.text == "Root agent model saved successfully.")
    }

    @Test("A default mode saves with an empty model ID and no effort")
    func saveDefaultMode() async throws {
        let log = CallLog()
        let model = try await makeModel(overrides: overrides(root: ("model", Self.sonnet)), catalog: catalog(), log: log)
        model.select(.root, "chat_default")
        await model.save(.root)
        #expect(log.calls == ["org-1 root chat_default  nil"])
    }

    @Test("Going back to the saved value leaves nothing to save")
    func revertClearsDraft() async throws {
        let model = try await makeModel(overrides: overrides(), catalog: catalog())
        model.select(.general, Self.opus)
        #expect(model.canSave(.general))
        model.select(.general, "deployment_default")
        #expect(model.drafts[.general] == nil)
        #expect(!model.canSave(.general))
    }

    @Test("With several organizations the toast names the organization")
    func organizationToast() async throws {
        let organizations = try [organization(Self.org, name: "Platform", isDefault: true), organization("org-2", name: "Data")]
        let model = try await makeModel(organizations: organizations, overrides: overrides(), catalog: catalog(), saveFails: true)
        #expect(model.showsOrganizationPicker)
        model.select(.explore, Self.opus)
        await model.save(.explore)
        #expect(model.toast?.text == "Failed to save Explore subagent model for \"Platform\".")
        #expect(model.drafts[.explore] != nil)
    }

    @Test("A saved model that is no longer offered shows the warning and cannot be saved again")
    func unavailableSavedModel() async throws {
        let model = try await makeModel(overrides: overrides(root: ("model", "gone")), catalog: catalog())
        #expect(model.showsUnavailableSavedModel(.root))
        #expect(model.selectedOption(.root) == nil)
        #expect(model.placeholder(.root) == "Unavailable model (gone)")
        model.selectEffort(.root, "low")
        #expect(!model.canSave(.root))
    }

    @Test("Disabled overrides lock every row; an empty catalog shows the no-models notice")
    func notices() async throws {
        let disabled = try await makeModel(overrides: overrides(enabled: false), catalog: catalog())
        #expect(!disabled.overridesEnabled)
        #expect(ModelOverridesModel.contexts.allSatisfy { disabled.isDisabled($0) })

        let empty = try await makeModel(overrides: overrides(), catalog: catalog(models: []))
        #expect(empty.showsNoModelsNotice)
        #expect(empty.defaultOptions(.general).first?.displayName == "Organization default: Unavailable model (\(Self.opus))")
    }
}
