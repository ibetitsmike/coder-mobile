import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// The captured catalog, with every provider unavailable for `reason`
/// when it is set.
private func catalog(unavailable reason: String? = nil, dropModels: Bool = false) throws -> OrganizationChatModelsResponse {
    let json = try JSONSerialization.jsonObject(with: Fixture.data("chat-models", "captured-local")) as! [String: Any]
    var body = json["body"] as! [String: Any]
    if let reason {
        body["providers"] = (body["providers"] as! [[String: Any]]).map {
            $0.merging(["available": false, "unavailable_reason": reason]) { $1 }
        }
    }
    if dropModels { body["models"] = [] }
    return try WireJSON.decoder.decode(OrganizationChatModelsResponse.self, from: JSONSerialization.data(withJSONObject: body))
}

private let removedModelID = "5c1b2f0e-0000-4000-8000-00000000d052"

@MainActor
@Suite("Model notices (AgentChatPage.tsx:461-478, ModelSelectorHelp.tsx:10-37)")
struct ModelNoticeTests {
    private func started(_ chat: [String: Any] = [:]) async throws -> ComposerFixture {
        let fixture = try ComposerFixture(chat: chat)
        try await fixture.start()
        return fixture
    }

    private func set(_ fixture: ComposerFixture, _ catalog: OrganizationChatModelsResponse) throws {
        let chat = try #require(fixture.conversation.chat)
        fixture.cache.setData(.organizationChatModels(organizationID: chat.organizationID), as: OrganizationChatModelsResponse.self) { _ in catalog }
    }

    private func fail(_ fixture: ComposerFixture) async throws {
        let chat = try #require(fixture.conversation.chat)
        let key = QueryKey.organizationChatModels(organizationID: chat.organizationID)
        fixture.cache.observe(QueryDefinition(key: key) { () async throws -> OrganizationChatModelsResponse in
            throw APIError.http(status: 500, response: APIErrorResponse(message: "Internal error.", detail: "database is down"), body: nil)
        })
        await fixture.cache.refetch(key)
    }

