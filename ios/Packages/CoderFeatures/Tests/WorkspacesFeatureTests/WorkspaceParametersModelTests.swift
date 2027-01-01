import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import PortsFeature
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Workspace parameters")
struct WorkspaceParametersModelTests {
    let dashboard = URL(string: "https://coder.example.com/@jordan/maintainer/settings/parameters")!

    func model(
        values: [WorkspaceBuildParameter] = [],
        parameters: [PreviewParameter] = [],
        readError: (any Error)? = nil,
        log: CallLog = CallLog()
    ) throws -> WorkspaceParametersModel {
        let workspace = try Fixture.workspace()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in workspace })
        service.buildParameters = { buildID in
            log.append("read \(buildID)")
            if let readError { throw readError }
            return values
        }
        service.evaluateParameters = { version, owner, inputs in
            log.append("evaluate \(version) \(owner) \(inputs.map { "\($0.name)=\($0.value)" }.joined(separator: ","))")
            return DynamicParametersResponse(id: 1, parameters: parameters)
        }
        return WorkspaceParametersModel(workspace: workspace, service: service, dashboardURL: dashboard)
    }

    @Test("The latest build's values are read, then evaluated against its template version")
    func readsBuildValuesThenEvaluatesWithThem() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        let model = try model(
            values: [WorkspaceBuildParameter(name: "region", value: "eu")],
            parameters: [PreviewParameter(name: "region", displayName: "Region", ephemeral: false, value: NullHCLString(value: "eu", valid: true))],
            log: log
        )
        #expect(model.phase == .loading)
        model.load()
        await until { model.form.rows.count == 1 }
        #expect(log.calls == [
            "read \(workspace.latestBuild.id)",
            "evaluate \(workspace.latestBuild.templateVersionID) \(workspace.ownerID) region=eu",
        ])
        #expect(model.form.rows.first?.title == "Region")
        #expect(model.form.rows.first?.value == "eu")
    }

    @Test("An option's value shows as the option's name, a multi-select's as each name")
    func optionValueShowsOptionName() async throws {
        let options = [
            PreviewParameterOption(name: "Europe", value: NullHCLString(value: "eu", valid: true)),
            PreviewParameterOption(name: "United States", value: NullHCLString(value: "us", valid: true)),
        ]
        let model = try model(parameters: [
            PreviewParameter(name: "region", ephemeral: false, value: NullHCLString(value: "eu", valid: true), options: options, formType: "radio"),
            PreviewParameter(name: "regions", ephemeral: false, value: NullHCLString(value: "[\"us\",\"eu\"]", valid: true), options: options, formType: "multi-select"),
        ])
        model.load()
        await until { model.form.rows.count == 2 }
        #expect(model.form.rows.map(\.value) == ["Europe", "United States, Europe"])
        #expect(model.form.rows.first?.title == "region")
    }

    @Test("A masked value is never shown, and VoiceOver says it is hidden")
    func maskedValueHidden() async throws {
        let model = try model(parameters: [
            PreviewParameter(
                name: "token", ephemeral: false, value: NullHCLString(value: "s3cret", valid: true),
                styling: PreviewParameterStyling(maskInput: true)
            ),
            PreviewParameter(name: "empty", ephemeral: false),
        ])
        model.load()
        await until { model.form.rows.count == 2 }
        let masked = try #require(model.form.rows.first)
        #expect(masked.masked)
        #expect(masked.accessibilityValue == "Value hidden")
        #expect(!masked.accessibilityValue.contains("s3cret"))
        #expect(model.form.rows.last?.accessibilityValue == "No value")
    }

    @Test("Immutable and ephemeral parameters carry their badges, required its mark")
    func immutableAndEphemeralBadges() async throws {
        let model = try model(parameters: [
            PreviewParameter(name: "disk", ephemeral: false, mutable: false, required: true),
            PreviewParameter(name: "debug", ephemeral: true),
        ])
        model.load()
        await until { model.form.rows.count == 2 }
        #expect(model.form.rows.map(\.immutable) == [true, false])
        #expect(model.form.rows.map(\.ephemeral) == [false, true])
        #expect(model.form.rows.map(\.required) == [true, false])
    }

    @Test("Rows follow the evaluation's order field, ties in the order it returned them")
    func orderFollowsEvaluate() async throws {
        let model = try model(parameters: [
            PreviewParameter(name: "c", ephemeral: false, order: 2),
            PreviewParameter(name: "a", ephemeral: false, order: 1),
            PreviewParameter(name: "b", ephemeral: false, order: 1),
        ])
        model.load()
        await until { model.form.rows.count == 3 }
        #expect(model.form.rows.map(\.name) == ["a", "b", "c"])
    }

    @Test("A template without parameters loads empty")
    func emptyShowsNoParameters() async throws {
        let model = try model()
        model.load()
        await until { model.phase == .loaded }
        #expect(model.form.rows.isEmpty)
    }

    @Test("A failed read shows the server's message, else a fallback, and Retry reads again")
    func failedReadShowsRetry() async throws {
        let log = CallLog()
        let apiError = APIError.http(
            status: 500,
            response: APIErrorResponse(message: "Internal error fetching workspace build parameters.", detail: "timeout"),
            body: nil
        )
        let model = try model(readError: apiError, log: log)
        model.load()
        await until { model.phase == .failed }
        #expect(model.errorText?.title == "Internal error fetching workspace build parameters.")
        #expect(model.errorText?.detail == "timeout")
        model.retry()
        await until { log.calls.count == 2 && model.phase == .failed }
        #expect(log.calls.allSatisfy { $0.hasPrefix("read ") })

        let offline = try self.model(readError: URLError(.notConnectedToInternet))
        offline.load()
        await until { offline.phase == .failed }
        #expect(offline.errorText?.title == "Couldn't load the parameters.")
        #expect(offline.errorText?.detail == nil)
    }

    @Test("Edit in dashboard opens the workspace's parameters settings")
    func editInDashboardURL() async throws {
        let workspace = try Fixture.workspace()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in workspace })
        service.watchWorkspace = { _ in AsyncStream { _ in } }
        let actions = WorkspaceActionsModel(
            cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false, sleep: { _ in }
        )
        let detail = WorkspaceDetailModel(
            ownerName: workspace.ownerName, workspaceName: workspace.name, actions: actions, service: service, canUseAgents: false, portPreferences: .inMemory(),
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        detail.start()
        await until { detail.workspace != nil }
        detail.showParameters()
        #expect(detail.parameters?.dashboardURL.absoluteString == "https://coder.example.com/@jordan/maintainer/settings/parameters")
        detail.stop()
    }

    @Test("An open restart question sends nothing offline")
    func anOpenRestartQuestionSendsNothingOffline() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        var service = stubService(workspace, log: log)
        service.buildParameters = { _ in [WorkspaceBuildParameter(name: "region", value: "eu")] }
        service.evaluateParameters = { _, _, _ in
            DynamicParametersResponse(id: 1, parameters: [
                PreviewParameter(
                    name: "region", ephemeral: false,
                    value: NullHCLString(value: "eu", valid: true)
                )
            ])
        }
        service.startWithParameters = { _, _, _ in
            log.append("start")
            return build(from: workspace, number: workspace.latestBuild.buildNumber + 2, transition: .start)
        }
        let actions = WorkspaceActionsModel(
            cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false, sleep: { _ in }
        )
        let model = WorkspaceParametersModel(
            workspace: workspace, service: service, dashboardURL: dashboard, actions: actions,
            permissions: { [AuthorizationRequest.WorkspacePermission.updateWorkspace: true] }
        )
        model.load()
        await until { model.phase == .loaded }
        await until { model.canSubmit }
        model.submit()
        await until { model.confirmingRestart }
        #expect(model.confirmingRestart)

        actions.isServerUnreachable = { true }
        let calls = log.calls
        model.confirmRestart()
        #expect(log.calls == calls)
        #expect(actions.toast?.text == "You're offline")
        #expect(model.submission == nil)
    }

    @Test("A dialog's request opens its workspace's form on the requested version")
    func detailTakesParametersRequest() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in workspace })
        service.watchWorkspace = { _ in AsyncStream { _ in } }
        service.buildParameters = { _ in [] }
        service.evaluateParameters = { version, _, _ in
            log.append("evaluate \(version)")
            return DynamicParametersResponse(id: 0, parameters: [])
        }
        let actions = WorkspaceActionsModel(
            cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false, sleep: { _ in }
        )
        let detail = WorkspaceDetailModel(
            ownerName: workspace.ownerName, workspaceName: workspace.name, actions: actions, service: service, canUseAgents: false, portPreferences: .inMemory(),
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        let other = WorkspaceParametersRequest(workspaceID: "other", ownerName: workspace.ownerName, workspaceName: "other", templateVersionID: "v13")
        actions.parametersRequest = other
        detail.takeParametersRequest()
        detail.start()
        await until { detail.workspace != nil }
        detail.takeParametersRequest()
        #expect(detail.parameters == nil)
        #expect(actions.parametersRequest == other)

        actions.parametersRequest = WorkspaceParametersRequest(
            workspaceID: workspace.id, ownerName: workspace.ownerName, workspaceName: workspace.name, templateVersionID: "v13"
        )
        detail.takeParametersRequest()
        #expect(actions.parametersRequest == nil)
        let form = try #require(detail.parameters)
        form.load()
        await until { form.phase == .loaded }
        #expect(log.calls == ["evaluate v13"])
        detail.stop()
    }
}
