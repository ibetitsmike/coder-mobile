import CoderModels
import Foundation
import QueryCache
import SkillsKit
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Settings root row values (O4)")
struct SettingsRowValuesTests {
    func skill(_ name: String) throws -> SkillMetadata {
        try decodeJSON(SkillMetadata.self, [
            "id": "skill-\(name)", "name": name, "description": "", "enabled": true, "display_name": "",
            "action": false, "model_invocable": true,
            "created_at": "2026-06-15T11:00:00Z", "updated_at": "2026-06-15T11:00:00Z",
        ])
    }

    @Test("Rows show the default model, the skill count and the MCP sign-ins once loaded")
    func values() async throws {
        let organizations = try [organization(ModelOverridesTests.org, isDefault: true)]
        let catalog = try ModelOverridesTests().catalog()
        let mcp = MCPConnectionsTests()
        let servers = try [
            mcp.server("github", connected: true), mcp.server("linear"), mcp.server("docs", auth: "none"),
            mcp.server("off", enabled: false),
        ]
        let skills = try ["review-go", "triage"].map(skill)
        let org = ModelOverridesTests.org
        let model = AgentSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.organizations = { organizations }
            $0.memberOrganizationIDs = { [org] }
            $0.chatModels = { _ in catalog }
            $0.mcpServers = { _ in servers }
            $0.personalSkills.list = { skills }
        }, deploymentURL: URL(string: "https://coder.example.com")!)
        model.start()
        await until { model.organizations != nil }
        model.start()
        await until { model.rowValue(.mcpConnections) != nil && model.rowValue(.agents) != nil && model.rowValue(.skills) != nil }
        #expect(model.rowValue(.agents) == "Sonnet 5.5")
        #expect(model.rowValue(.skills) == "2")
        #expect(model.rowValue(.mcpConnections) == "1 of 2")
        #expect(model.rowValue(.general) == nil)
    }

    @Test("A failed load shows no value")
    func failures() async throws {
        let organizations = try [organization(ModelOverridesTests.org, isDefault: true)]
        let model = AgentSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.organizations = { organizations }
            $0.personalSkills.list = { throw StubFailure() }
        }, deploymentURL: URL(string: "https://coder.example.com")!)
        model.start()
        await until { model.organizations != nil }
        model.start()
        for _ in 0..<50 { await Task.yield() }
        #expect(model.rowValue(.agents) == nil)
        #expect(model.rowValue(.skills) == nil)
        #expect(model.rowValue(.mcpConnections) == nil)
    }
}
