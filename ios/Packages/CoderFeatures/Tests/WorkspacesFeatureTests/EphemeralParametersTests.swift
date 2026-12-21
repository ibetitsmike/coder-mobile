import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

extension WorkspaceActionsModelTests {
    nonisolated private static let parameters = [
        PreviewParameter(name: "disk", displayName: "Disk size", description: "GB", ephemeral: true),
        PreviewParameter(name: "region", displayName: "Region", ephemeral: false),
    ]

    private func gated(
        _ workspace: Workspace,
        log: CallLog,
        evaluate: @escaping @Sendable (String, String) async throws -> DynamicParametersResponse = { _, _ in
            DynamicParametersResponse(id: 1, parameters: WorkspaceActionsModelTests.parameters)
        },
        timeout: Duration = .seconds(5)
    ) -> WorkspaceActionsModel {
        var stub = service(workspace, log: log)
        stub.dynamicParameters = { version, owner in
            log.append("evaluate \(version) \(owner)")
            return try await evaluate(version, owner)
        }
        return WorkspaceActionsModel(
            cache: QueryCache(), service: stub, deploymentURL: deployment, isOwner: false, sleep: { _ in },
            ephemeralCheckTimeout: timeout
        )
    }

    @Test("Start on the page asks first when a parameter is ephemeral; Continue starts")
    func ephemeralStart() async throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = .stopped }
        let log = CallLog()
        let actions = gated(workspace, log: log)
        actions.perform(.start, on: workspace, surface: .detail)
        await until { actions.ephemeralPrompt != nil }
        let prompt = try #require(actions.ephemeralPrompt)
        #expect(prompt.action == .start)
        #expect(prompt.parameters.map(\.name) == ["disk"])
        #expect(log.calls == ["evaluate \(workspace.latestBuild.templateVersionID) \(workspace.ownerID)"])
        actions.continueAfterEphemeralPrompt(prompt)
        #expect(actions.ephemeralPrompt == nil)
        await until { log.calls.count == 2 }
        #expect(log.calls.last == "start \(workspace.latestBuild.templateVersionID)")
    }

    @Test("Restart on the page asks first; Continue opens the restart confirmation")
    func ephemeralRestart() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        let actions = gated(workspace, log: log)
        actions.perform(.restart, on: workspace, surface: .detail)
        await until { actions.ephemeralPrompt != nil }
        let prompt = try #require(actions.ephemeralPrompt)
        #expect(prompt.action == .restart)
        actions.continueAfterEphemeralPrompt(prompt)
        #expect(actions.confirmation?.title == "Restart your workspace?")
        #expect(log.calls.count == 1)
    }

    @Test("Retry on the page asks first, and Continue starts whatever the failed transition was")
    func ephemeralRetry() async throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .failed
            $0.latestBuild.transition = .stop
        }
        let log = CallLog()
        let actions = gated(workspace, log: log)
        actions.perform(.retry, on: workspace, surface: .detail)
        await until { actions.ephemeralPrompt != nil }
        let prompt = try #require(actions.ephemeralPrompt)
        #expect(prompt.action == .start)
        actions.continueAfterEphemeralPrompt(prompt)
        await until { log.calls.count == 2 }
        #expect(log.calls.last == "start \(workspace.latestBuild.templateVersionID)")
    }

    @Test("No ephemeral parameter, a failed evaluate, or one slower than the timeout builds at once")
    func ephemeralNone() async throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = .stopped }
        let start = "start \(workspace.latestBuild.templateVersionID)"
        let evaluations: [@Sendable (String, String) async throws -> DynamicParametersResponse] = [
            { _, _ in DynamicParametersResponse(id: 1, parameters: [PreviewParameter(name: "region", ephemeral: false)]) },
            { _, _ in throw URLError(.badServerResponse) },
            { _, _ in
                try await Task.sleep(for: .seconds(60))
                return DynamicParametersResponse(id: 1, parameters: WorkspaceActionsModelTests.parameters)
            },
        ]
        for evaluate in evaluations {
            let log = CallLog()
            let actions = gated(workspace, log: log, evaluate: evaluate, timeout: .milliseconds(50))
            actions.perform(.start, on: workspace, surface: .detail)
            await until { log.calls.contains(start) }
            #expect(actions.ephemeralPrompt == nil)
        }
    }

    @Test("The list and the page's other actions do not evaluate")
    func ephemeralNotChecked() async throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = .stopped }
        let log = CallLog()
        let actions = gated(workspace, log: log)
        actions.perform(.start, on: workspace, surface: .list)
        await until { !log.calls.isEmpty }
        #expect(log.calls == ["start \(workspace.latestBuild.templateVersionID)"])
        let running = try Fixture.workspace()
        actions.perform(.stop, on: running, surface: .detail)
        await until { log.calls.count == 2 }
        #expect(log.calls.last == "stop \(running.id)")
    }

    @Test("Go to workspace parameters asks for the form on the build's version once the sheet is gone")
    func goToParametersRequestsFormOnBuildVersion() async throws {
        for (command, workspace) in [
            (WorkspaceCommand.start, try Fixture.workspace { $0.latestBuild.status = .stopped }),
            (.restart, try Fixture.workspace()),
        ] {
            let actions = gated(workspace, log: CallLog())
            actions.perform(command, on: workspace, surface: .detail)
            await until { actions.ephemeralPrompt != nil }
            actions.goToParameters(from: try #require(actions.ephemeralPrompt))
            #expect(actions.ephemeralPrompt == nil)
            #expect(actions.parametersRequest == nil)
            actions.ephemeralPromptDismissed()
            #expect(actions.parametersRequest == WorkspaceParametersRequest(
                workspaceID: workspace.id, ownerName: workspace.ownerName, workspaceName: workspace.name,
                templateVersionID: workspace.latestBuild.templateVersionID
            ))
        }
    }

    @Test("Go builds nothing and asks nothing more; a sheet closed without Go opens no form")
    func continueAfterGoIsNotOffered() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        let actions = gated(workspace, log: log)
        actions.perform(.restart, on: workspace, surface: .detail)
        await until { actions.ephemeralPrompt != nil }
        actions.goToParameters(from: try #require(actions.ephemeralPrompt))
        actions.ephemeralPromptDismissed()
        #expect(actions.confirmation == nil)
        #expect(log.calls.count == 1)
        #expect(actions.sequences.isEmpty)

        actions.parametersRequest = nil
        actions.perform(.restart, on: workspace, surface: .detail)
        await until { actions.ephemeralPrompt != nil }
        actions.ephemeralPrompt = nil
        actions.ephemeralPromptDismissed()
        #expect(actions.parametersRequest == nil)
        #expect(log.calls.count == 2)
    }
}
