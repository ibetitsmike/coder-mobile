import Foundation
import Testing
@testable import CoderModels

@Suite("Chat sharing decoding")
struct ChatSharingDecodingTests {
    private let aclJSON = """
    {
      "users": [
        {
          "id": "7b2e6f1a-0000-4000-8000-0000000000aa",
          "username": "ada",
          "name": "Ada Lovelace",
          "avatar_url": "https://example.com/ada.png",
          "role": "read"
        }
      ],
      "groups": [
        {
          "id": "c4d8a2f0-0000-4000-8000-0000000000bb",
          "name": "engineering",
          "display_name": "Engineering",
          "organization_id": "0e5c1d2a-0000-4000-8000-0000000000ee",
          "members": [
            {
              "id": "1a2b3c4d-0000-4000-8000-0000000000ff",
              "username": "grace",
              "name": "Grace Hopper",
              "avatar_url": "https://example.com/grace.png",
              "email": "grace@example.com",
              "created_at": "2026-11-18T08:02:14Z",
              "updated_at": "2026-11-18T09:00:00Z",
              "last_seen_at": "2026-11-19T12:00:00Z",
              "status": "active",
              "login_type": "github",
              "theme_preference": "dark"
            }
          ],
          "total_member_count": 12,
          "avatar_url": "https://example.com/group.png",
          "quota_allowance": 100,
          "source": "user",
          "organization_name": "first-organization",
          "organization_display_name": "First Organization",
          "role": "read"
        }
      ]
    }
    """

    @Test("ChatACL decodes a user and a group")
    func chatACL() throws {
        let acl = try WireJSON.decoder.decode(ChatACL.self, from: Data(aclJSON.utf8))
        let user = try #require(acl.users.first)
        #expect(user.id == "7b2e6f1a-0000-4000-8000-0000000000aa")
        #expect(user.username == "ada")
        #expect(user.name == "Ada Lovelace")
        #expect(user.avatarURL == "https://example.com/ada.png")
        #expect(user.role == .read)

        let group = try #require(acl.groups.first)
        #expect(group.name == "engineering")
        #expect(group.displayName == "Engineering")
        #expect(group.organizationID == "0e5c1d2a-0000-4000-8000-0000000000ee")
        #expect(group.totalMemberCount == 12)
        #expect(group.quotaAllowance == 100)
        #expect(group.source == .user)
        #expect(group.organizationName == "first-organization")
        #expect(group.organizationDisplayName == "First Organization")
        #expect(group.role == .read)
        let member = try #require(group.members.first)
        #expect(member.username == "grace")
        #expect(member.email == "grace@example.com")
        #expect(member.status == .active)
        #expect(member.loginType == .github)
        #expect(member.themePreference == "dark")
        #expect(member.lastSeenAt != nil)
    }

    @Test("Unknown chat role decodes as unknown")
    func unknownRole() throws {
        let json = """
        {"users":[{"id":"1","username":"ada","role":"write"}],"groups":[]}
        """
        let acl = try WireJSON.decoder.decode(ChatACL.self, from: Data(json.utf8))
        let user = try #require(acl.users.first)
        #expect(user.role == .unknown("write"))
        #expect(user.role.rawValue == "write")
        #expect(!user.role.isKnown)
    }

    @Test("Empty chat role maps to none")
    func emptyRole() throws {
        let json = """
        {"users":[{"id":"1","username":"ada","role":""}],"groups":[]}
        """
        let acl = try WireJSON.decoder.decode(ChatACL.self, from: Data(json.utf8))
        #expect(acl.users.first?.role == ChatRole.none)
    }

    @Test("PaginatedMembersResponse decodes a member")
    func paginatedMembers() throws {
        let json = """
        {
          "members": [
            {
              "user_id": "7b2e6f1a-0000-4000-8000-0000000000aa",
              "organization_id": "0e5c1d2a-0000-4000-8000-0000000000ee",
              "created_at": "2026-11-18T08:02:14Z",
              "updated_at": "2026-11-18T09:00:00Z",
              "roles": [{"name": "member", "display_name": "Member"}],
              "username": "ada",
              "name": "Ada Lovelace",
              "email": "ada@example.com",
              "status": "dormant",
              "login_type": "oidc",
              "last_seen_at": "2026-11-19T12:00:00Z",
              "user_created_at": "2026-11-17T08:00:00Z",
              "user_updated_at": "2026-11-18T10:00:00Z",
              "is_service_account": false,
              "global_roles": [{"name": "owner", "display_name": "Owner"}],
              "has_ai_seat": true
            }
          ],
          "count": 1
        }
        """
        let response = try WireJSON.decoder.decode(PaginatedMembersResponse.self, from: Data(json.utf8))
        #expect(response.count == 1)
        let member = try #require(response.members.first)
        #expect(member.id == member.userID)
        #expect(member.username == "ada")
        #expect(member.roles.first?.name == "member")
        #expect(member.globalRoles.first?.name == "owner")
        #expect(member.status == .dormant)
        #expect(member.loginType == .oidc)
        #expect(member.hasAISeat)
    }

    @Test("ProposeChatTitleResponse decodes a title")
    func proposeTitle() throws {
        let response = try WireJSON.decoder.decode(
            ProposeChatTitleResponse.self,
            from: Data(#"{"title":"Fix the flaky test"}"#.utf8)
        )
        #expect(response.title == "Fix the flaky test")
    }
}