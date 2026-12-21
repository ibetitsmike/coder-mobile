import Foundation
import Testing
@testable import CoderModels

private func catalog(providers: [(id: String, type: String, enabled: Bool, available: Bool)], unsupported: [(String, String)] = []) -> OrganizationChatModelsResponse {
    let rows = providers.map {
        #"{"id":"\#($0.id)","type":"\#($0.type)","display_name":"","icon":"","enabled":\#($0.enabled),"has_api_key":true,"has_user_api_key":false,"has_effective_api_key":true,"allow_user_api_key":false,"available":\#($0.available)}"#
    }
    let unsupportedRows = unsupported.map { #"{"provider":"\#($0.0)","display_name":"\#($0.1)"}"# }
    let json = #"{"models":[],"providers":[\#(rows.joined(separator: ","))],"unsupported_providers":[\#(unsupportedRows.joined(separator: ","))]}"#
    return try! WireJSON.decoder.decode(OrganizationChatModelsResponse.self, from: Data(json.utf8))
}

/// `AgentSetupNotice.tsx` and the provider helpers in `modelOptions.ts`.
@Suite("Agent setup notice")
struct AgentSetupTests {
    @Test("Provider count keeps enabled providers the catalog reports available")
    func providerCount() {
        let providers = [
            AIProvider(id: "a", type: "anthropic", name: "a", displayName: "A", enabled: true),
            AIProvider(id: "b", type: "openai", name: "b", displayName: "B", enabled: false),
            AIProvider(id: "c", type: "openai", name: "c", displayName: "C", enabled: true),
        ]
        let models = catalog(providers: [("a", "anthropic", true, true), ("b", "openai", true, true), ("c", "openai", true, false)])
        #expect(countConfiguredProviderConfigs(providers, catalog: models) == 1)
        #expect(countConfiguredProviderConfigs(nil, catalog: models) == 0)
    }

    @Test("Unsupported names show only when no supported provider is enabled")
    func unsupportedNames() {
        let onlyCopilot = catalog(providers: [("x", "Copilot", true, false)], unsupported: [("copilot", " GitHub Copilot "), ("other", " ")])
        #expect(unsupportedProviderNames(onlyCopilot) == ["GitHub Copilot", "other"])
        let withSupported = catalog(providers: [("x", "copilot", true, false), ("a", "anthropic", true, true)], unsupported: [("copilot", "GitHub Copilot")])
        #expect(unsupportedProviderNames(withSupported).isEmpty)
        #expect(unsupportedProviderNames(catalog(providers: [])).isEmpty)
    }

    @Test("Provider lists join with and and a serial comma")
    func providerList() {
        #expect(formatProviderList(["A"]) == "A")
        #expect(formatProviderList(["A", "B"]) == "A and B")
        #expect(formatProviderList(["A", "B", "C"]) == "A, B, and C")
    }

    @Test("Counts gate the notice: admins need both loaded, members need models")
    func gating() {
        func resolve(_ isAdmin: Bool, _ providers: Int?, _ models: Int?) -> AgentSetupNotice? {
            AgentSetupNotice.resolve(isAdmin: isAdmin, providerCount: providers, modelCount: models, unsupportedProviderNames: [], aiGatewayDisabled: false)
        }
        #expect(resolve(true, nil, 0) == nil)
        #expect(resolve(true, 0, nil) == nil)
        #expect(resolve(true, 1, 1) == nil)
        #expect(resolve(true, 0, 0) == .setUpProvider(needsModel: true))
        #expect(resolve(true, 0, 2) == .setUpProvider(needsModel: false))
        #expect(resolve(true, 2, 0) == .setUpModel)
        #expect(resolve(false, nil, nil) == nil)
        #expect(resolve(false, nil, 1) == nil)
        #expect(resolve(false, nil, 0) == .modelsUnavailable)
    }

    @Test("A disabled gateway wins, then unsupported providers")
    func precedence() {
        #expect(AgentSetupNotice.resolve(isAdmin: false, providerCount: nil, modelCount: nil, unsupportedProviderNames: [], aiGatewayDisabled: true) == .aiGatewayDisabled)
        #expect(AgentSetupNotice.resolve(isAdmin: true, providerCount: 0, modelCount: 0, unsupportedProviderNames: ["GitHub Copilot"], aiGatewayDisabled: false)
            == .unsupportedProviders(names: ["GitHub Copilot"], isAdmin: true))
        #expect(AgentSetupNotice.resolve(isAdmin: false, providerCount: nil, modelCount: 0, unsupportedProviderNames: ["GitHub Copilot"], aiGatewayDisabled: false)
            == .unsupportedProviders(names: ["GitHub Copilot"], isAdmin: false))
    }

    @Test("The gateway counts as disabled only when aibridge is entitled and off")
    func gateway() {
        func entitlements(_ entitlement: Entitlement, enabled: Bool) -> Entitlements {
            Entitlements(features: ["aibridge": Feature(entitlement: entitlement, enabled: enabled)], hasLicense: true)
        }
        #expect(entitlements(.entitled, enabled: false).isAIGatewayDisabled)
        #expect(entitlements(.gracePeriod, enabled: false).isAIGatewayDisabled)
        #expect(!entitlements(.entitled, enabled: true).isAIGatewayDisabled)
        #expect(!entitlements(.notEntitled, enabled: false).isAIGatewayDisabled)
        #expect(!Entitlements.unlicensed.isAIGatewayDisabled)
    }
}
