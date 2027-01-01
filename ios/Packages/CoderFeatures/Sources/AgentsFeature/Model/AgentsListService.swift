import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import QueryCache

/// The requests behind the Agents list, as closures so the screen harness and
/// tests can run the list without a network.
public struct AgentsListService: Sendable {
    public var chats: @Sendable (_ params: ChatListParams, _ offset: Int) async throws -> [Chat]
    public var projects: @Sendable () async throws -> [ChatProject]
    public var organizations: @Sendable () async throws -> [Organization]
    public var models: @Sendable (_ organizationID: String) async throws -> OrganizationChatModelsResponse
    public var watch: @Sendable () -> AsyncStream<RealtimeEvent>
    /// The search dialog's request: `limit=50` and `q`, no paging (docs/06
    /// section 4.2).
    public var search: @Sendable (_ q: String) async throws -> [Chat]

    public init(
        chats: @escaping @Sendable (_ params: ChatListParams, _ offset: Int) async throws -> [Chat],
        projects: @escaping @Sendable () async throws -> [ChatProject],
        organizations: @escaping @Sendable () async throws -> [Organization],
        models: @escaping @Sendable (_ organizationID: String) async throws -> OrganizationChatModelsResponse,
        watch: @escaping @Sendable () -> AsyncStream<RealtimeEvent>,
        search: @escaping @Sendable (_ q: String) async throws -> [Chat] = { _ in [] }
    ) {
        self.chats = chats
        self.projects = projects
        self.organizations = organizations
        self.models = models
        self.watch = watch
        self.search = search
    }

    public static func live(client: APIClient) -> AgentsListService {
        AgentsListService(
            chats: { params, offset in
                try await client.send(API.getChats(limit: ChatListParams.pageLimit, offset: offset, q: params.queryString))
            },
            projects: { try await client.send(API.getChatProjects()) },
            organizations: { try await client.send(API.getOrganizations()) },
            models: { try await client.send(API.getChatModels(organizationID: $0)) },
            watch: { ReconnectingSocket(client: client, request: API.watchChats()).events() },
            search: { try await client.send(API.getChats(limit: ChatSearchModel.limit, q: $0)) }
        )
    }
}

extension ProjectPins.Service {
    /// The pin routes; a 404 from one is `ProjectPins.RouteMissing`.
    public static func live(client: APIClient) -> ProjectPins.Service {
        @Sendable func pinRequest(_ request: APIRequest<EmptyResponse>) async throws {
            do {
                _ = try await client.send(request)
            } catch where error.status == 404 {
                throw ProjectPins.RouteMissing()
            }
        }
        return ProjectPins.Service(
            summaries: { try await client.send(API.getChatProjectSummaries()) },
            pin: { try await pinRequest(API.pinChatProject(organizationID: $0, projectID: $1)) },
            unpin: { try await pinRequest(API.unpinChatProject(organizationID: $0, projectID: $1)) },
            reorder: { try await pinRequest(API.reorderChatProjectPins(ReorderChatProjectPinsRequest(projectIDs: $0))) }
        )
    }
}
