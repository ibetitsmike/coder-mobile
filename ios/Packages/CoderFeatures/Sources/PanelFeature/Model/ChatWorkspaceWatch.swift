import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import PortsFeature

/// The chat's workspace: one fetch, then the workspace watch socket, plus
/// what the terminal and the "Add panel" menu read from it.
public struct ChatWorkspaceService: Sendable {
    public var workspace: @Sendable (String) async throws -> Workspace
    public var watch: @Sendable (String) -> AsyncStream<RealtimeEvent>
    public var regions: @Sendable () async throws -> RegionsResponse
    public var listeningPorts: @Sendable (_ agentID: String) async throws -> WorkspaceAgentListeningPortsResponse
    /// The Ports sheet's requests; its shared ports feed the pill too.
    public var ports: PortsService
    public var sshConfig: @Sendable () async throws -> SSHConfigResponse
    /// A start build with this template version.
    public var start: @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> Void
    /// The `changeWorkspaceVersion` start build.
    public var update: @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> Void

    public init(
        workspace: @escaping @Sendable (String) async throws -> Workspace,
        watch: @escaping @Sendable (String) -> AsyncStream<RealtimeEvent>,
        regions: @escaping @Sendable () async throws -> RegionsResponse = { RegionsResponse(regions: []) },
        listeningPorts: @escaping @Sendable (String) async throws -> WorkspaceAgentListeningPortsResponse = { _ in
            throw URLError(.unsupportedURL)
        },
        ports: PortsService = PortsService(),
        sshConfig: @escaping @Sendable () async throws -> SSHConfigResponse = { throw URLError(.unsupportedURL) },
        start: @escaping @Sendable (String, String) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        update: @escaping @Sendable (String, String) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) }
    ) {
        self.workspace = workspace
        self.watch = watch
        self.regions = regions
        self.listeningPorts = listeningPorts
        self.ports = ports
        self.sshConfig = sshConfig
        self.start = start
        self.update = update
    }

    public static func live(client: APIClient) -> ChatWorkspaceService {
        ChatWorkspaceService(
            workspace: { try await client.send(API.getWorkspace(workspaceID: $0)) },
            watch: { workspaceID in
                ReconnectingSocket(client: client, request: API.watchWorkspace(workspaceID: workspaceID)).events()
            },
            regions: { try await client.send(API.getWorkspaceProxyRegions()) },
            listeningPorts: { try await client.send(API.getAgentListeningPorts(agentID: $0)) },
            ports: .live(client: client),
            sshConfig: { try await client.send(API.getDeploymentSSHConfig()) },
            start: { id, version in _ = try await client.send(API.startWorkspace(workspaceID: id, templateVersionID: version)) },
            update: { id, version in
                _ = try await client.send(API.changeWorkspaceVersionBuild(workspaceID: id, templateVersionID: version))
            }
        )
    }
}

/// `useWorkspaceWatch` (`AP/components/ChatConversation/useWorkspaceWatch.ts`)
/// with the `workspaceById` query it feeds: keeps the workspace, and so its
/// agent's status, live while the conversation is open (docs/07 section 1.2).
@MainActor
@Observable
public final class ChatWorkspaceWatch {
    public private(set) var workspace: Workspace?
    private(set) var failedWorkspaceID: String?
    public var regions: [Region] { proxies.regions }
    /// The agent's listening ports, polled while the panel is open and
    /// loaded when the workspace menu opens.
    public private(set) var ports: [WorkspaceAgentListeningPort] = []
    public private(set) var hasLoadedPorts = false
    /// `deploymentSSHConfig().hostname_suffix`, for the SSH command.
    public private(set) var sshHostnameSuffix: String?
    public private(set) var isStarting = false
    public private(set) var startError: String?
    @ObservationIgnored let service: ChatWorkspaceService
    /// The session's region; a watch made without one loads its own from
    /// `service.regions`.
    public let proxies: WorkspaceProxyModel

    public init(service: ChatWorkspaceService, proxies: WorkspaceProxyModel? = nil) {
        self.service = service
        self.proxies = proxies ?? WorkspaceProxyModel(service: WorkspaceProxyService(regions: service.regions))
    }

