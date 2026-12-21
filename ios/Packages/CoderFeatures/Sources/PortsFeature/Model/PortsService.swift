import CoderAPI
import CoderModels
import Foundation

/// The requests the Ports sheet makes (`usePortsData.ts`,
/// `queries/workspaceportsharing.ts`).
public struct PortsService: Sendable {
    public var listeningPorts: @Sendable (_ agentID: String) async throws -> WorkspaceAgentListeningPortsResponse
    public var portShares: @Sendable (_ workspaceID: String) async throws -> WorkspaceAgentPortShares
    public var upsertShare: @Sendable (_ workspaceID: String, _ request: UpsertWorkspaceAgentPortShareRequest) async throws -> Void
    public var deleteShare: @Sendable (_ workspaceID: String, _ request: DeleteWorkspaceAgentPortShareRequest) async throws -> Void
    public var template: @Sendable (_ templateID: String) async throws -> Template
    public var permissions: @Sendable (_ workspace: Workspace) async throws -> AuthorizationResponse
    public var entitlements: @Sendable () async throws -> Entitlements

    public init(
        listeningPorts: @escaping @Sendable (String) async throws -> WorkspaceAgentListeningPortsResponse = { _ in
            throw URLError(.unsupportedURL)
        },
        portShares: @escaping @Sendable (String) async throws -> WorkspaceAgentPortShares = { _ in throw URLError(.unsupportedURL) },
        upsertShare: @escaping @Sendable (String, UpsertWorkspaceAgentPortShareRequest) async throws -> Void = { _, _ in
            throw URLError(.unsupportedURL)
        },
        deleteShare: @escaping @Sendable (String, DeleteWorkspaceAgentPortShareRequest) async throws -> Void = { _, _ in
            throw URLError(.unsupportedURL)
        },
        template: @escaping @Sendable (String) async throws -> Template = { _ in throw URLError(.unsupportedURL) },
        permissions: @escaping @Sendable (Workspace) async throws -> AuthorizationResponse = { _ in [:] },
        entitlements: @escaping @Sendable () async throws -> Entitlements = { .unlicensed }
    ) {
        self.listeningPorts = listeningPorts
        self.portShares = portShares
        self.upsertShare = upsertShare
        self.deleteShare = deleteShare
        self.template = template
        self.permissions = permissions
        self.entitlements = entitlements
    }

    public static func live(client: APIClient) -> PortsService {
        PortsService(
            listeningPorts: { try await client.send(API.getAgentListeningPorts(agentID: $0)) },
            portShares: { try await client.send(API.getWorkspaceAgentSharedPorts(workspaceID: $0)) },
            upsertShare: { _ = try await client.send(API.upsertWorkspaceAgentSharedPort(workspaceID: $0, request: $1)) },
            deleteShare: { _ = try await client.send(API.deleteWorkspaceAgentSharedPort(workspaceID: $0, request: $1)) },
            template: { try await client.send(API.getTemplate(templateID: $0)) },
            permissions: { try await client.send(API.checkAuthorization(.workspacePermissions($0))) },
            entitlements: { try await client.getEntitlements() }
        )
    }
}
