import Foundation
import Testing
@testable import CoderAPI
import CoderModels

@Suite("New chat request builders")
struct NewChatRequestTests {
    let orgID = "5a3c1f9e-0000-4000-8000-000000000001"

    @Test("createChat minimal body carries organization_id, content and client_type")
    func createChatMinimal() {
        expectGolden(
            API.createChat(
                request: CreateChatRequest(
                    organizationID: orgID,
                    content: [.text("hello")],
                    clientType: .ui
                )
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats",
            body: """
            {"organization_id":"5a3c1f9e-0000-4000-8000-000000000001","content":[{"type":"text","text":"hello"}],"client_type":"ui"}
            """
        )
    }

    @Test("createChat full body carries every optional field")
    func createChatFull() {
        expectGolden(
            API.createChat(
                request: CreateChatRequest(
                    organizationID: orgID,
                    content: [.text("work on the fix")],
                    title: "Fix login",
                    workspaceID: "11111111-1111-1111-1111-111111111111",
                    projectID: "22222222-2222-2222-2222-222222222222",
                    modelConfigID: "m1",
                    reasoningEffort: "high",
                    mcpServerIDs: ["mcp1", "mcp2"],
                    planMode: .plan,
                    clientType: .ui
                )
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats",
            body: """
            {"organization_id":"5a3c1f9e-0000-4000-8000-000000000001","content":[{"type":"text","text":"work on the fix"}],"title":"Fix login","workspace_id":"11111111-1111-1111-1111-111111111111","project_id":"22222222-2222-2222-2222-222222222222","model_config_id":"m1","reasoning_effort":"high","mcp_server_ids":["mcp1","mcp2"],"plan_mode":"plan","client_type":"ui"}
            """
        )
    }

    @Test("getWorkspaces sends q and a zero limit")
    func getWorkspaces() {
        expectGolden(
            API.getWorkspaces(q: "owner:me", limit: 0),
            method: "GET",
            url: "https://coder.example.com/api/v2/workspaces?q=owner%3Ame&limit=0"
        )
        expectGolden(
            API.getWorkspaces(),
            method: "GET",
            url: "https://coder.example.com/api/v2/workspaces"
        )
    }

    @Test("getMCPServerConfigs percent-encodes the organization id")
    func getMCPServerConfigs() {
        expectGolden(
            API.getMCPServerConfigs(organizationID: orgID),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/\(orgID)/mcp-servers"
        )
        expectGolden(
            API.getMCPServerConfigs(organizationID: "org 1/x"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/org%201%2Fx/mcp-servers"
        )
    }

    @Test("getAIProviders lists the deployment's providers")
    func getAIProviders() {
        expectGolden(API.getAIProviders(), method: "GET", url: "https://coder.example.com/api/v2/ai/providers")
    }

    @Test("getUserChatPersonalModelOverrides defaults to the me member")
    func getUserChatPersonalModelOverrides() {
        expectGolden(
            API.getUserChatPersonalModelOverrides(organizationID: orgID),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/\(orgID)/members/me/chats/model-overrides"
        )
        expectGolden(
            API.getUserChatPersonalModelOverrides(organizationID: orgID, user: "dev 1"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/\(orgID)/members/dev%201/chats/model-overrides"
        )
    }
}