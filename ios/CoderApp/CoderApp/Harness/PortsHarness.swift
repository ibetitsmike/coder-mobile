#if DEBUG
import CoderAPI
import CoderModels
import Foundation
import PortsFeature
import WorkspacesFeature

/// coder-dev-jordan's ports: what listens, what is shared, the
/// template's widest level and whether the detail screen opens the Ports
/// sheet once loaded. Changes apply to an in-memory list.
@MainActor
struct HarnessPorts {
    enum Fixture {
        /// Three listening ports, two shared; any level allowed.
        case shared
        /// Nothing listens and nothing is shared.
        case empty
        /// The template keeps ports to their owner, enforced by the license.
        case ownerMax
        /// The template keeps ports inside the organization.
        case organizationMax
        /// The viewer may read the workspace but not change it.
        case readOnly
        /// Every change fails with the server's level error.
        case changeError
    }

    var fixture: Fixture
    var opens = true
    var query = ""
    var https = false
    /// The listening protocol, in memory so a run starts from `https`.
    let preferences: PortProtocolPreference

    init(fixture: Fixture, opens: Bool = true, query: String = "", https: Bool = false) {
        self.fixture = fixture
        self.opens = opens
        self.query = query
        self.https = https
        preferences = PortProtocolPreference(read: { _ in nil }, write: { _, _ in })
        if https { preferences.set(.https, workspaceID: WorkspacesHarness.coderDevWorkspaceID) }
    }

    func apply(to service: inout WorkspacesService) {
        let fixture = fixture
        let listening = AgentsHarness.decode(WorkspaceAgentListeningPortsResponse.self, [
            "ports": fixture == .empty ? [[String: Any]]() : [
                ["process_name": "coderd", "network": "tcp", "port": 3000],
                ["process_name": "node", "network": "tcp", "port": 5173],
                ["process_name": "python3", "network": "tcp", "port": 8080],
            ],
        ])
        let workspaceID = WorkspacesHarness.coderDevWorkspaceID
        let prototype = AgentsHarness.decode(WorkspaceAgentPortShare.self, [
            "workspace_id": workspaceID, "agent_name": "main", "port": 8080, "share_level": "public", "protocol": "https",
        ])
        let shares = LockedValue(fixture == .empty ? [WorkspaceAgentPortShare]() : [
            prototype,
            Self.share(prototype, port: 9000, level: .organization, protocol: .http),
        ])
        let emptyShares = AgentsHarness.decode(WorkspaceAgentPortShares.self, ["shares": [Any]()])
        let canUpdate = fixture != .readOnly
        let permissions: @Sendable (Workspace) async throws -> AuthorizationResponse = { _ in
            ["updateWorkspace": canUpdate, "readWorkspace": true]
        }
        let maxLevel: WorkspaceAgentPortShareLevel = switch fixture {
        case .ownerMax: .owner
        case .organizationMax: .organization
        default: .public
        }
        let baseTemplate = service.template
        let template: @Sendable (String) async throws -> Template = { id in
            var template = try await baseTemplate(id)
            template.maxPortShareLevel = maxLevel
            return template
        }
        let entitled = fixture == .ownerMax || fixture == .organizationMax
        let entitlements = Entitlements(
            features: entitled ? [FeatureName.controlSharedPorts.rawValue: Feature(entitlement: .entitled, enabled: true)] : [:],
            hasLicense: entitled
        )
        let fails = fixture == .changeError
        service.listeningPorts = { _ in listening }
        service.permissions = permissions
        service.template = template
        service.ports = PortsService(
            listeningPorts: { _ in listening },
            portShares: { _ in
                try await Task.sleep(for: .milliseconds(150))
                var response = emptyShares
                response.shares = shares.value
                return response
            },
            upsertShare: { _, request in
                try await Task.sleep(for: .milliseconds(400))
                if fails { throw Self.levelError }
                shares.withLock { shares in
                    let share = Self.share(prototype, port: request.port, level: request.shareLevel, protocol: request.shareProtocol)
                    if let index = shares.firstIndex(where: { $0.port == request.port }) {
                        shares[index] = share
                    } else {
                        shares.append(share)
                    }
                }
            },
            deleteShare: { _, request in
                try await Task.sleep(for: .milliseconds(400))
                if fails { throw Self.levelError }
                shares.withLock { $0.removeAll { $0.port == request.port } }
            },
            template: template,
            permissions: permissions,
            entitlements: { entitlements }
        )
    }

    nonisolated private static var levelError: APIError {
        .http(status: 400, response: APIErrorResponse(message: "Port sharing level not allowed."), body: nil)
    }

    nonisolated private static func share(
        _ prototype: WorkspaceAgentPortShare, port: Int, level: WorkspaceAgentPortShareLevel, protocol value: WorkspaceAgentPortShareProtocol
    ) -> WorkspaceAgentPortShare {
        var share = prototype
        share.port = port
        share.shareLevel = level
        share.shareProtocol = value
        return share
    }
}
#endif
