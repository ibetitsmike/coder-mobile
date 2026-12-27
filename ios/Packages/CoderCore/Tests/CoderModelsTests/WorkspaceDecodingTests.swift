import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

@Suite("Workspace decoding")
struct WorkspaceDecodingTests {
    @Test("Captured workspace list decodes")
    func list() throws {
        let response = try Fixture.decode(WorkspacesResponse.self, "workspaces-owner-me", "captured-local")
        #expect(!response.workspaces.isEmpty)
        #expect(response.count == response.workspaces.count)
        #expect(response.workspaces.allSatisfy { $0.latestBuild.status.isKnown })
        #expect(response.workspaces.allSatisfy { $0.latestBuild.transition.isKnown })
        #expect(response.workspaces.allSatisfy { $0.latestBuild.reason.isKnown })
        #expect(response.workspaces.allSatisfy { $0.latestBuild.job.status.isKnown })
        #expect(response.workspaces.allSatisfy { $0.latestBuild.job.type.isKnown })
        #expect(response.workspaces.allSatisfy { $0.automaticUpdates.isKnown })

        let agents = response.workspaces.flatMap { workspace in
            workspace.latestBuild.resources.flatMap { $0.agents ?? [] }
        }
        #expect(!agents.isEmpty)
        #expect(agents.allSatisfy { $0.status.isKnown && $0.lifecycleState.isKnown })
        #expect(agents.allSatisfy { $0.startupScriptBehavior.isKnown })
        #expect(agents.allSatisfy { agent in agent.displayApps.allSatisfy(\.isKnown) })
        #expect(agents.allSatisfy { agent in agent.scripts.allSatisfy { $0.status?.isKnown ?? true } })
    }

    @Test("Captured single workspace decodes")
    func single() throws {
        let workspace = try Fixture.decode(Workspace.self, "workspace-detail", "captured-local")
        #expect(!workspace.id.isEmpty)
        #expect(!workspace.name.isEmpty)
        #expect(workspace.latestBuild.status.isKnown)
        #expect(workspace.latestBuild.transition.isKnown)
        #expect(workspace.health.failingAgents.allSatisfy { !$0.isEmpty })
    }

    @Test("Unknown latest_build.status decodes as unknown")
    func unknownStatus() throws {
        var object = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("workspace-detail", "captured-local"))
        var build = try #require(object["latest_build"]?.objectValue)
        build["status"] = .string("teleporting")
        object["latest_build"] = .object(build)
        let data = try JSONEncoder().encode(object)
        let workspace = try WireJSON.decoder.decode(Workspace.self, from: data)
        #expect(workspace.latestBuild.status == .unknown("teleporting"))
        #expect(workspace.latestBuild.status.rawValue == "teleporting")
    }

    @Test func aDeadlineChangeDecodes() throws {
        #expect(try Fixture.decode(Workspace.self, "workspace-detail").latestBuild.deadlineChange == nil)
        var object = try JSONDecoder().decode([String: JSONValue].self, from: Fixture.data("workspace-detail"))
        var build = try #require(object["latest_build"]?.objectValue)
        build["deadline_change"] = .object([
            "reason": .string("future"),
            "changed_at": .string("2025-07-15T14:28:00Z"),
            "changed_by": .object(["username": .string("ada")]),
            "sources": .array([
                .object(["type": .string("future"), "display_name": .string("Future")]),
                .object(["type": .string("app"), "display_name": .string("Cursor")]),
                .object(["type": .string("app"), "display_name": .string("Cursor")]),
                .object(["type": .string("connection")]),
            ]),
        ])
        object["latest_build"] = .object(build)
        let data = try JSONEncoder().encode(object)
        let workspace = try WireJSON.decoder.decode(Workspace.self, from: data)
        let change = try #require(workspace.latestBuild.deadlineChange)
        #expect(change.reason == "future")
        #expect(change.changedBy?.username == "ada")
        #expect(change.activityNames == ["Cursor"])
    }

    @Test("Known enum raw values round trip")
    func enumRoundTrip() {
        for status in WorkspaceStatus.knownCases {
            #expect(WorkspaceStatus(rawValue: status.rawValue) == status)
        }
        for transition in WorkspaceTransition.knownCases {
            #expect(WorkspaceTransition(rawValue: transition.rawValue) == transition)
        }
        #expect(ProvisionerJobStatus(rawValue: "unknown") == .unknownStatus)
        #expect(WorkspaceRole(rawValue: "") == .none)
        #expect(WorkspaceAppSharingLevel(rawValue: "public") == .`public`)
    }

    @Test("Port shares decode, unknown share_level falls back to unknown, and the upsert answers one share")
    func portShares() throws {
        let json = #"{"shares":[{"workspace_id":"w1","agent_name":"main","port":8080,"share_level":"public","protocol":"https"},{"workspace_id":"w1","agent_name":"main","port":3000,"share_level":"team","protocol":"http"}]}"#
        let shares = try WireJSON.decoder.decode(WorkspaceAgentPortShares.self, from: Data(json.utf8))

        #expect(shares.shares.count == 2)
        let first = try #require(shares.shares.first)
        #expect(first.workspaceID == "w1")
        #expect(first.agentName == "main")
        #expect(first.port == 8080)
        #expect(first.shareLevel == .`public`)
        #expect(first.shareLevel.rawValue == "public")
        #expect(first.shareProtocol == .https)
        #expect(first.shareProtocol.isKnown)

        let second = try #require(shares.shares.last)
        #expect(second.port == 3000)
        #expect(second.shareLevel == .unknown("team"))
        #expect(second.shareLevel.rawValue == "team")
        #expect(second.shareProtocol == .http)

        let upserted = #"{"workspace_id":"w1","agent_name":"main","port":5173,"share_level":"authenticated","protocol":"http"}"#
        let share = try WireJSON.decoder.decode(WorkspaceAgentPortShare.self, from: Data(upserted.utf8))
        #expect(share.port == 5173)
        #expect(share.shareLevel == .authenticated)
    }

    @Test("Deployment SSH config decodes")
    func sshConfig() throws {
        let json = #"{"hostname_prefix":"coder.","hostname_suffix":"coder","ssh_config_options":{"ForwardAgent":"yes"}}"#
        let config = try WireJSON.decoder.decode(SSHConfigResponse.self, from: Data(json.utf8))

        #expect(config.hostnamePrefix == "coder.")
        #expect(config.hostnameSuffix == "coder")
        #expect(config.sshConfigOptions == ["ForwardAgent": "yes"])
    }
}