import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private final class ProviderCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func record() { lock.withLock { count += 1 } }
}

private func emptyCatalog() throws -> OrganizationChatModelsResponse {
    try WireJSON.decoder.decode(OrganizationChatModelsResponse.self, from: Data(#"""
    {"models":[],"providers":[{"id":"p1","type":"anthropic","display_name":"Anthropic","icon":"","enabled":true,"has_api_key":true,"has_user_api_key":false,"has_effective_api_key":true,"allow_user_api_key":false,"available":true}],"unsupported_providers":[]}
    """#.utf8))
}

/// The composer's setup notice inputs (`AgentChatPage.tsx:193-247`).
@MainActor
@Suite("Agent setup model")
struct AgentSetupModelTests {
    private func run(_ model: AgentSetupModel, until condition: @MainActor () -> Bool) async throws -> Task<Void, Never> {
        let task = Task { await model.observe() }
        for _ in 0..<400 {
            if condition() { return task }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
        return task
    }

    @Test("An admin's notice waits for the permission and the providers, then counts configured providers")
    func admin() async throws {
        let cache = QueryCache()
        let calls = ProviderCalls()
        let provider = AIProvider(id: "p1", type: "anthropic", name: "anthropic", displayName: "Anthropic", enabled: true)
        let model = AgentSetupModel(service: AgentSetupService(
            canConfigure: { true },
            aiProviders: { calls.record(); return [provider] },
            entitlements: nil,
            deploymentURL: URL(string: "https://coder.example.com")
        ), cache: cache)
        let catalog = try emptyCatalog()
        #expect(model.notice(catalog: catalog, modelCount: 0) == nil)
        let task = try await run(model) { cache.data(.aiProviders, as: [AIProvider].self) != nil }
        defer { task.cancel() }
        #expect(model.isAdmin == true)
        #expect(calls.value == 1)
        #expect(model.notice(catalog: catalog, modelCount: 0) == .setUpModel)
        #expect(model.notice(catalog: nil, modelCount: nil) == nil)
        #expect(model.webURL("ai/settings/models", query: [URLQueryItem(name: "org", value: "coder")])?.absoluteString
            == "https://coder.example.com/ai/settings/models?org=coder")
    }

    @Test("A member never lists providers and sees a notice only once the catalog has no models")
    func member() async throws {
        let cache = QueryCache()
        let calls = ProviderCalls()
        let model = AgentSetupModel(service: AgentSetupService(
            canConfigure: { false },
            aiProviders: { calls.record(); return [] },
            entitlements: nil,
            deploymentURL: nil
        ), cache: cache)
        let task = try await run(model) { model.isAdmin != nil }
        defer { task.cancel() }
        #expect(model.isAdmin == false)
        #expect(model.notice(catalog: nil, modelCount: nil) == nil)
        #expect(model.notice(catalog: try emptyCatalog(), modelCount: 0) == .modelsUnavailable)
        #expect(model.notice(catalog: try emptyCatalog(), modelCount: 1) == nil)
        #expect(calls.value == 0)
    }

    @Test("A failed permission check counts as a member")
    func failedCheck() async throws {
        let model = AgentSetupModel(service: AgentSetupService(
            canConfigure: { throw CancellationError() }, aiProviders: { [] }, entitlements: nil, deploymentURL: nil
        ), cache: QueryCache())
        let task = try await run(model) { model.isAdmin != nil }
        defer { task.cancel() }
        #expect(model.isAdmin == false)
    }

    @Test("A disabled AI Gateway shows its notice at once and disables the new chat composer")
    func gatewayDisabled() async throws {
        let disabled = Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: false)], hasLicense: true)
        let fixture = try NewChatFixture(entitlements: disabled)
        defer { fixture.stop() }
        try await fixture.start()
        #expect(fixture.model.setupNotice == .aiGatewayDisabled)
        #expect(fixture.model.isInputDisabled)
    }

    @Test("An entitled, enabled gateway leaves the new chat composer usable")
    func gatewayEnabled() async throws {
        let enabled = Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: true)], hasLicense: true)
        let fixture = try NewChatFixture(entitlements: enabled)
        defer { fixture.stop() }
        try await fixture.start()
        #expect(fixture.model.setupNotice == nil)
        #expect(!fixture.model.isInputDisabled)
    }
}
