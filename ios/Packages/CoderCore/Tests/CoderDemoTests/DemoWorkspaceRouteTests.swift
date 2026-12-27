import CoderAPI
import CoderDemo
import CoderModels
import CoderRealtime
import Foundation
import Testing

@Suite(.timeLimit(.minutes(1))) struct DemoWorkspaceRouteTests {
    private let server: DemoServer
    private let client: APIClient

    init() throws {
        server = try DemoServer(pacing: .immediate)
        client = server.makeClient()
    }

    private func workspaces() async throws -> [Workspace] {
        try await client.send(API.getWorkspaces(q: "owner:me", limit: 0, offset: 0)).workspaces
    }

    private func socket(_ request: APIRequest<EmptyResponse>) async throws -> AsyncThrowingStream<SocketSignal, any Error> {
        server.connect(try await client.webSocketRequest(request).request)
    }

    @Test func aWorkspacesDetailReadsDecode() async throws {
        let user = try await client.send(API.getAuthenticatedUser())
        for workspace in try await workspaces() {
            let builds = try await client.send(API.getWorkspaceBuilds(workspaceID: workspace.id))
            #expect(builds.first?.id == workspace.latestBuild.id)
            let numbered = try await client.send(API.getWorkspaceBuildByNumber(
                username: user.username, workspaceName: workspace.name, buildNumber: builds[1].buildNumber
            ))
            #expect(numbered.id == builds[1].id)
            for build in builds {
                #expect(try await client.send(API.getWorkspaceBuild(buildID: build.id)).id == build.id)
                #expect(try await client.send(API.getWorkspaceBuildLogs(buildID: build.id)).isEmpty == false)
                _ = try await client.send(API.workspaceBuildTimings(buildID: build.id))
            }
            let template = try await client.send(API.getTemplate(templateID: workspace.templateID))
            #expect(template.name == workspace.templateName)
            let version = try await client.send(API.getTemplateVersion(versionID: template.activeVersionID))
            #expect(version.id == workspace.templateActiveVersionID)
            let parameters = try await client.send(API.evaluateDynamicParameters(templateVersionID: version.id, ownerID: user.id))
            #expect(parameters.parameters.isEmpty == false)
            #expect(try await client.send(API.getWorkspaceAgentSharedPorts(workspaceID: workspace.id)).shares.isEmpty)
            #expect(try await client.send(API.getWorkspaceSharingSettings(organization: workspace.organizationID)).sharingDisabled)
            for agent in workspace.latestBuild.resources.flatMap({ $0.agents ?? [] }) {
                #expect(try await client.send(API.getWorkspaceAgentLogs(agentID: agent.id)).isEmpty == false)
                #expect(try await client.send(API.getAgentListeningPorts(agentID: agent.id)).ports.isEmpty == false)
            }
        }
        #expect(try await client.send(API.getTemplates()).count == 2)
        #expect(try await client.send(API.getWorkspaceProxyRegions()).regions.map(\.healthy) == [true])
        #expect(try await client.send(API.getDeploymentSSHConfig()).hostnameSuffix == "coder")
        let quota = try await client.send(API.getWorkspaceQuota(organizationName: "demo", username: user.username))
        #expect(quota.budget > quota.creditsConsumed)
        #expect(server.unservedRoutes.isEmpty)
    }

    @Test func buildLogsStreamOneLogAFrameThenClose() async throws {
        let build = try #require(try await workspaces().first).latestBuild
        let logs = try await client.send(API.getWorkspaceBuildLogs(buildID: build.id))
        var streamed: [ProvisionerJobLog] = []
        await #expect(throws: SocketClosed(closeCode: 1000)) {
            for try await signal in try await socket(API.watchBuildLogsByBuildID(buildID: build.id, after: logs[1].id)) {
                if case .frame(let frame) = signal {
                    streamed.append(try WireJSON.decoder.decode(ProvisionerJobLog.self, from: frame.data))
                }
            }
        }
        #expect(streamed == Array(logs.dropFirst(2)))
    }

    @Test func agentLogsStreamInOneFrame() async throws {
        let agent = try #require(try await workspaces().first?.latestBuild.resources.first?.agents?.first)
        let logs = try await client.send(API.getWorkspaceAgentLogs(agentID: agent.id))
        for try await signal in try await socket(API.watchWorkspaceAgentLogs(agentID: agent.id, after: 0)) {
            if case .frame(let frame) = signal {
                #expect(try WireJSON.decoder.decode([WorkspaceAgentLog].self, from: frame.data) == logs)
                break
            }
        }
    }

    /// The workspace of each frame on its watch, until one has `status`.
    private func watch(_ workspaceID: String, until status: WorkspaceStatus, _ act: () async throws -> Void) async throws -> [Workspace] {
        struct Watched: Decodable {
            var data: Workspace
        }
        var seen: [Workspace] = []
        for try await signal in try await socket(API.watchWorkspace(workspaceID: workspaceID)) {
            switch signal {
            case .open:
                try await act()
            case .frame(let frame):
                let workspace = try WireJSON.decoder.decode(Watched.self, from: frame.data).data
                seen.append(workspace)
                if workspace.latestBuild.status == status { return seen }
            }
        }
        return seen
    }

    @Test func aStopAndAStartPlayABuildOnTheWatch() async throws {
        let workspace = try #require(try await workspaces().first { $0.latestBuild.status == .running })
        let agent = try #require(workspace.latestBuild.resources.first?.agents?.first)
        let stopping = try await watch(workspace.id, until: .stopped) {
            let build = try await client.send(API.stopWorkspace(workspaceID: workspace.id))
            #expect(build.status == .stopping)
            #expect(build.buildNumber == workspace.latestBuild.buildNumber + 1)
        }
        #expect(stopping.map(\.latestBuild.status) == [.running, .stopping, .stopped])
        let stopped = try #require(stopping.last)
        #expect(stopped.latestBuild.resources.allSatisfy { ($0.agents ?? []).isEmpty })
        #expect(stopped.latestBuild.job.status == .succeeded)
        let builds = try await client.send(API.getWorkspaceBuilds(workspaceID: workspace.id))
        #expect(builds.map(\.id).prefix(2) == [stopped.latestBuild.id, workspace.latestBuild.id])
        // The new build's log starts when the build did.
        let log = try #require(try await client.send(API.getWorkspaceBuildLogs(buildID: stopped.latestBuild.id)).first)
        #expect(abs(log.createdAt.date.timeIntervalSinceNow) < 60)

        let starting = try await watch(workspace.id, until: .running) {
            _ = try await client.send(API.startWorkspace(workspaceID: workspace.id, templateVersionID: workspace.templateActiveVersionID))
        }
        #expect(starting.map(\.latestBuild.status) == [.stopped, .starting, .running])
        let started = try #require(starting.last)
        #expect(started.latestBuild.resources.first?.agents?.map(\.id) == [agent.id])
        #expect(try await client.send(API.getWorkspace(workspaceID: workspace.id)).latestBuild.id == started.latestBuild.id)
    }

    @Test func aNewWorkspaceBuildsAndGetsItsOwnAgent() async throws {
        let user = try await client.send(API.getAuthenticatedUser())
        for template in try await client.send(API.getTemplates()) {
            let version = template.activeVersionID
            _ = try await client.send(API.getTemplateVersionPresets(versionID: version))
            #expect(try await client.send(API.getTemplateVersionExternalAuth(versionID: version, userID: user.id)).isEmpty)
            let request = CreateWorkspaceRequest(
                templateVersionID: version, name: "new-\(template.name)", richParameterValues: [.init(name: "project", value: "demo")]
            )
            let created = try await client.send(API.createWorkspace(userID: user.id, request: request))
            #expect(created.name == request.name && created.templateID == template.id)
            #expect(created.latestBuild.buildNumber == 1 && created.latestBuild.status == .starting)
            #expect(created.latestBuild.resources.allSatisfy { ($0.agents ?? []).isEmpty })
            let logs = try await client.send(API.getWorkspaceBuildLogs(buildID: created.latestBuild.id))
            #expect(!logs.isEmpty)
            let running = try #require(try await watch(created.id, until: .running) {}.last)
            let agent = try #require(running.latestBuild.resources.first?.agents?.first)
            #expect(try await workspaces().filter { $0.latestBuild.resources.contains { ($0.agents ?? []).contains { $0.id == agent.id } } }.count == 1)
            #expect(try await !client.send(API.getWorkspaceAgentLogs(agentID: agent.id)).isEmpty)
            #expect(try await client.send(API.getWorkspaceBuilds(workspaceID: created.id)).count == 1)
            await #expect(throws: APIError.self) { try await client.send(API.createWorkspace(userID: user.id, request: request)) }
        }
    }

    @Test func aNewWorkspaceAfterDeleteCopiesTheOriginalAgents() async throws {
        let user = try await client.send(API.getAuthenticatedUser())
        let original = try #require(try await workspaces().first)
        _ = try await watch(original.id, until: .deleted) {
            _ = try await client.send(API.deleteWorkspace(workspaceID: original.id))
        }
        let template = try await client.send(API.getTemplate(templateID: original.templateID))
        let request = CreateWorkspaceRequest(
            templateVersionID: template.activeVersionID, name: "replacement",
            richParameterValues: [.init(name: "project", value: "demo")]
        )
        let created = try await client.send(API.createWorkspace(userID: user.id, request: request))
        let running = try #require(try await watch(created.id, until: .running) {}.last)
        #expect(try #require(running.latestBuild.resources.first?.agents?.first).status == .connected)
        let logs = try await client.send(API.getWorkspaceBuildLogs(buildID: running.latestBuild.id))
        #expect(!logs.isEmpty)
    }

    @Test func aWorkspaceThatBeganStoppedStartsWithItsAgent() async throws {
        let workspace = try #require(try await workspaces().first { $0.latestBuild.status == .stopped })
        let frames = try await watch(workspace.id, until: .running) {
            _ = try await client.send(API.startWorkspace(workspaceID: workspace.id, templateVersionID: workspace.latestBuild.templateVersionID))
        }
        let agent = try #require(frames.last?.latestBuild.resources.first?.agents?.first)
        #expect(agent.status == .connected)
        // The chat on that workspace can watch its git state now.
        let chat = try #require(try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false")).first {
            $0.workspaceID == workspace.id
        })
        #expect(chat.agentID == agent.id)
    }

    /// The list's Select mode sends its builds and favorites side by side.
    @Test func aBatchOfBuildsAndFavoritesRunsSideBySide() async throws {
        let all = try await workspaces()
        let running = all.filter { $0.latestBuild.status == .running }
        let stopped = all.filter { $0.latestBuild.status == .stopped }
        #expect(running.map(\.name) == ["storefront-api", "mobile-app"])
        #expect(stopped.map(\.name) == ["docs-site", "billing-worker"])
        #expect(all.first { $0.name == "data-pipeline" }?.latestBuild.status == .failed)
        let client = client
        try await withThrowingTaskGroup(of: WorkspaceBuild.self) { group in
            for workspace in running {
                group.addTask { try await client.send(API.stopWorkspace(workspaceID: workspace.id)) }
            }
            for workspace in stopped {
                group.addTask {
                    try await client.send(API.startWorkspace(workspaceID: workspace.id, templateVersionID: workspace.latestBuild.templateVersionID))
                }
            }
            for try await build in group {
                #expect(build.status == (build.transition == .stop ? .stopping : .starting))
            }
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for workspace in all {
                group.addTask { _ = try await client.send(API.putFavoriteWorkspace(workspaceID: workspace.id)) }
            }
            try await group.waitForAll()
        }
        var settled: [String: WorkspaceStatus] = [:]
        for _ in 0..<500 {
            settled = Dictionary(uniqueKeysWithValues: try await workspaces().map { ($0.name, $0.latestBuild.status) })
            if settled["storefront-api"] == .stopped, settled["mobile-app"] == .stopped,
               settled["docs-site"] == .running, settled["billing-worker"] == .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(settled == [
            "storefront-api": .stopped, "mobile-app": .stopped, "docs-site": .running, "billing-worker": .running, "data-pipeline": .failed,
        ])
        #expect(try await workspaces().allSatisfy(\.favorite))
    }

    @Test func parametersAndResolveAutostart() async throws {
        let all = try await workspaces()
        #expect(all.filter(\.outdated).map(\.name) == ["docs-site", "data-pipeline"])
        let docs = try #require(all.first { $0.outdated })
        let built = try await client.send(API.getTemplateVersion(versionID: docs.latestBuild.templateVersionID))
        let active = try await client.send(API.getTemplateVersion(versionID: docs.templateActiveVersionID))
        #expect(built.name == "v11")
        #expect(active.message.isEmpty == false)
        // v12 dropped docs-site's region, lowered its worker limit and
        // added a required project.
        #expect(try await client.send(API.getWorkspaceResolveAutostart(workspaceID: docs.id)).parameterMismatch)
        let previous = try await client.send(API.getWorkspaceBuildParameters(buildID: docs.latestBuild.id))
        #expect(previous.map(\.name) == ["region", "workers", "verbose", "flavor"])
        await #expect(throws: APIError.http(status: 400, response: APIErrorResponse(message: "Unable to validate parameters", validations: [
            ValidationError(field: "region", detail: "Value must be a valid option; the value \"eu-west\" must be defined as one of options"),
            ValidationError(field: "workers", detail: "Invalid parameter value according to 'validation' block; value 6 is more than the maximum 4"),
            ValidationError(field: "project", detail: "Required parameter not provided; parameter value is null"),
        ]), body: nil)) {
            try await client.send(API.changeWorkspaceVersionBuild(workspaceID: docs.id, templateVersionID: docs.templateActiveVersionID))
        }

        // With new values the update's start build moves the workspace to
        // the active version, without the parameter v12 removed and with
        // the new immutable one's default.
        let values = [
            WorkspaceBuildParameter(name: "region", value: "us-east"),
            WorkspaceBuildParameter(name: "workers", value: "4"),
            WorkspaceBuildParameter(name: "project", value: "docs"),
            WorkspaceBuildParameter(name: "flavor", value: "spicy"),
        ]
        let frames = try await watch(docs.id, until: .running) {
            _ = try await client.send(API.changeWorkspaceVersionBuild(
                workspaceID: docs.id, templateVersionID: docs.templateActiveVersionID, buildParameters: values
            ))
        }
        let updated = try #require(frames.last)
        #expect(updated.outdated == false)
        #expect(updated.latestBuild.templateVersionID == docs.templateActiveVersionID)
        #expect(updated.latestBuild.templateVersionName == "v12")
        let after = try await client.send(API.getWorkspaceBuildParameters(buildID: updated.latestBuild.id))
        #expect(after.map { "\($0.name)=\($0.value)" } == [
            "region=us-east", "workers=4", "project=docs", "tier=standard", "flavor=plain", "clean_cache=false",
            #"ides=["vscode"]"#, "labels=[]",
        ])
        #expect(try await client.send(API.getWorkspaceResolveAutostart(workspaceID: docs.id)).parameterMismatch == false)
        #expect(server.unservedRoutes.isEmpty)
    }

    /// v12's cache switch is ephemeral: a build records the value it was
    /// given, and the next one is back to the default.
    @Test func ephemeralValueResetsOnTheNextBuild() async throws {
        let user = try await client.send(API.getAuthenticatedUser())
        let billing = try #require(try await workspaces().first { $0.name == "billing-worker" })
        let version = billing.latestBuild.templateVersionID
        let evaluated = try await client.send(API.evaluateDynamicParameters(templateVersionID: version, ownerID: user.id))
        #expect(evaluated.parameters.filter(\.ephemeral).map(\.name) == ["clean_cache"])

        let cleaned = try await watch(billing.id, until: .running) {
            _ = try await client.send(API.startWorkspace(
                workspaceID: billing.id, templateVersionID: version, buildParameters: [WorkspaceBuildParameter(name: "clean_cache", value: "true")]
            ))
        }
        let first = try #require(cleaned.last)
        #expect(try await client.send(API.getWorkspaceBuildParameters(buildID: first.latestBuild.id)).first { $0.name == "clean_cache" }?.value == "true")
        _ = try await watch(billing.id, until: .stopped) {
            _ = try await client.send(API.stopWorkspace(workspaceID: billing.id))
        }
        let started = try await watch(billing.id, until: .running) {
            _ = try await client.send(API.startWorkspace(workspaceID: billing.id, templateVersionID: version))
        }
        let next = try #require(started.last)
        let values = try await client.send(API.getWorkspaceBuildParameters(buildID: next.latestBuild.id))
        #expect(values.first { $0.name == "clean_cache" }?.value == "false")
        #expect(values.first { $0.name == "project" }?.value == "billing")
        #expect(server.unservedRoutes.isEmpty)
    }

    /// v12's list parameters: a multi-select of IDEs and free labels, both
    /// JSON arrays, with a diagnostic for a value that is no option.
    @Test func listParametersEvaluateAndBuild() async throws {
        let user = try await client.send(API.getAuthenticatedUser())
        let mobile = try #require(try await workspaces().first { $0.name == "mobile-app" })
        let version = mobile.latestBuild.templateVersionID
        let built = try await client.send(API.getWorkspaceBuildParameters(buildID: mobile.latestBuild.id))
        let evaluated = try await client.send(API.evaluateDynamicParameters(templateVersionID: version, ownerID: user.id, buildParameters: built))
        let ides = try #require(evaluated.parameters.first { $0.name == "ides" })
        #expect(ides.formType == "multi-select")
        #expect(ides.type == "list(string)")
        #expect(ides.value.value == #"["vscode","jetbrains"]"#)
        #expect(ides.options.map(\.value.value) == ["vscode", "jetbrains", "cursor", "zed"])
        #expect(evaluated.parameters.first { $0.name == "labels" }?.formType == "tag-select")
        #expect(evaluated.parameters.allSatisfy { $0.diagnostics.isEmpty })

        var unknown = built
        unknown.removeAll { $0.name == "ides" }
        unknown.append(WorkspaceBuildParameter(name: "ides", value: #"["vscode","emacs"]"#))
        let rejected = try await client.send(API.evaluateDynamicParameters(templateVersionID: version, ownerID: user.id, buildParameters: unknown))
        #expect(rejected.parameters.first { $0.name == "ides" }?.diagnostics.map(\.detail) == [#"the value "emacs" must be defined as one of options"#])

        _ = try await watch(mobile.id, until: .stopped) {
            _ = try await client.send(API.stopWorkspace(workspaceID: mobile.id))
        }
        let values = [
            WorkspaceBuildParameter(name: "ides", value: #"["cursor","vscode"]"#),
            WorkspaceBuildParameter(name: "labels", value: #"["ios","beta"]"#),
        ]
        let started = try await client.send(API.startWorkspace(workspaceID: mobile.id, templateVersionID: version, buildParameters: values))
        let after = try await client.send(API.getWorkspaceBuildParameters(buildID: started.id))
        #expect(after.first { $0.name == "ides" }?.value == #"["cursor","vscode"]"#)
        #expect(after.first { $0.name == "labels" }?.value == #"["ios","beta"]"#)
        #expect(server.unservedRoutes.isEmpty)
    }

    /// data-pipeline's immutable flavor is no option of v12, so no value
    /// the user can send lets it update.
    @Test func anImmutableValueTheNewVersionRejectsBlocksTheUpdate() async throws {
        let user = try await client.send(API.getAuthenticatedUser())
        let pipeline = try #require(try await workspaces().first { $0.name == "data-pipeline" })
        let built = try await client.send(API.getWorkspaceBuildParameters(buildID: pipeline.latestBuild.id))
        let evaluated = try await client.send(API.evaluateDynamicParameters(
            templateVersionID: pipeline.templateActiveVersionID, ownerID: user.id, buildParameters: built
        ))
        let flavor = try #require(evaluated.parameters.first { $0.name == "flavor" })
        #expect(flavor.mutable == false)
        #expect(flavor.diagnostics.map(\.summary) == ["Value must be a valid option"])
        let values = [
            WorkspaceBuildParameter(name: "project", value: "pipeline"),
            WorkspaceBuildParameter(name: "flavor", value: "plain"),
        ]
        await #expect(throws: APIError.http(status: 400, response: APIErrorResponse(message: "Unable to validate parameters", validations: [
            ValidationError(field: "flavor", detail: "Value must be a valid option; the value \"vanilla\" must be defined as one of options"),
        ]), body: nil)) {
            try await client.send(API.changeWorkspaceVersionBuild(
                workspaceID: pipeline.id, templateVersionID: pipeline.templateActiveVersionID, buildParameters: values
            ))
        }
    }

    /// The parameters form: evaluate reports a CPU count outside its
    /// validation, and a start with new values keeps them for the next read.
    @Test func dockerGoParametersEvaluateAndBuildWithNewValues() async throws {
        let user = try await client.send(API.getAuthenticatedUser())
        let workspace = try #require(try await workspaces().first { $0.name == "storefront-api" })
        let version = workspace.latestBuild.templateVersionID
        let built = try await client.send(API.getWorkspaceBuildParameters(buildID: workspace.latestBuild.id))
        #expect(built.map(\.name) == ["branch", "cpu", "region", "jetbrains", "memory", "image", "registry_token"])

        let evaluated = try await client.send(API.evaluateDynamicParameters(templateVersionID: version, ownerID: user.id, buildParameters: built))
        #expect(evaluated.id == 0)
        #expect(evaluated.parameters.map(\.formType) == ["input", "input", "dropdown", "switch", "slider", "input", "input"])
        #expect(evaluated.parameters.map(\.mutable) == [true, true, true, true, true, false, true])
        #expect(evaluated.parameters.allSatisfy { $0.diagnostics.isEmpty })
        #expect(evaluated.parameters.last?.styling.maskInput == true)

        var tooMany = built
        tooMany[1].value = "40"
        let rejected = try await client.send(API.evaluateDynamicParameters(templateVersionID: version, ownerID: user.id, buildParameters: tooMany))
        #expect(rejected.parameters[1].value.value == "40")
        #expect(rejected.parameters[1].diagnostics.map(\.detail) == ["CPU cores must be between 2 and 16."])

        let stopping = try await watch(workspace.id, until: .stopped) {
            _ = try await client.send(API.stopWorkspace(workspaceID: workspace.id))
        }
        let stopped = try #require(stopping.last)
        #expect(try await client.send(API.getWorkspaceBuildParameters(buildID: stopped.latestBuild.id)) == built)
        let changes = [WorkspaceBuildParameter(name: "cpu", value: "8"), WorkspaceBuildParameter(name: "branch", value: "release")]
        let start = try await client.send(API.startWorkspace(workspaceID: workspace.id, templateVersionID: version, buildParameters: changes))
        let after = try await client.send(API.getWorkspaceBuildParameters(buildID: start.id))
        #expect(after.first { $0.name == "cpu" }?.value == "8")
        #expect(after.first { $0.name == "branch" }?.value == "release")
        #expect(after.first { $0.name == "image" }?.value == "codercom/enterprise-golang:ubuntu")
        #expect(server.unservedRoutes.isEmpty)
    }

    @Test func aMembersWorkspaceWritesRoundTrip() async throws {
        let workspace = try #require(try await workspaces().first)
        _ = try await client.send(API.putFavoriteWorkspace(workspaceID: workspace.id))
        #expect(try await client.send(API.getWorkspace(workspaceID: workspace.id)).favorite)
        _ = try await client.send(API.deleteFavoriteWorkspace(workspaceID: workspace.id))
        #expect(try await client.send(API.getWorkspace(workspaceID: workspace.id)).favorite == false)

        let deadline = Date(timeIntervalSince1970: 1_900_000_000)
        _ = try await client.send(API.putWorkspaceExtension(workspaceID: workspace.id, deadline: deadline))
        #expect(try await client.send(API.getWorkspace(workspaceID: workspace.id)).latestBuild.deadline?.date == deadline)
    }

    @Test func aMovedStopTimeSaysWhy() async throws {
        let workspace = try #require(try await workspaces().first { $0.latestBuild.transition == .start })
        let deadline = Date(timeIntervalSince1970: 1_900_000_000)
        _ = try await client.send(API.putWorkspaceExtension(workspaceID: workspace.id, deadline: deadline))
        var updated = try await client.send(API.getWorkspace(workspaceID: workspace.id))
        #expect(updated.latestBuild.deadlineChange?.reason == "user_changed")

        _ = try await client.send(API.putWorkspaceAutostop(workspaceID: workspace.id, ttlMs: nil))
        updated = try await client.send(API.getWorkspace(workspaceID: workspace.id))
        #expect(updated.latestBuild.deadlineChange?.reason == "autostop_disabled")
        #expect(updated.latestBuild.deadline == updated.latestBuild.maxDeadline)
    }

    @Test func aSchedulesWritesRoundTrip() async throws {
        let workspace = try #require(try await workspaces().first)
        let schedule = "CRON_TZ=UTC 30 09 * * 1-5"
        _ = try await client.send(API.putWorkspaceAutostart(workspaceID: workspace.id, schedule: schedule))
        _ = try await client.send(API.putWorkspaceAutostop(workspaceID: workspace.id, ttlMs: 7_200_000))
        var updated = try await client.send(API.getWorkspace(workspaceID: workspace.id))
        #expect(updated.autostartSchedule == schedule)
        #expect(updated.ttlMs == 7_200_000)

        _ = try await client.send(API.putWorkspaceAutostart(workspaceID: workspace.id, schedule: ""))
        _ = try await client.send(API.putWorkspaceAutostop(workspaceID: workspace.id, ttlMs: nil))
        updated = try await client.send(API.getWorkspace(workspaceID: workspace.id))
        #expect(updated.autostartSchedule == nil)
        #expect(updated.ttlMs == nil)
    }

    @Test func aDeletedWorkspaceLeavesTheListAndStaysReadableByName() async throws {
        let workspace = try #require(try await workspaces().first)
        let frames = try await watch(workspace.id, until: .deleted) {
            let build = try await client.send(API.deleteWorkspace(workspaceID: workspace.id, orphan: false))
            #expect(build.transition == .delete)
            #expect(build.status == .deleting)
        }
        #expect(frames.last?.latestBuild.resources.isEmpty == true)
        #expect(try await workspaces().count == 4)
        let named = try await client.send(API.getWorkspaceByOwnerAndName(username: "me", workspaceName: workspace.name))
        #expect(named.latestBuild.status == .deleted)
        do {
            _ = try await client.send(API.getWorkspace(workspaceID: workspace.id))
            Issue.record("a deleted workspace is gone by ID")
        } catch let error as APIError {
            #expect(error.status == 410)
        }
        await #expect(throws: APIError.self) { try await client.send(API.deleteWorkspace(workspaceID: workspace.id)) }
        #expect(try await DemoServer().makeClient().send(API.getWorkspaces(q: "owner:me", limit: 0, offset: 0)).count == 5)
        #expect(server.unservedRoutes.isEmpty)
    }
}
