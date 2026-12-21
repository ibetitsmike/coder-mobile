import CoderAPI
import CoderModels
import Foundation
import QueryCache

/// The requests behind chat actions and sharing (docs/06 sections 5 and 6),
/// as closures so the harness and tests run without a network.
public struct ChatActionsService: Sendable {
    public var mutations: ChatMutations.Service
    public var proposeTitle: @Sendable (_ chatID: String) async throws -> String
    public var workspace: @Sendable (_ workspaceID: String) async throws -> Workspace
    public var workspaceBuilds: @Sendable (_ workspaceID: String) async throws -> [WorkspaceBuild]
    /// The `share` authorization for a chat owner in an organization.
    public var canShare: @Sendable (_ ownerID: String, _ organizationID: String) async throws -> Bool
    public var chatACL: @Sendable (_ chatID: String) async throws -> ChatACL
    public var updateChatACL: @Sendable (_ chatID: String, _ request: UpdateChatACL) async throws -> Void
    public var members: @Sendable (_ organizationID: String) async throws -> [OrganizationMemberWithUserData]
    public var groups: @Sendable (_ organizationID: String) async throws -> [Group]

    public init(
        mutations: ChatMutations.Service,
        proposeTitle: @escaping @Sendable (_ chatID: String) async throws -> String,
        workspace: @escaping @Sendable (_ workspaceID: String) async throws -> Workspace,
        workspaceBuilds: @escaping @Sendable (_ workspaceID: String) async throws -> [WorkspaceBuild],
        canShare: @escaping @Sendable (_ ownerID: String, _ organizationID: String) async throws -> Bool,
        chatACL: @escaping @Sendable (_ chatID: String) async throws -> ChatACL,
        updateChatACL: @escaping @Sendable (_ chatID: String, _ request: UpdateChatACL) async throws -> Void,
        members: @escaping @Sendable (_ organizationID: String) async throws -> [OrganizationMemberWithUserData],
        groups: @escaping @Sendable (_ organizationID: String) async throws -> [Group]
    ) {
        self.mutations = mutations
        self.proposeTitle = proposeTitle
        self.workspace = workspace
        self.workspaceBuilds = workspaceBuilds
        self.canShare = canShare
        self.chatACL = chatACL
        self.updateChatACL = updateChatACL
        self.members = members
        self.groups = groups
    }

    public static func live(client: APIClient) -> ChatActionsService {
        ChatActionsService(
            mutations: ChatMutations.Service(
                updateChat: { chatID, request in _ = try await client.send(API.updateChat(chatID: chatID, request: request)) },
                deleteWorkspace: { workspaceID in
                    do {
                        return try await client.send(API.deleteWorkspace(workspaceID: workspaceID))
                    } catch let error as APIError where isWorkspaceNotFound(error) {
                        return nil
                    }
                }
            ),
            proposeTitle: { try await client.send(API.proposeChatTitle(chatID: $0)).title },
            workspace: { try await client.send(API.getWorkspace(workspaceID: $0)) },
            workspaceBuilds: { try await client.send(API.getWorkspaceBuilds(workspaceID: $0)) },
            canShare: { ownerID, organizationID in
                let response = try await client.send(API.checkAuthorization(.canShareChat(ownerID: ownerID, organizationID: organizationID)))
                return response[AuthorizationRequest.canShareChatKey] ?? false
            },
            chatACL: { try await client.send(API.getChatACL(chatID: $0)) },
            updateChatACL: { chatID, request in _ = try await client.send(API.updateChatACL(chatID: chatID, request: request)) },
            // `organizationMembers(organizationId, { limit: 0 })` (`UserOrGroupAutocomplete.tsx:68-72`).
            members: { try await client.send(API.getOrganizationPaginatedMembers(organization: $0, limit: 0)).members },
            groups: { try await client.send(API.getGroupsByOrganization(organization: $0)) }
        )
    }
}

/// `isWorkspaceNotFound` (`site/src/api/errors.ts:148-151`).
func isWorkspaceNotFound(_ error: any Error) -> Bool {
    guard let status = (error as? APIError)?.status else { return false }
    return status == 404 || status == 410
}

/// The archive-and-delete decision (`agentWorkspaceUtils.ts:14-159`).
public enum ArchiveAndDeleteAction: Equatable, Sendable {
    /// The workspace came with the chat: delete without asking.
    case proceed
    /// A pre-existing workspace: type its name to confirm.
    case confirm
    /// The workspace is already gone: archive only.
    case archiveOnly

    /// `PrebuildsSystemUserID` (`typesGenerated.ts:8979`).
    static let prebuildsSystemUserID = "c42fdf75-3097-471c-8c33-fb52454d81c0"

    /// `workspaceAcquiredAt`: when the current owner got the workspace;
    /// nil for an unclaimed prebuild.
    static func acquiredAt(workspaceCreatedAt: Timestamp, builds: [WorkspaceBuild]) -> Timestamp? {
        guard let first = builds.first(where: { $0.buildNumber == 1 }),
              first.initiatorID == prebuildsSystemUserID else { return workspaceCreatedAt }
        return builds.first { $0.buildNumber == 2 }?.createdAt
    }

    /// `resolveArchiveAndDeleteAction`.
    static func resolve(
        workspace fetchWorkspace: @Sendable () async throws -> Workspace,
        builds fetchBuilds: @Sendable () async throws -> [WorkspaceBuild],
        chatCreatedAt: Timestamp?
    ) async throws -> (action: ArchiveAndDeleteAction, workspace: Workspace?) {
        let workspace: Workspace
        do {
            workspace = try await fetchWorkspace()
        } catch where isWorkspaceNotFound(error) {
            return (.archiveOnly, nil)
        }
        guard let chatCreatedAt else { return (.confirm, workspace) }
        let builds: [WorkspaceBuild]
        do {
            builds = try await fetchBuilds()
        } catch where isWorkspaceNotFound(error) {
            return (.archiveOnly, workspace)
        }
        guard let acquired = acquiredAt(workspaceCreatedAt: workspace.createdAt, builds: builds) else {
            return (.confirm, workspace)
        }
        // `new Date(...)` keeps milliseconds only.
        let milliseconds = { (t: Timestamp) in t.seconds * 1000 + Int64(t.nanoseconds / 1_000_000) }
        return (milliseconds(acquired) >= milliseconds(chatCreatedAt) ? .proceed : .confirm, workspace)
    }
}
