import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import PortsFeature

@MainActor
@Suite("Ports sheet")
struct PortForwardModelTests {
    final class Requests: Sendable {
        let upserts = LockedValue<[UpsertWorkspaceAgentPortShareRequest]>([])
        let deletes = LockedValue<[DeleteWorkspaceAgentPortShareRequest]>([])
        let shareFetches = LockedValue(0)
    }

    struct Setup {
        var listening: [Int] = [3000, 5173, 8080]
        var shares: [[String: Any]] = [share(8080, "public", "https"), share(9000, "organization", "http", agent: "other")]
        var maxLevel: String? = "public"
        var controlsSharedPorts = false
        var canUpdate = true
        var upsert: @Sendable (UpsertWorkspaceAgentPortShareRequest) async throws -> Void = { _ in }
    }

    nonisolated static func share(_ port: Int, _ level: String, _ proto: String, agent: String = "main") -> [String: Any] {
        ["workspace_id": "10000065-0000-4000-8000-000000000101", "agent_name": agent, "port": port, "share_level": level, "protocol": proto]
    }

    func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
        try WireJSON.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func model(
        _ setup: Setup = Setup(),
        preferences: PortProtocolPreference = PortProtocolPreference(read: { _ in nil }, write: { _, _ in })
    ) throws -> (PortsModel, Requests) {
        let workspace = try Fixture.decode(Workspace.self, "workspace-detail")
        let agent = try #require(workspace.latestBuild.resources.flatMap { $0.agents ?? [] }.first)
        let requests = Requests()
        let listening = try decode(WorkspaceAgentListeningPortsResponse.self, [
            "ports": setup.listening.map { ["process_name": "node", "network": "tcp", "port": $0] },
        ])
        let shares = try decode(WorkspaceAgentPortShares.self, ["shares": setup.shares])
        var templateJSON: [String: Any] = [
            "id": workspace.templateID, "organization_id": "o", "organization_name": "coder", "organization_display_name": "Coder",
            "name": "t", "display_name": "T", "icon": "", "active_version_id": "v", "build_time_stats": [String: Int](),
            "deprecated": false, "deprecation_message": "", "require_active_version": false, "allow_user_cancel_workspace_jobs": false,
        ]
        templateJSON["max_port_share_level"] = setup.maxLevel
        let template = try decode(Template.self, templateJSON)
        // The wire name, so a typo in `FeatureName` fails here.
        let entitlements = try decode(Entitlements.self, [
            "features": ["control_shared_ports": ["entitlement": "entitled", "enabled": setup.controlsSharedPorts]], "has_license": true,
        ])
        let canUpdate = setup.canUpdate
        let upsert = setup.upsert
        let service = PortsService(
            listeningPorts: { _ in listening },
            portShares: { _ in
                requests.shareFetches.withLock { $0 += 1 }
                return shares
            },
            upsertShare: { _, request in
                requests.upserts.withLock { $0.append(request) }
                try await upsert(request)
            },
            deleteShare: { _, request in requests.deletes.withLock { $0.append(request) } },
            template: { _ in template },
            permissions: { _ in ["updateWorkspace": canUpdate] },
            entitlements: { entitlements }
        )
        let host = PortForwardHost(
            wildcardHostname: "*.apps.example.com", scheme: "https", agentName: agent.name, workspaceName: workspace.name, ownerName: workspace.ownerName
        )
        let model = PortsModel(
            workspace: workspace, agent: agent, host: host, service: service, cache: QueryCache(), preferences: preferences,
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        return (model, requests)
    }

    func loaded(_ setup: Setup = Setup(), preferences: PortProtocolPreference? = nil) async throws -> (PortsModel, Requests) {
        let (model, requests) = try preferences.map { try self.model(setup, preferences: $0) } ?? self.model(setup)
        model.start()
        await until {
            model.hasLoadedListeningPorts && model.sharedPorts != nil && model.template != nil && model.canUpdate == setup.canUpdate
        }
        try await Task.sleep(for: .milliseconds(20))
        return (model, requests)
    }

    @Test("A typed port is an integer from 9 to 65535, trimmed, with nothing after it")
    func typedPortValidation() {
        #expect(PortsModel.parsePort("8") == nil)
        #expect(PortsModel.parsePort("9") == 9)
        #expect(PortsModel.parsePort("65535") == 65535)
        #expect(PortsModel.parsePort("65536") == nil)
        #expect(PortsModel.parsePort("8080abc") == nil)
        #expect(PortsModel.parsePort("") == nil)
        #expect(PortsModel.parsePort(" 8080 ") == 8080)
    }

    @Test("The list explains no ports, a typed port to connect to, and a port out of range")
    func emptyMessages() async throws {
        let (empty, _) = try await loaded(Setup(listening: [], shares: []))
        #expect(empty.emptyMessage == "No open ports were detected.")

        let (model, _) = try await loaded()
        #expect(model.emptyMessage == nil)
        model.query = " 8081 "
        #expect(model.emptyMessage == "No listening port matches \"8081\". Connect to it anyway if it is not detected yet.")
        #expect(model.connectURL?.absoluteString == "https://8081--main--maintainer--jordan.apps.example.com/")
        model.query = "70000"
        #expect(model.emptyMessage == "No listening port matches \"70000\". Enter a port from 9 to 65535 to connect.")
        #expect(model.connectURL == nil)
    }

    @Test("The port range never takes the locale's grouping")
    func portRangeIgnoresGrouping() {
        let german = Locale(identifier: "de_DE")
        #expect(PortsModel.portRangeMessage(locale: german) == "Enter a port from 9 to 65535.")
        #expect(PortsModel.portRangeMessage(query: "70000", locale: german).contains("65535"))
    }

    @Test("Shared ports leave the listening list, the query filters it, and other agents' shares are dropped")
    func listeningExcludesSharedAndFilters() async throws {
        let (model, _) = try await loaded()
        #expect(model.sharedPorts?.map(\.port) == [8080])
        #expect(model.unsharedPorts.map(\.port) == [3000, 5173])
        model.query = "51"
        #expect(model.filteredPorts.map(\.port) == [5173])
    }

    @Test(
        "The template's widest level and the license decide the levels offered",
        arguments: [
            (nil as String?, false, [true, true, true], WorkspaceAgentPortShareLevel.authenticated, nil as String?),
            ("public", true, [true, true, true], .authenticated, nil),
            ("authenticated", true, [true, true, false], .authenticated, "This workspace template does not allow sharing ports publicly."),
            ("organization", true, [true, false, false], .organization, "This workspace template does not allow sharing ports outside of its organization."),
            ("owner", true, [false, false, false], .authenticated, nil),
        ]
    )
    func shareLevelLimits(
        maxLevel: String?, controls: Bool, allowed: [Bool], defaultLevel: WorkspaceAgentPortShareLevel, note: String?
    ) async throws {
        let (model, _) = try await loaded(Setup(maxLevel: maxLevel, controlsSharedPorts: controls))
        await until { model.controlsSharedPorts == controls }
        #expect(PortsModel.shareLevels.map(model.isAllowed) == allowed)
        #expect(model.canSharePorts == allowed[0])
        #expect(model.showsShareControls == allowed[0])
        #expect(model.defaultShareLevel == defaultLevel)
        #expect(model.levelLimitNote == note)
    }

    @Test("A listening port shares with the listening protocol and the default level, then the shares reload")
    func quickShareSendsProtocolAndDefaultLevel() async throws {
        let (model, requests) = try await loaded()
        model.setListeningProtocol(.https)
        let fetches = requests.shareFetches.value
        await model.share(try #require(model.unsharedPorts.first))
        #expect(requests.upserts.value == [
            UpsertWorkspaceAgentPortShareRequest(agentName: "main", port: 3000, shareLevel: .authenticated, shareProtocol: .https),
        ])
        #expect(requests.shareFetches.value == fetches + 1)
    }

