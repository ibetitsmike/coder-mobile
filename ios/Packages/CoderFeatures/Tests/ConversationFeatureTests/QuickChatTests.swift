import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private let orgA = "10000035-0000-4000-8000-000000000053"
private let orgB = "5b7c1d2e-0000-4000-8000-0000000000b2"
private let runningWorkspace = "10000065-0000-4000-8000-000000000101"
private let forkProject = "10000029-0000-4000-8000-000000000041"

@MainActor
@Suite("Ask Coder")
struct QuickChatTests {
    @Test("Ask Coder sends the new chat page's request and leaves the page's draft and choices alone")
    func sameRequestAsThePage() async throws {
        let fixture = try NewChatFixture(
            servers: [
                ["id": "forced", "availability": "force_on"],
                ["id": "on", "availability": "default_on"],
                ["id": "off", "availability": "default_off"],
            ],
            storage: [NewChatModel.draftKey: "keep me"]
        )
        let chat = try await QuickChat.create(
            prompt: "Fix the quota endpoint",
            service: fixture.service,
            cache: fixture.cache,
            storage: fixture.storage
        )
        #expect(!chat.id.isEmpty)
        // The body of `NewChatModelTests.plainCreate`.
        #expect(fixture.createBody == #"{"client_type":"ui","content":[{"text":"Fix the quota endpoint","type":"text"}],"mcp_server_ids":["forced","on"],"model_config_id":"\#(glmID)","organization_id":"\#(orgA)","reasoning_effort":"high"}"#)
        #expect(fixture.storage.read(NewChatModel.draftKey) == "keep me")
    }

    @Test("A workspace, a project and a model reach the body without becoming the page's defaults")
    func choices() async throws {
        let fixture = try NewChatFixture(projects: true)
        let project = try #require(try await QuickChat.options(service: fixture.service, cache: fixture.cache, storage: fixture.storage).projects.first { $0.id == forkProject })
        _ = try await QuickChat.create(
            prompt: "Go",
            choices: QuickChat.Choices(workspaceID: runningWorkspace, project: project, modelID: opusID),
            service: fixture.service,
            cache: fixture.cache,
            storage: fixture.storage
        )
        let body = try #require(fixture.createBody)
        #expect(body.contains(#""workspace_id":"\#(runningWorkspace)""#))
        #expect(body.contains(#""project_id":"\#(forkProject)""#))
        #expect(body.contains(#""model_config_id":"\#(opusID)""#))
        #expect(fixture.storage.read(NewChatModel.workspaceKey) == nil)
    }

    @Test("The options are the page's workspaces, projects and models")
    func options() async throws {
        let fixture = try NewChatFixture(projects: true)
        let options = try await QuickChat.options(service: fixture.service, cache: fixture.cache, storage: fixture.storage)
        #expect(options.workspaces.contains { $0.id == runningWorkspace })
        #expect(options.projects.map(\.name) == ["Maintainer", "Web app"])
        #expect(options.models.contains { $0.id == glmID })
        #expect(options.models.contains { $0.id == opusID })
    }

    @Test("A workspace the page does not offer fails before any create")
    func unavailableWorkspace() async throws {
        let fixture = try NewChatFixture()
        await #expect(throws: QuickChat.Failure.unavailable) {
            try await QuickChat.create(
                prompt: "Go",
                choices: QuickChat.Choices(workspaceID: "gone"),
                service: fixture.service,
                cache: fixture.cache,
                storage: fixture.storage
            )
        }
        #expect(fixture.createBody == nil)
    }

    @Test("With a cold cache, a workspace choice waits for the first workspace load")
    func coldCacheWaitsForWorkspaces() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let captured = try NewChatFixture.capturedWorkspaces()
        let fixture = try NewChatFixture(workspaces: {
            for await _ in gate { break }
            return captured
        })
        let service = fixture.service
        let cache = fixture.cache
        let storage = fixture.storage
        let create = Task { @MainActor in
            try await QuickChat.create(
                prompt: "Go",
                choices: QuickChat.Choices(workspaceID: runningWorkspace),
                service: service,
                cache: cache,
                storage: storage
            )
        }
        // Long enough for every other load of the page to settle.
        try await Task.sleep(for: .seconds(1))
        #expect(fixture.createBody == nil)
        open.yield()
        _ = try await create.value
        let body = try #require(fixture.createBody)
        #expect(body.contains(#""workspace_id":"\#(runningWorkspace)""#))
    }

    @Test("Cached overrides whose refetch failed still create the chat")
    func cachedOverridesWithFailedRefetch() async throws {
        let fixture = try NewChatFixture(modelOverrides: { _ in throw URLError(.notConnectedToInternet) })
        let key = QueryKey.userChatPersonalModelOverrides(organizationID: orgA)
        let overrides = try NewChatFixture.overrides(root: ["mode": "chat_default", "model_config_id": "", "is_set": false])
        fixture.cache.setData(key, as: UserChatPersonalModelOverridesResponse.self) { _ in overrides }
        fixture.cache.observe(QueryDefinition(key: key) { () async throws -> UserChatPersonalModelOverridesResponse in throw URLError(.notConnectedToInternet) })
        try await fixture.until { fixture.cache.state(key).status == .error }
        fixture.cache.release(key)

        let chat = try await QuickChat.create(prompt: "Go", service: fixture.service, cache: fixture.cache, storage: fixture.storage)
        #expect(!chat.id.isEmpty)
        #expect(fixture.createBody?.contains(#""model_config_id":"\#(glmID)""#) == true)
    }

    @Test("A cached permitted list whose refetch failed still creates the chat")
    func cachedPermittedOrganizationsWithFailedRefetch() async throws {
        let fixture = try NewChatFixture(organizations: [["id": orgB, "name": "b"]])
        let organizations = try await fixture.service.organizations()
        fixture.cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in organizations }
        fixture.server.fail("authcheck", with: URLError(.notConnectedToInternet))
        fixture.cache.observe(QueryDefinition(key: NewChatModel.permittedOrganizationsKey) { () async throws -> [Organization] in throw URLError(.notConnectedToInternet) })
        try await fixture.until { fixture.cache.state(NewChatModel.permittedOrganizationsKey).status == .error }
        fixture.cache.release(NewChatModel.permittedOrganizationsKey)

        let chat = try await QuickChat.create(prompt: "Go", service: fixture.service, cache: fixture.cache, storage: fixture.storage)
        #expect(!chat.id.isEmpty)
        #expect(fixture.createBody?.contains(#""organization_id":"\#(orgA)""#) == true)
    }

    @Test("No permitted organization is denied")
    func denied() async throws {
        let fixture = try NewChatFixture(organizations: [["id": orgB, "name": "b"]], permitted: [])
        await #expect(throws: QuickChat.Failure.denied) {
            try await QuickChat.create(prompt: "Go", service: fixture.service, cache: fixture.cache, storage: fixture.storage)
        }
    }

    @Test("A failed create answers with the server's message")
    func createFailure() async throws {
        let fixture = try NewChatFixture()
        fixture.server.fail("create", with: APIError.http(status: 403, response: APIErrorResponse(message: "Blocked by policy", kind: "hook_denied"), body: nil))
        await #expect(throws: QuickChat.Failure.failed("Blocked by policy")) {
            try await QuickChat.create(prompt: "Go", service: fixture.service, cache: fixture.cache, storage: fixture.storage)
        }
    }
}
