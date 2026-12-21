@testable import CoderDemo
import CoderModels
import Foundation
import Testing

@Suite struct DemoWorkspaceFixtureTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func workspaceDetailFixturesDecodeAndCrossReference() throws {
        let workspaces = try DemoFixtures.decode([Workspace].self, "workspaces", now: now)
        let templates = try DemoFixtures.decode([Template].self, "templates", now: now)
        let versions = try DemoFixtures.decode([String: TemplateVersion].self, "template-versions", now: now)
        let builds = try DemoFixtures.decode([String: [WorkspaceBuild]].self, "workspace-builds", now: now)
        let buildLogs = try DemoFixtures.decode([String: [ProvisionerJobLog]].self, "build-logs", now: now)
        let timings = try DemoFixtures.decode([String: WorkspaceBuildTimings].self, "build-timings", now: now)
        let agentLogs = try DemoFixtures.decode([String: [WorkspaceAgentLog]].self, "agent-logs", now: now)
        let ports = try DemoFixtures.decode([String: WorkspaceAgentListeningPortsResponse].self, "listening-ports", now: now)
        let regions = try DemoFixtures.decode(RegionsResponse.self, "regions", now: now)
        let ssh = try DemoFixtures.decode(SSHConfigResponse.self, "deployment-ssh", now: now)
        let quota = try DemoFixtures.decode(WorkspaceQuota.self, "workspace-quota", now: now)

        let templateByID = Dictionary(uniqueKeysWithValues: templates.map { ($0.id, $0) })
        #expect(templateByID.values.map(\.displayName).sorted() == ["Go on Docker", "Node on Docker"])
        #expect(templateByID.values.allSatisfy { versions[$0.activeVersionID] != nil })
        #expect(regions.regions.count == 1)
        #expect(regions.regions.allSatisfy { $0.healthy })
        #expect(quota.budget > quota.creditsConsumed)
        #expect(ssh.hostnamePrefix == "coder.")

        for workspace in workspaces {
            let workspaceBuilds = try #require(builds[workspace.id])
            #expect(workspaceBuilds.count == 4)
            #expect(workspaceBuilds.first?.id == workspace.latestBuild.id)
            #expect(workspaceBuilds.map(\.buildNumber) == [4, 3, 2, 1])

            let template = try #require(templateByID[workspace.templateID])
            #expect(template.name == workspace.templateName)
            #expect(template.displayName == workspace.templateDisplayName)
            #expect(template.activeVersionID == workspace.templateActiveVersionID)

            for build in workspaceBuilds {
                let logs = try #require(buildLogs[build.id])
                #expect((10...16).contains(logs.count))
                #expect(zip(logs, logs.dropFirst()).allSatisfy { $0.id < $1.id })
                #expect(Set(logs.map(\.stage)).isSubset(of: ["Setting up", "Planning Infrastructure", "Starting workspace", "Stopping workspace"]))
                if build.id == workspace.latestBuild.id {
                    #expect(timings[build.id] != nil)
                }
            }

            let agent = workspace.latestBuild.resources.first?.agents?.first
            if workspace.latestBuild.status == .running {
                let agentID = try #require(agent?.id)
                let logs = try #require(agentLogs[agentID])
                #expect((8...12).contains(logs.count))
                #expect(logs.allSatisfy { $0.sourceID == agent?.logSources.first?.id })
                let agentPorts = try #require(ports[agentID])
                #expect(!agentPorts.ports.isEmpty)
            } else {
                #expect(agent == nil)
            }
        }
    }
}