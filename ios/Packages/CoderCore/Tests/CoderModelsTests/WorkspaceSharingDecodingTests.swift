import Foundation
import Testing
@testable import CoderModels

@Suite("Workspace sharing decoding")
struct WorkspaceSharingDecodingTests {
    @Test("WorkspaceACL reads groups from the singular group key")
    func workspaceACL() throws {
        let json = """
        {
          "users": [
            {
              "id": "7b2e6f1a-0000-4000-8000-0000000000aa",
              "username": "ada",
              "name": "Ada Lovelace",
              "avatar_url": "https://example.com/ada.png",
              "role": "admin"
            }
          ],
          "group": [
            {
              "id": "c4d8a2f0-0000-4000-8000-0000000000bb",
              "name": "engineering",
              "display_name": "Engineering",
              "organization_id": "0e5c1d2a-0000-4000-8000-0000000000ee",
              "members": [],
              "total_member_count": 12,
              "avatar_url": "",
              "quota_allowance": 0,
              "source": "oidc",
              "organization_name": "first-organization",
              "organization_display_name": "First Organization",
              "role": "use"
            }
          ]
        }
        """
        let acl = try WireJSON.decoder.decode(WorkspaceACL.self, from: Data(json.utf8))
        let user = try #require(acl.users.first)
        #expect(user.username == "ada")
        #expect(user.name == "Ada Lovelace")
        #expect(user.avatarURL == "https://example.com/ada.png")
        #expect(user.role == .admin)
        let group = try #require(acl.groups.first)
        #expect(group.displayName == "Engineering")
        #expect(group.totalMemberCount == 12)
        #expect(group.source == .oidc)
        #expect(group.role == .use)
    }

    @Test("WorkspaceSharingSettings decodes the organization setting")
    func sharingSettings() throws {
        let json = """
        {"sharing_globally_disabled":false,"sharing_disabled":true,"shareable_workspace_owners":"service_accounts"}
        """
        let settings = try WireJSON.decoder.decode(WorkspaceSharingSettings.self, from: Data(json.utf8))
        #expect(!settings.sharingGloballyDisabled)
        #expect(settings.sharingDisabled)
        #expect(settings.shareableWorkspaceOwners == .serviceAccounts)
    }

    @Test("UpdateWorkspaceACL omits an absent role map")
    func updateOmitsNilMap() throws {
        let body = UpdateWorkspaceACL(userRoles: ["7b2e": .none])
        let data = try WireJSON.encoder.encode(body)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["group_roles"] == nil)
        #expect((object["user_roles"] as? [String: String]) == ["7b2e": ""])
    }
}
