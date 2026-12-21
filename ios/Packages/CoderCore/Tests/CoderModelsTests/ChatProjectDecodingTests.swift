import Foundation
import Testing
@testable import CoderModels

@Suite("ChatProject decoding")
struct ChatProjectDecodingTests {
    @Test("ChatProject decodes every required field and omittable ones")
    func project() throws {
        let payload = """
        {
          "id": "9b8a7968-0000-4000-8000-000000000001",
          "organization_id": "5a3c1f9e-0000-4000-8000-000000000001",
          "owner_id": "1f2e3d4c-0000-4000-8000-000000000001",
          "name": "iOS work",
          "description": "Chats for the iOS app",
          "icon": "/emojis/1f4bb.png",
          "limit_templates": true,
          "templates": [
            {"id": "aa11bb22-0000-4000-8000-000000000001", "name": "ios-dev", "display_name": "iOS Dev", "icon": "/emojis/1f4f1.png"}
          ],
          "hidden_template_count": 2,
          "default_template": {"template_id": "aa11bb22-0000-4000-8000-000000000001", "preset_id": "cc33dd44-0000-4000-8000-000000000001", "parameters": {"region": "us-east-1"}},
          "member_count": 3,
          "group_count": 1,
          "shared_with_everyone": true,
          "created_at": "2026-11-19T12:00:00Z",
          "updated_at": "2026-11-19T13:00:00Z",
          "permissions": {"update": true, "delete": false, "share": true}
        }
        """
        let project = try WireJSON.decoder.decode(ChatProject.self, from: Data(payload.utf8))
        #expect(project.id == "9b8a7968-0000-4000-8000-000000000001")
        #expect(project.name == "iOS work")
        #expect(project.limitTemplates)
        #expect(project.templates.count == 1)
        #expect(project.templates[0].displayName == "iOS Dev")
        #expect(project.hiddenTemplateCount == 2)
        let defaultTemplate = try #require(project.defaultTemplate)
        #expect(defaultTemplate.templateID == "aa11bb22-0000-4000-8000-000000000001")
        #expect(defaultTemplate.presetID == "cc33dd44-0000-4000-8000-000000000001")
        #expect(defaultTemplate.parameters == ["region": "us-east-1"])
        #expect(project.permissions == ChatProjectPermissions(update: true, delete: false, share: true))
        #expect(project.createdAt != project.updatedAt)
        #expect(project.memberCount == 3)
        #expect(project.groupCount == 1)
        #expect(project.sharedWithEveryone)
    }

    @Test("ChatProject default_template is omitted when the caller cannot see it")
    func projectWithoutDefaultTemplate() throws {
        let payload = """
        {
          "id": "9b8a7968-0000-4000-8000-000000000002",
          "organization_id": "5a3c1f9e-0000-4000-8000-000000000001",
          "owner_id": "1f2e3d4c-0000-4000-8000-000000000001",
          "name": "empty",
          "description": "",
          "icon": "",
          "limit_templates": false,
          "templates": [],
          "hidden_template_count": 0,
          "created_at": "2026-11-19T12:00:00Z",
          "updated_at": "2026-11-19T13:00:00Z",
          "permissions": {"update": false, "delete": false, "share": false}
        }
        """
        let project = try WireJSON.decoder.decode(ChatProject.self, from: Data(payload.utf8))
        #expect(project.defaultTemplate == nil)
        #expect(project.templates.isEmpty)
        #expect(project.permissions == ChatProjectPermissions(update: false, delete: false, share: false))
        // A server older than the pins omits the sharing counts.
        #expect(project.memberCount == 0)
        #expect(project.groupCount == 0)
        #expect(!project.sharedWithEveryone)
    }