    /// The workspace agent with this ID (`findWorkspaceAgent`, `site/src/utils/workspace.tsx:276-281`).
    public func agent(id: String?) -> WorkspaceAgent? {
        guard let id, let workspace else { return nil }
        return workspace.latestBuild.resources.lazy.flatMap { $0.agents ?? [] }.first { $0.id == id }
    }

    /// The region the app and port links go through (`useAppLink.ts:40-70`).
    public var region: Region? {
        proxies.region
    }

    public func run(workspaceID: String) async {
        Task { [proxies] in await proxies.load() }
        if sshHostnameSuffix == nil {
            Task { [weak self, service] in
                guard let response = try? await service.sshConfig() else { return }
                self?.sshHostnameSuffix = response.hostnameSuffix
            }
        }
        var fetch: Task<Void, Never>?
        defer { fetch?.cancel() }
        failedWorkspaceID = nil
        for await event in service.watch(workspaceID) {
            switch event {
            case .open:
                // Covers events missed while disconnected.
                fetch?.cancel()
                fetch = Task { await self.fetch(workspaceID) }
            case .frame(let frame):
                guard let message = try? JSONDecoder().decode(WatchMessage.self, from: frame.data),
                      message.type == "data", let next = message.data else { continue }
                fetch?.cancel()
                apply(next)
            case .disconnected, .unauthorized, .closed:
                break
            }
        }
    }

    /// `usePortsData`: every 5 s while enabled (`site/src/modules/resources/usePortsData.ts`).
    public func pollPorts(agentID: String) async {
        while !Task.isCancelled {
            if let response = try? await service.listeningPorts(agentID) {
                ports = response.ports
                hasLoadedPorts = true
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// One load of the listening ports.
    public func refreshPorts(agentID: String) async {
        if let response = try? await service.listeningPorts(agentID) {
            ports = response.ports
            hasLoadedPorts = true
        }
    }

    // MARK: Start

    /// The build that brings a stopped workspace back up
    /// (`getDesktopStartAction`, `AP/components/RightPanel/DesktopWorkspaceState.tsx`).
    public enum StartAction: Sendable { case start, update }

    public var startAction: StartAction? {
        guard let workspace else { return nil }
        let build = workspace.latestBuild
        guard [.stopped, .failed, .canceled].contains(build.status) else { return nil }
        if workspace.outdated && workspace.templateRequireActiveVersion { return .update }
        if build.status == .failed && build.transition != .start { return nil }
        return .start
    }

    public func startWorkspace() {
        guard let workspace, let action = startAction, !isStarting else { return }
        isStarting = true
        startError = nil
        Task { [service] in
            do {
                switch action {
                case .start:
                    try await service.start(workspace.id, workspace.latestBuild.templateVersionID)
                case .update:
                    try await service.update(workspace.id, workspace.templateActiveVersionID)
                }
                await fetch(workspace.id)
            } catch let error as APIError {
                if case .http(400, let response?, _) = error, let validations = response.validations, !validations.isEmpty {
                    startError = L10n.string("terminal.start.parameters")
                } else {
                    startError = error.message ?? L10n.string("terminal.start.failed")
                }
            } catch {
                startError = L10n.string("terminal.start.failed")
            }
            isStarting = false
        }
    }

    private func fetch(_ workspaceID: String) async {
        let next = try? await service.workspace(workspaceID)
        guard !Task.isCancelled else { return }
        if let next {
            apply(next)
        } else if workspace?.id != workspaceID {
            failedWorkspaceID = workspaceID
        }
    }

    private func apply(_ next: Workspace) {
        failedWorkspaceID = nil
        if workspace != next { workspace = next }
    }

    /// `ServerSentEvent` with the workspace as `data` (`codersdk/serversentevents.go`).
    private struct WatchMessage: Decodable {
        var type: String
        var data: Workspace?

        enum CodingKeys: CodingKey { case type, data }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(String.self, forKey: .type)
            data = type == "data" ? try container.decodeIfPresent(Workspace.self, forKey: .data) : nil
        }
    }
}