    @Test("No notice or help for a usable last model")
    func usable() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        let composer = fixture.composer
        #expect(composer.unavailableModelNotice == nil)
        #expect(composer.modelCatalogError == nil)
        #expect(!composer.showsAPIKeysHelp)
    }

    @Test("A removed last model with other options")
    func unavailableWithOptions() async throws {
        let fixture = try await started(["last_model_config_id": removedModelID])
        defer { fixture.stop() }
        let composer = fixture.composer
        #expect(composer.unavailableModelNotice == "The model used by this chat is not available. A usable model is selected for new messages.")
        #expect(composer.hasModelOptions)
    }

    @Test("A removed last model and no options: user fixable or not")
    func unavailableWithoutOptions() async throws {
        let fixture = try await started(["last_model_config_id": removedModelID])
        defer { fixture.stop() }
        try set(fixture, catalog(unavailable: "user_api_key_required"))
        #expect(fixture.composer.unavailableModelNotice == "The model used by this chat is not available. Add your API key in provider settings to enable models.")
        #expect(fixture.composer.showsAPIKeysHelp)
        try set(fixture, catalog(unavailable: "missing_api_key"))
        #expect(fixture.composer.unavailableModelNotice == "The model used by this chat is not available. Generation is disabled because no usable model is available.")
        #expect(!fixture.composer.showsAPIKeysHelp)
    }

    @Test("No usable model at all, with no last model: user fixable or not")
    func noneUsable() async throws {
        let fixture = try await started(["last_model_config_id": ""])
        defer { fixture.stop() }
        try set(fixture, catalog(unavailable: "user_api_key_required"))
        #expect(fixture.composer.unavailableModelNotice == "No usable chat model is available. Add your API key in provider settings to enable models.")
        #expect(fixture.composer.isInputDisabled)
        try set(fixture, catalog(unavailable: "missing_api_key"))
        #expect(fixture.composer.unavailableModelNotice == "No usable chat model is currently available. Generation is disabled.")
    }

    @Test("An unset or nil UUID last model is not unavailable")
    func unsetLastModel() async throws {
        for ref in ["", "00000000-0000-0000-0000-000000000000"] {
            let fixture = try await started(["last_model_config_id": ref])
            defer { fixture.stop() }
            #expect(fixture.composer.unavailableModelNotice == nil)
        }
    }

    @Test("The help needs configured models: an empty catalog shows only the notice")
    func helpNeedsModels() async throws {
        let fixture = try await started(["last_model_config_id": ""])
        defer { fixture.stop() }
        try set(fixture, catalog(unavailable: "user_api_key_required", dropModels: true))
        #expect(!fixture.composer.showsAPIKeysHelp)
        #expect(fixture.composer.unavailableModelNotice == "No usable chat model is available. Add your API key in provider settings to enable models.")
    }

    @Test("Nothing while the catalog loads")
    func pending() async throws {
        let fixture = try await started(["last_model_config_id": removedModelID])
        defer { fixture.stop() }
        let chat = try #require(fixture.conversation.chat)
        fixture.cache.reset(.key(.organizationChatModels(organizationID: chat.organizationID)))
        #expect(fixture.composer.isModelCatalogLoading)
        #expect(fixture.composer.unavailableModelNotice == nil)
        #expect(!fixture.composer.showsAPIKeysHelp)
        #expect(fixture.composer.modelCatalogError == nil)
    }

    @Test("A catalog error replaces the notice, also after good data")
    func errorAfterData() async throws {
        let fixture = try await started(["last_model_config_id": removedModelID])
        defer { fixture.stop() }
        #expect(fixture.composer.unavailableModelNotice != nil)
        try await fail(fixture)
        #expect(fixture.composer.modelCatalog != nil)
        #expect(fixture.composer.modelCatalogError?.message == "Internal error.")
        #expect(fixture.composer.modelCatalogError?.detail == "database is down")
        #expect(fixture.composer.unavailableModelNotice == nil)

        try set(fixture, catalog())
        #expect(fixture.composer.modelCatalogError == nil)
        #expect(fixture.composer.unavailableModelNotice != nil)
    }

    @Test("A catalog error with no data shows only the error")
    func errorWithoutData() async throws {
        let fixture = try await started(["last_model_config_id": removedModelID])
        defer { fixture.stop() }
        let chat = try #require(fixture.conversation.chat)
        fixture.cache.reset(.key(.organizationChatModels(organizationID: chat.organizationID)))
        try await fail(fixture)
        #expect(fixture.composer.modelCatalogError != nil)
        #expect(fixture.composer.unavailableModelNotice == nil)
        #expect(!fixture.composer.showsAPIKeysHelp)
    }

    @Test("Chat updates that keep the model leave the notice text as it was")
    func stableAcrossUpdates() async throws {
        let fixture = try await started(["last_model_config_id": removedModelID])
        defer { fixture.stop() }
        let chat = try #require(fixture.conversation.chat)
        let before = fixture.composer.unavailableModelNotice
        fixture.cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { current in
            var updated = current ?? chat
            updated.title = "Renamed while streaming"
            return updated
        }
        #expect(fixture.composer.unavailableModelNotice == before)
    }

    @Test("New chat shows the help once the organization settles")
    func newChatHelp() async throws {
        let fixture = try NewChatFixture()
        #expect(!fixture.model.showsAPIKeysHelp)
        try await fixture.start()
        defer { fixture.stop() }
        #expect(!fixture.model.showsAPIKeysHelp)
        let organizationID = try #require(fixture.model.effectiveOrganization?.id)
        let fixable = try catalog(unavailable: "user_api_key_required")
        fixture.cache.setData(.organizationChatModels(organizationID: organizationID), as: OrganizationChatModelsResponse.self) { _ in fixable }
        #expect(fixture.model.showsAPIKeysHelp)
        let disabled = try catalog(unavailable: "missing_api_key")
        fixture.cache.setData(.organizationChatModels(organizationID: organizationID), as: OrganizationChatModelsResponse.self) { _ in disabled }
        #expect(!fixture.model.showsAPIKeysHelp)
    }
}