    @Test("ChatProjectSummary decodes a pinned summary and an unpinned one without activity")
    func summaries() throws {
        let payload = """
        [
          {"project_id": "p1", "pinned": true, "pin_order": 2, "own_chat_count": 7, "own_unread_count": 3,
           "own_running": true, "own_needs_attention": true, "last_activity_at": "2026-11-19T12:00:00Z"},
          {"project_id": "p2", "pinned": false, "pin_order": 0, "own_chat_count": 0, "own_unread_count": 0,
           "own_running": false, "own_needs_attention": false}
        ]
        """
        let summaries = try WireJSON.decoder.decode([ChatProjectSummary].self, from: Data(payload.utf8))
        #expect(summaries.count == 2)
        #expect(summaries[0] == ChatProjectSummary(
            projectID: "p1", pinned: true, pinOrder: 2, ownChatCount: 7, ownUnreadCount: 3,
            ownRunning: true, ownNeedsAttention: true, lastActivityAt: summaries[0].lastActivityAt
        ))
        #expect(summaries[0].lastActivityAt != nil)
        #expect(summaries[1] == ChatProjectSummary(projectID: "p2"))
    }

    @Test("OrganizationChatModelsResponse decodes models, providers and unsupported providers")
    func organizationChatModels() throws {
        let payload = """
        {
          "models": [
            {
              "id": "7e6d5c4b-0000-4000-8000-000000000001",
              "organization_id": "5a3c1f9e-0000-4000-8000-000000000001",
              "ai_provider_id": "3c2b1a09-0000-4000-8000-000000000001",
              "model": "claude-opus-4-6",
              "display_name": "Claude Opus 4.6",
              "enabled": true,
              "is_default": true,
              "context_limit": 200000,
              "compression_threshold": 160000,
              "model_config": {"max_output_tokens": 32000},
              "reasoning_efforts": ["low", "medium", "high"],
              "computer_use_provider": "anthropic",
              "created_at": "2026-11-19T12:00:00Z",
              "updated_at": "2026-11-19T13:00:00Z"
            }
          ],
          "providers": [
            {
              "id": "3c2b1a09-0000-4000-8000-000000000001",
              "type": "anthropic",
              "display_name": "Anthropic",
              "icon": "/emojis/1f916.png",
              "enabled": true,
              "has_api_key": true,
              "has_user_api_key": false,
              "has_effective_api_key": true,
              "allow_user_api_key": true,
              "available": true,
              "unavailable_reason": "missing_api_key"
            },
            {
              "id": "3c2b1a09-0000-4000-8000-000000000002",
              "type": "openai",
              "display_name": "OpenAI",
              "icon": "/emojis/1f4a1.png",
              "enabled": false,
              "has_api_key": false,
              "has_user_api_key": false,
              "has_effective_api_key": false,
              "allow_user_api_key": false,
              "available": false,
              "unavailable_reason": "provider_fetch_failed"
            }
          ],
          "unsupported_providers": [
            {"provider": "copilot", "display_name": "Copilot"}
          ]
        }
        """
        let response = try WireJSON.decoder.decode(OrganizationChatModelsResponse.self, from: Data(payload.utf8))
        #expect(response.models.count == 1)
        let model = try #require(response.models.first)
        #expect(model.displayName == "Claude Opus 4.6")
        #expect(model.isDefault)
        #expect(model.contextLimit == 200_000)
        #expect(model.computerUseProvider == .anthropic)
        #expect(model.reasoningEfforts == ["low", "medium", "high"])
        let config = try #require(model.modelConfig)
        #expect(config["max_output_tokens"]?.doubleValue == 32_000)

        #expect(response.providers.count == 2)
        let provider = response.providers[0]
        #expect(provider.unavailableReason == .missingAPIKey)
        let forwardCompatible = response.providers[1]
        #expect(forwardCompatible.unavailableReason == .unknown("provider_fetch_failed"))
        #expect(forwardCompatible.unavailableReason?.rawValue == "provider_fetch_failed")

        #expect(response.unsupportedProviders == [ChatUnsupportedProvider(provider: "copilot", displayName: "Copilot")])
    }

    @Test("Model config and reasoning efforts may be absent")
    func modelWithoutOptionals() throws {
        let payload = """
        {
          "models": [
            {
              "id": "7e6d5c4b-0000-4000-8000-000000000002",
              "organization_id": "5a3c1f9e-0000-4000-8000-000000000001",
              "ai_provider_id": "3c2b1a09-0000-4000-8000-000000000001",
              "model": "gpt-5.5",
              "display_name": "GPT 5.5",
              "enabled": false,
              "is_default": false,
              "context_limit": 400000,
              "compression_threshold": 320000,
              "created_at": "2026-11-19T12:00:00Z",
              "updated_at": "2026-11-19T13:00:00Z"
            }
          ],
          "providers": [],
          "unsupported_providers": []
        }
        """
        let response = try WireJSON.decoder.decode(OrganizationChatModelsResponse.self, from: Data(payload.utf8))
        let model = try #require(response.models.first)
        #expect(model.modelConfig == nil)
        #expect(model.reasoningEfforts == nil)
        #expect(model.computerUseProvider == nil)
        #expect(response.providers.isEmpty)
        #expect(response.unsupportedProviders.isEmpty)
    }

    @Test("ChatProjectACL decodes the owner, users and groups")
    func acl() throws {
        let payload = """
        {
          "owner": {"id": "1f2e3d4c-0000-4000-8000-000000000001", "username": "owner", "name": "Olive Owner", "avatar_url": "/avatars/owner.png"},
          "users": [
            {"id": "2a3b4c5d-0000-4000-8000-000000000001", "username": "dev", "role": "use"},
            {"id": "2a3b4c5d-0000-4000-8000-000000000002", "username": "lead", "name": "Lena Lead", "role": "admin"}
          ],
          "groups": [
            {"id": "7c6b5a49-0000-4000-8000-000000000001", "name": "iOS", "display_name": "iOS",
             "organization_id": "5a3c1f9e-0000-4000-8000-000000000001", "members": [],
             "total_member_count": 4, "avatar_url": "", "quota_allowance": 0, "source": "user",
             "organization_name": "coder", "organization_display_name": "Coder", "role": "use"}
          ]
        }
        """
        let acl = try WireJSON.decoder.decode(ChatProjectACL.self, from: Data(payload.utf8))
        #expect(acl.owner.username == "owner")
        #expect(acl.owner.avatarURL == "/avatars/owner.png")
        #expect(acl.users.count == 2)
        #expect(acl.users[0].role == .use)
        #expect(acl.users[0].name == nil)
        #expect(acl.users[1].role == .admin)
        let group = try #require(acl.groups.first)
        #expect(group.displayName == "iOS")
        #expect(group.source == .user)
        #expect(group.role == .use)
    }

    @Test("ChatProjectInstructions decodes set and unset instructions")
    func instructions() throws {
        let set = """
        {"project_id": "9b8a7968-0000-4000-8000-000000000001", "instructions": "Always run gofmt.",
         "updated_by": {"id": "1f2e3d4c-0000-4000-8000-000000000001", "username": "owner"},
         "updated_at": "2026-11-19T12:00:00Z"}
        """
        let decoded = try WireJSON.decoder.decode(ChatProjectInstructions.self, from: Data(set.utf8))
        #expect(decoded.projectID == "9b8a7968-0000-4000-8000-000000000001")
        #expect(decoded.instructions == "Always run gofmt.")
        #expect(decoded.updatedBy?.username == "owner")
        #expect(decoded.updatedAt?.rawValue == "2026-11-19T12:00:00Z")

        let unset = """
        {"project_id": "9b8a7968-0000-4000-8000-000000000002", "instructions": "",
         "updated_by": null, "updated_at": null}
        """
        let empty = try WireJSON.decoder.decode(ChatProjectInstructions.self, from: Data(unset.utf8))
        #expect(empty.instructions.isEmpty)
        #expect(empty.updatedBy == nil)
        #expect(empty.updatedAt == nil)
    }

    @Test("ChatProjectRole falls back to unknown for a value this build does not know")
    func unknownRole() throws {
        let payload = """
        {"owner": {"id": "1f2e3d4c-0000-4000-8000-000000000001", "username": "owner"},
         "users": [{"id": "2a3b4c5d-0000-4000-8000-000000000001", "username": "dev", "role": "owner"}],
         "groups": []}
        """
        let acl = try WireJSON.decoder.decode(ChatProjectACL.self, from: Data(payload.utf8))
        #expect(acl.users[0].role == .unknown("owner"))
        #expect(acl.groups.isEmpty)
    }
}