    @Test("Changing a share's protocol or level resends it whole; choosing the current value sends nothing")
    func protocolAndLevelChangesSendBodies() async throws {
        let (model, requests) = try await loaded()
        let share = try #require(model.sharedPorts?.first)
        await model.setProtocol(.https, for: share)
        await model.setProtocol(.http, for: share)
        await model.setLevel(.organization, for: share)
        #expect(requests.upserts.value == [
            UpsertWorkspaceAgentPortShareRequest(agentName: "main", port: 8080, shareLevel: .public, shareProtocol: .http),
            UpsertWorkspaceAgentPortShareRequest(agentName: "main", port: 8080, shareLevel: .organization, shareProtocol: .https),
        ])
    }

    @Test("Remove sends the agent and the port")
    func removeSendsDeleteBody() async throws {
        let (model, requests) = try await loaded()
        await model.remove(try #require(model.sharedPorts?.first))
        #expect(requests.deletes.value == [DeleteWorkspaceAgentPortShareRequest(agentName: "main", port: 8080)])
    }

    @Test("The Share port form stays disabled until the port is valid, sends its values, then resets")
    func shareFormSubmitsAndResets() async throws {
        let (model, requests) = try await loaded(Setup(maxLevel: "organization", controlsSharedPorts: true))
        await until { model.defaultShareLevel == .organization }
        #expect(model.formPort.isEmpty)
        #expect(!model.canSubmitForm)
        #expect(model.formPortError == nil)
        model.formPort = "70000"
        #expect(!model.canSubmitForm)
        #expect(model.formPortError == "Enter a port from 9 to 65535.")
        #expect(await model.submitForm() == false)
        model.formPort = "8081"
        model.formProtocol = .https
        #expect(model.formLevel == .organization)
        #expect(await model.submitForm())
        #expect(requests.upserts.value == [
            UpsertWorkspaceAgentPortShareRequest(agentName: "main", port: 8081, shareLevel: .organization, shareProtocol: .https),
        ])
        #expect(model.formPort.isEmpty)
        #expect(model.formProtocol == .http)
        #expect(model.formLevelChoice == nil)
    }

    @Test("A refused change shows the server's message and keeps the list and the form")
    func failedChangeShowsMessageInline() async throws {
        var setup = Setup()
        setup.upsert = { _ in
            throw APIError.http(status: 400, response: APIErrorResponse(message: "Port sharing level not allowed."), body: nil)
        }
        let (model, requests) = try await loaded(setup)
        let fetches = requests.shareFetches.value
        model.formPort = "8081"
        #expect(await model.submitForm() == false)
        #expect(model.mutationErrorText?.title == "Port sharing level not allowed.")
        #expect(model.formPort == "8081")
        #expect(model.sharedPorts?.map(\.port) == [8080])
        #expect(requests.shareFetches.value == fetches)
        #expect(!model.isChangePending)
    }

    @Test("A second change waits for the first")
    func oneChangeAtATime() async throws {
        let gate = AsyncStream<Void>.makeStream()
        var setup = Setup()
        setup.upsert = { _ in for await _ in gate.stream { return } }
        let (model, requests) = try await loaded(setup)
        let first = Task { await model.share(try #require(model.unsharedPorts.first)) }
        await until { model.pendingPort == 3000 }
        await model.share(try #require(model.unsharedPorts.last))
        await model.remove(try #require(model.sharedPorts?.first))
        gate.continuation.yield()
        _ = await first.result
        #expect(requests.upserts.value.map(\.port) == [3000])
        #expect(requests.deletes.value.isEmpty)
    }

    @Test("Without the update permission the shares show without controls and nothing is sent")
    func readOnlyWithoutUpdatePermission() async throws {
        let (model, requests) = try await loaded(Setup(canUpdate: false))
        #expect(model.sharedPorts?.map(\.port) == [8080])
        #expect(!model.showsShareControls)
        await model.share(try #require(model.unsharedPorts.first))
        await model.remove(try #require(model.sharedPorts?.first))
        model.formPort = "8081"
        #expect(await model.submitForm() == false)
        #expect(requests.upserts.value.isEmpty)
        #expect(requests.deletes.value.isEmpty)
    }

    @Test("The listening protocol is kept per workspace under the web's key and builds the s-suffixed host")
    func protocolPersistsPerWorkspace() async throws {
        let store = LockedValue<[String: String]>([:])
        func preference() -> PortProtocolPreference {
            PortProtocolPreference(read: { key in store.value[key] }, write: { key, value in store.withLock { $0[key] = value } })
        }
        let (model, _) = try await loaded(preferences: preference())
        #expect(model.listeningURL(8080)?.absoluteString == "https://8080--main--maintainer--jordan.apps.example.com/")
        model.setListeningProtocol(.https)
        #expect(store.value == ["listening-ports-protocol-workspace-10000065-0000-4000-8000-000000000101": "https"])
        #expect(model.listeningURL(8080)?.absoluteString == "https://8080s--main--maintainer--jordan.apps.example.com/")
        #expect(preference().value(workspaceID: model.workspace.id) == .https)
        #expect(preference().value(workspaceID: "another") == .http)
    }
}

/// Waits for a condition the model reaches through its own tasks.
@MainActor
func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<1000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(2))
    }
    Issue.record("condition not reached", sourceLocation: sourceLocation)
}
