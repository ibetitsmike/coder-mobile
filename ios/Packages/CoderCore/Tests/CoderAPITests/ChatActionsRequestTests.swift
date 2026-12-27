import Foundation
import Testing
@testable import CoderAPI
@testable import CoderModels

let aclUserID = "7b2e6f1a-0000-4000-8000-0000000000aa"
let aclGroupID = "c4d8a2f0-0000-4000-8000-0000000000bb"
let workspaceID = "9e1f7c3b-0000-4000-8000-0000000000cc"

@Suite("Chat actions, sharing and workspace request builders")
struct ChatActionsRequestTests {
    @Test("proposeChatTitle posts with no body")
    func proposeChatTitle() {
        expectGolden(
            API.proposeChatTitle(chatID: chatID),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/title/propose"
        )
    }

    @Test("getChatACL gets the chat acl")
    func getChatACL() {
        expectGolden(
            API.getChatACL(chatID: chatID),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/acl"
        )
    }

    @Test("updateChatACL sends user_roles and group_roles")
    func updateChatACL() {
        expectGolden(
            API.updateChatACL(
                chatID: chatID,
                request: UpdateChatACL(userRoles: [aclUserID: .read])
            ),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/acl",
            body: """
            {"user_roles":{"7b2e6f1a-0000-4000-8000-0000000000aa":"read"}}
            """
        )
        expectGolden(
            API.updateChatACL(
                chatID: chatID,
                request: UpdateChatACL(groupRoles: [aclGroupID: .none])
            ),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/acl",
            body: """
            {"group_roles":{"c4d8a2f0-0000-4000-8000-0000000000bb":""}}
            """
        )
    }

    @Test("updateChat sends read and pin_order bodies")
    func updateChatReadAndPinOrder() {
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(read: true)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"read":true}
            """
        )
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(read: false)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"read":false}
            """
        )
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(pinOrder: 1)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"pin_order":1}
            """
        )
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(pinOrder: 0)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"pin_order":0}
            """
        )
    }

    @Test("updateChat sends archive, title and project detach bodies")
    func updateChatOtherFields() {
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(archived: true)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"archived":true}
            """
        )
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(archived: false)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"archived":false}
            """
        )
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(title: "New title")),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"title":"New title"}
            """
        )
        expectGolden(
            API.updateChat(
                chatID: chatID,
                request: UpdateChatRequest(projectID: "00000000-0000-0000-0000-000000000000")
            ),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"project_id":"00000000-0000-0000-0000-000000000000"}
            """
        )
    }

    @Test("Paginated members fetch sends limit=0 and keeps zero values")
    func paginatedMembers() {
        expectGolden(
            API.getOrganizationPaginatedMembers(organization: "org1", limit: 0),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/org1/paginated-members?limit=0"
        )
        expectGolden(
            API.getOrganizationPaginatedMembers(organization: "org1", limit: 50, offset: 25, q: "dev"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/org1/paginated-members?limit=50&offset=25&q=dev"
        )
    }

    @Test("Groups by organization get request")
    func groupsByOrganization() {
        expectGolden(
            API.getGroupsByOrganization(organization: "org1"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/org1/groups"
        )
    }

    @Test("Workspace and builds get requests")
    func workspaceReads() {
        expectGolden(
            API.getWorkspace(workspaceID: workspaceID),
            method: "GET",
            url: "https://coder.example.com/api/v2/workspaces/\(workspaceID)"
        )
        expectGolden(
            API.watchWorkspace(workspaceID: workspaceID),
            method: "GET",
            url: "https://coder.example.com/api/v2/workspaces/\(workspaceID)/watch-ws"
        )
        expectGolden(
            API.getWorkspaceBuilds(workspaceID: workspaceID),
            method: "GET",
            url: "https://coder.example.com/api/v2/workspaces/\(workspaceID)/builds"
        )
    }

    @Test("Delete workspace build posts exactly the transition")
    func postWorkspaceBuildDelete() {
        expectGolden(
            API.postWorkspaceBuild(
                workspaceID: workspaceID,
                request: CreateWorkspaceBuildRequest(templateVersionID: nil, transition: .delete)
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/workspaces/\(workspaceID)/builds",
            body: """
            {"transition":"delete"}
            """
        )
    }

    @Test("deleteWorkspace is a delete build (api.ts:1436-1441)")
    func deleteWorkspace() {
        expectGolden(
            API.deleteWorkspace(workspaceID: workspaceID),
            method: "POST",
            url: "https://coder.example.com/api/v2/workspaces/\(workspaceID)/builds",
            body: """
            {"transition":"delete"}
            """
        )
    }

    @Test("The share check names the chat owner and organization (ChatTopBar.tsx:133-147)")
    func canShareChat() {
        expectGolden(
            API.checkAuthorization(.canShareChat(ownerID: aclUserID, organizationID: workspaceID)),
            method: "POST",
            url: "https://coder.example.com/api/v2/authcheck",
            body: #"{"checks":{"canShareChat":{"object":{"resource_type":"chat","organization_id":"\#(workspaceID)","owner_id":"\#(aclUserID)"},"action":"share"}}}"#
        )
    }

    @Test("The read files check names the workspace")
    func canReadFiles() {
        expectGolden(
            API.checkAuthorization(.canReadFiles(workspaceID: workspaceID)),
            method: "POST",
            url: "https://coder.example.com/api/v2/authcheck",
            body: #"{"checks":{"canReadFiles":{"object":{"resource_type":"workspace","resource_id":"\#(workspaceID)"},"action":"ssh"}}}"#
        )
    }
}
