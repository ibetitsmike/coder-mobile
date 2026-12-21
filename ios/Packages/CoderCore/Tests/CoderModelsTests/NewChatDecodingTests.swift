import Foundation
import Testing
@testable import CoderModels

@Suite("New chat model decoding")
struct NewChatDecodingTests {
    @Test("MCPServerConfig decodes every field and ignores admin-only extras")
    func mcpServerConfig() throws {
        let payload = """
        {
          "id": "aa11bb22-0000-4000-8000-000000000001",
          "organization_id": "5a3c1f9e-0000-4000-8000-000000000001",
          "display_name": "GitHub",
          "slug": "github",
          "description": "GitHub MCP server",
          "icon_url": "/icons/github.svg",
          "transport": "streamable_http",
          "url": "https://mcp.example.com/github",
          "auth_type": "oauth2",
          "oauth2_client_id": "client-1",
          "has_oauth2_secret": true,
          "oauth2_scopes": "repo read:user",
          "api_key_header": "",
          "has_api_key": false,
          "has_custom_headers": false,
          "tool_allow_list": ["get_pull_request"],
          "tool_deny_list": [],
          "availability": "default_on",
          "enabled": true,
          "model_intent": true,
          "allow_in_plan_mode": false,
          "forward_coder_headers": true,
          "has_signing_secret": false,
          "created_at": "2026-11-19T12:00:00Z",
          "updated_at": "2026-11-19T13:00:00Z",
          "auth_connected": true
        }
        """
        let config = try WireJSON.decoder.decode(MCPServerConfig.self, from: Data(payload.utf8))
        #expect(config.id == "aa11bb22-0000-4000-8000-000000000001")
        #expect(config.organizationID == "5a3c1f9e-0000-4000-8000-000000000001")
        #expect(config.displayName == "GitHub")
        #expect(config.slug == "github")
        #expect(config.description == "GitHub MCP server")
        #expect(config.iconURL == "/icons/github.svg")
        #expect(config.transport == "streamable_http")
        #expect(config.url == "https://mcp.example.com/github")
        #expect(config.authType == "oauth2")
        #expect(config.availability == "default_on")
        #expect(config.enabled)
        #expect(config.modelIntent)
        #expect(!config.allowInPlanMode)
        #expect(config.authConnected)
        #expect(config.createdAt != config.updatedAt)
    }

    @Test("UserChatPersonalModelOverridesResponse decodes root, general, explore and deployment defaults")
    func userOverrides() throws {
        let payload = """
        {
          "enabled": true,
          "root": {
            "context": "root",
            "mode": "model",
            "model_config_id": "m1",
            "reasoning_effort": "high",
            "is_set": true
          },
          "general": {
            "context": "general",
            "mode": "chat_default",
            "model_config_id": "m2",
            "is_set": false
          },
          "explore": {
            "context": "explore",
            "mode": "deployment_default",
            "model_config_id": "m3",
            "is_set": false
          },
          "deployment_defaults": {
            "general": {"context": "general", "model_config_id": "dg"},
            "explore": {"context": "explore", "model_config_id": "de", "reasoning_effort": "low"}
          }
        }
        """
        let response = try WireJSON.decoder.decode(UserChatPersonalModelOverridesResponse.self, from: Data(payload.utf8))
        #expect(response.enabled)
        #expect(response.root.context == .root)
        #expect(response.root.mode == .model)
        #expect(response.root.modelConfigID == "m1")
        #expect(response.root.reasoningEffort == "high")
        #expect(response.root.isSet)
        #expect(response.general.mode == .chatDefault)
        #expect(!response.general.isSet)
        #expect(response.explore.mode == .deploymentDefault)
        #expect(response.deploymentDefaults.general.modelConfigID == "dg")
        #expect(response.deploymentDefaults.general.reasoningEffort == nil)
        #expect(response.deploymentDefaults.explore.reasoningEffort == "low")
    }
}