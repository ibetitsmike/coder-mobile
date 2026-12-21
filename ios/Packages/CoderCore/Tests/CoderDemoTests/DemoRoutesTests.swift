import CoderAPI
import CoderDemo
import CoderModels
import Foundation
import Testing

@Suite struct DemoRoutesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func client() throws -> APIClient {
        try DemoServer(now: { [now] in now }).makeClient()
    }

    @Test func bootstrapRoutesDecode() async throws {
        let client = try client()
        let build = try await client.send(API.getBuildInfo())
        #expect(build.oauth2Provider == true)
        let user = try await client.send(API.getAuthenticatedUser())
        #expect(user.username == "demo")
        #expect(try await client.send(API.getExperiments()).isEmpty)
        #expect(try await client.getEntitlements().hasLicense)
        let organizations = try await client.send(API.getOrganizations())
        #expect(organizations.map(\.name) == ["demo"])
        #expect(user.organizationIDs == organizations.map(\.id))
        let models = try await client.send(API.getChatModels(organizationID: organizations[0].id))
        #expect(models.models.filter(\.isDefault).map(\.displayName) == ["Demo Fast"])
        let preferences = try await client.send(API.getUserPreferenceSettings())
        #expect(preferences.agentChatSendShortcut == .enter)
    }

    /// The icon picker's Icons category draws offline: every built-in icon
    /// is served, and nothing else under `/icon/`.
    @Test func serveBuiltinSVGIcons() async throws {
        let fetcher = ImageFetcher.live(client: try client())
        let docker = try await fetcher.fetchSameOrigin(DemoServer.baseURL.appending(path: "icon/docker.svg"))
        #expect(docker.starts(with: Data("<svg".utf8)))
        let png = try await fetcher.fetchSameOrigin(DemoServer.baseURL.appending(path: "icon/demo-storefront.png"))
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        for missing in ["icon/not-an-icon.svg", "icon/node.svg", "icon/..%2FResources%2Fuser.json"] {
            await #expect(throws: (any Error).self) {
                _ = try await fetcher.fetchSameOrigin(URL(string: missing, relativeTo: DemoServer.baseURL)!.absoluteURL)
            }
        }
    }

    @Test func authorizationAllowsTheUsersOwnObjectsOnly() async throws {
        let client = try client()
        let agents = try await client.send(API.checkAuthorization(.createChat))
        #expect(agents[AuthorizationRequest.createChatKey] == true)
        let admin = try await client.send(API.checkAuthorization(.agentSettings))
        #expect(admin.values.allSatisfy { !$0 })
        let user = try await client.send(API.getAuthenticatedUser())
        let organization = try #require(user.organizationIDs.first)
        let update = try await client.send(API.checkAuthorization(.updateChat(ownerID: user.id, organizationID: organization)))
        #expect(update[AuthorizationRequest.updateChatKey] == true)
        // Nothing in the demo can be shared.
        let share = try await client.send(API.checkAuthorization(.canShareChat(ownerID: user.id, organizationID: organization)))
        #expect(share[AuthorizationRequest.canShareChatKey] == false)
    }

    @Test func chatListIsNewestFirstAndHonorsTheQuery() async throws {
        let client = try client()
        let chats = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false source:created_by_me"))
        #expect(chats.count == 5)
        #expect(chats.map(\.updatedAt) == chats.map(\.updatedAt).sorted(by: >))
        // Fixture times move with the clock: the newest chat is 6 minutes old.
        #expect(chats[0].updatedAt.date.timeIntervalSince(now) == -360)
        #expect(chats[0].title == "Add rate limiting to the checkout API")

        let archived = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:true"))
        #expect(archived.map(\.title) == ["Spike: try the new image pipeline"])
        let unread = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false has_unread:true"))
        #expect(unread.map(\.title) == ["Fix the flaky cart total test"])
        let merged = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false pr_status:merged"))
        #expect(merged.map(\.title) == ["Dark mode for the settings screen"])
        let shared = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false source:shared_with_me"))
        #expect(shared.isEmpty)
        let page = try await client.send(API.getChats(limit: 2, offset: 4, q: "archived:false"))
        #expect(page.count == 1)
    }

    @Test func chatAndItsMessagesDecode() async throws {
        let client = try client()
        let chats = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false"))
        for listed in chats {
            let chat = try await client.send(API.getChat(chatID: listed.id))
            #expect(chat == listed)
            let page = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
            #expect(page.snapshotVersion == 1)
            #expect(!page.hasMore)
            #expect(page.messages.map(\.id) == page.messages.map(\.id).sorted(by: >))
            #expect(page.messages.last?.role == .user)
            #expect(page.turnStartID == page.messages.last?.id)
            for part in page.messages.flatMap({ $0.content ?? [] }) {
                if case .unknown = part { Issue.record("A fixture part did not decode: \(part)") }
            }
        }
    }

    @Test func olderMessagesPageByCursor() async throws {
        let client = try client()
        let chat = try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
        let newest = try await client.send(API.getChatMessages(chatID: chat.id, limit: 4))
        #expect(newest.messages.count == 4)
        #expect(newest.hasMore)
        let oldest = try #require(newest.messages.last?.id)
        let older = try await client.send(API.getChatMessages(chatID: chat.id, beforeID: oldest, limit: 200))
        #expect(older.snapshotVersion == nil)
        #expect(older.messages.allSatisfy { $0.id < oldest })
        #expect(!older.hasMore)
        let fill = try await client.send(API.getChatMessages(chatID: chat.id, afterID: oldest, limit: 2))
        #expect(fill.messages.map(\.id) == Array(newest.messages.map(\.id).reversed().dropFirst().prefix(2)))
    }

    @Test func sendingAMessageStoresIt() async throws {
        let client = try client()
        let chat = try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
        let request = CreateChatMessageRequest(content: [.text("Does it handle bursts?")])
        let body = try await client.send(API.createChatMessage(chatID: chat.id, request: request))
        let reply = try WireJSON.decoder.decode(CreateChatMessageResponse.self, from: body)
        let page = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
        let stored = try #require(page.messages.first { $0.id == reply.messageID })
        #expect(stored.role == .user)
        #expect(stored.content == [.text(ChatTextPart(text: "Does it handle bursts?"))])
        #expect(stored.createdAt.date == now)
        #expect(try await client.send(API.getChat(chatID: chat.id)).updatedAt.date == now)
    }

    @Test func workspacesDecode() async throws {
        let client = try client()
        let list = try await client.send(API.getWorkspaces(q: "owner:me", limit: 25, offset: 0))
        #expect(list.count == 5)
        #expect(list.workspaces.map(\.name) == ["storefront-api", "mobile-app", "docs-site", "billing-worker", "data-pipeline"])
        let first = list.workspaces[0]
        #expect(try await client.send(API.getWorkspace(workspaceID: first.id)) == first)
        let byName = try await client.send(API.getWorkspaceByOwnerAndName(username: "demo", workspaceName: "mobile-app"))
        #expect(byName == list.workspaces[1])
        #expect(try await client.send(API.getWorkspaces(q: "owner:someone-else", limit: 25, offset: 0)).count == 0)
        let permissions = try await client.send(API.checkAuthorization(.workspacePermissions(first)))
        #expect(permissions[AuthorizationRequest.WorkspacePermission.updateWorkspace] == true)
        #expect(permissions[AuthorizationRequest.WorkspacePermission.updateWorkspaceVersion] == false)
    }

    @Test func everyChatWorkspaceExists() async throws {
        let client = try client()
        let workspaces = try await client.send(API.getWorkspaces(q: "owner:me", limit: 0, offset: 0)).workspaces
        let chats = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false"))
        for chat in chats {
            guard let id = chat.workspaceID else { continue }
            let workspace = try #require(workspaces.first { $0.id == id })
            #expect(chat.buildID == workspace.latestBuild.id)
        }
    }

    @Test func anUnservedRouteAnswersTheServersNotFound() async throws {
        let server = try DemoServer(now: { [now] in now })
        let client = server.makeClient()
        await #expect(throws: APIError.http(status: 404, response: APIErrorResponse(message: "Route not found."), body: nil)) {
            try await client.send(API.getGroupsByOrganization(organization: "demo"))
        }
        #expect(server.unservedRoutes == ["GET /api/v2/organizations/demo/groups"])
        let missing = APIErrorResponse(message: "Resource not found or you do not have access to this resource")
        await #expect(throws: APIError.http(status: 404, response: missing, body: nil)) {
            try await client.send(API.getChat(chatID: "00000000-0000-4000-8000-000000000000"))
        }
    }

    @Test func anotherHostIsNotServed() async throws {
        let server = try DemoServer()
        var request = URLRequest(url: URL(string: "https://coder.example.com/api/v2/buildinfo")!)
        request.httpMethod = "GET"
        let (_, response) = try await server.send(request)
        #expect(response.statusCode == 404)
    }
}
