import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Workspace actions")
struct WorkspaceActionsModelTests {
    let deployment = URL(string: "https://coder.example.com")!

    func service(_ workspace: Workspace, log: CallLog, script: BuildScript = BuildScript([:])) -> WorkspacesService {
        stubService(workspace, log: log, script: script)
    }

    func model(_ service: WorkspacesService, cache: QueryCache = QueryCache(), store: WorkspaceSequenceStore = .memory()) -> WorkspaceActionsModel {
        WorkspaceActionsModel(
            cache: cache, service: service, deploymentURL: deployment, isOwner: false,
            registry: WorkspaceSequenceRegistry(store: store), sleep: { _ in }
        )
    }

    func seedList(_ cache: QueryCache, _ workspace: Workspace) {
        cache.setData(.workspaces(q: "owner:me"), as: InfiniteData<WorkspacesResponse>.self) { _ in
            InfiniteData(pages: [WorkspacesResponse(workspaces: [workspace], count: 1)], pageParams: [0])
        }
    }

    func listStatus(_ cache: QueryCache) -> WorkspaceStatus? {
        cache.data(.workspaces(q: "owner:me"), as: InfiniteData<WorkspacesResponse>.self)?.pages.first?.workspaces.first?.latestBuild.status
    }

    // MARK: Items

    @Test("Menu items use the list labels, buttons the page labels")
    func labels() throws {
        let workspace = try Fixture.workspace { $0.outdated = true }
        let actions = model(service(workspace, log: CallLog()))
        #expect(actions.items(for: workspace, surface: .list).map(\.label) == ["Update and restart workspace", "Stop workspace", "Restart workspace"])
        #expect(actions.items(for: workspace, surface: .detail).map(\.label) == ["Update and restart…", "Stop", "Restart…"])
    }

    @Test("Retry never deletes a workspace after a transition that the app does not know")
    func retryUnknownTransition() async throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .failed
            $0.latestBuild.transition = .unknown("archive")
        }
        let log = CallLog()
        let actions = model(service(workspace, log: log))
        actions.perform(.retry, on: workspace, surface: .list)
        await until { actions.toast != nil }
        #expect(actions.toast?.style == .error)
        #expect(log.calls.isEmpty)
    }

    @Test("A starting build shows a disabled placeholder on the page and Cancel where allowed")
    func placeholders() throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .starting
            $0.templateAllowUserCancelWorkspaceJobs = true
        }
        let actions = model(service(workspace, log: CallLog()))
        let detail = actions.items(for: workspace, surface: .detail)
        #expect(detail.map(\.label) == ["Starting…", "Cancel"])
        #expect(detail.map(\.disabled) == [true, false])
        #expect(actions.items(for: workspace, surface: .list).map(\.label) == ["Cancel build"])
    }

    @Test("The inline row action prefers cancel, then retry, start and stop")
    func inlineAction() throws {
        let running = try Fixture.workspace { $0.outdated = true }
        let starting = try Fixture.workspace {
            $0.latestBuild.status = .starting
            $0.templateAllowUserCancelWorkspaceJobs = true
        }
        let stopped = try Fixture.workspace { $0.latestBuild.status = .stopped }
        let failed = try Fixture.workspace { $0.latestBuild.status = .failed }
        let actions = model(service(running, log: CallLog()))
        #expect(actions.inlineAction(for: running)?.command == .stop)
        #expect(actions.inlineAction(for: starting)?.command == .cancel)
        #expect(actions.inlineAction(for: stopped)?.command == .start)
        #expect(actions.inlineAction(for: failed)?.command == .retry)
    }

    // MARK: Confirmations

    @Test("The list confirms stop, the page does not")
    func stopConfirmation() async throws {
        let workspace = try Fixture.workspace()
        let log = CallLog()
        let actions = model(service(workspace, log: log))
        actions.perform(.stop, on: workspace, surface: .list)
        let confirmation = try #require(actions.confirmation)
        #expect(confirmation.title == "Stop workspace")
        #expect(confirmation.message.contains("\"\(workspace.name)\""))
        #expect(confirmation.shortMessage?.contains("\"\(workspace.name)\"") == true)
        #expect(log.calls.isEmpty)
        actions.confirm(confirmation)
        await until { log.calls == ["stop \(workspace.id)"] }

        let pageLog = CallLog()
        let page = model(service(workspace, log: pageLog))
        page.perform(.stop, on: workspace, surface: .detail)
        #expect(page.confirmation == nil)
        await until { pageLog.calls == ["stop \(workspace.id)"] }
    }

    @Test("Cancel sends expect_status only for pending")
    func cancel() async throws {
        let pending = try Fixture.workspace { $0.latestBuild.status = .pending }
        let log = CallLog()
        let actions = model(service(pending, log: log))
        actions.perform(.cancel, on: pending, surface: .list)
        #expect(actions.confirmation?.message.contains("remove the current build from the build queue") == true)
        actions.confirm(try #require(actions.confirmation))
        await until { log.calls == ["cancel \(pending.latestBuild.id) pending"] }

        let starting = try Fixture.workspace { $0.latestBuild.status = .starting }
        let startingLog = CallLog()
        let other = model(service(starting, log: startingLog))
        other.perform(.cancel, on: starting, surface: .detail)
        #expect(other.confirmation?.message.contains("stop the current build process") == true)
        other.confirm(try #require(other.confirmation))
        await until { startingLog.calls == ["cancel \(starting.latestBuild.id) nil"] }
    }

    // MARK: Restart

    @Test("Restart stops, polls until the stop succeeds, then starts on the same version")
    func restart() async throws {
        let workspace = try Fixture.workspace()
        let stopNumber = workspace.latestBuild.buildNumber + 1
        let startNumber = workspace.latestBuild.buildNumber + 2
        let log = CallLog()
        let script = BuildScript([stopNumber: [.running, .succeeded], startNumber: [.running, .succeeded]])
        let cache = QueryCache()
        seedList(cache, workspace)
        let actions = model(service(workspace, log: log, script: script), cache: cache)
        actions.perform(.restart, on: workspace, surface: .list)
        actions.confirm(try #require(actions.confirmation))
        #expect(listStatus(cache) == .stopping)
        #expect(actions.items(for: workspace, surface: .detail).map(\.label) == ["Restarting…"])
        await until { actions.sequences.isEmpty }
        #expect(log.calls == [
            "stop \(workspace.id)", "poll \(stopNumber)", "poll \(stopNumber)",
            "start \(workspace.latestBuild.templateVersionID)", "poll \(startNumber)", "poll \(startNumber)",
        ])
        #expect(actions.toast == nil)
    }

    @Test("A canceled stop ends the restart without starting and rolls the list back")
    func restartCanceled() async throws {
        let workspace = try Fixture.workspace()
        let stopNumber = workspace.latestBuild.buildNumber + 1
        let log = CallLog()
        let cache = QueryCache()
        seedList(cache, workspace)
        let actions = model(service(workspace, log: log, script: BuildScript([stopNumber: [.canceled]])), cache: cache)
        actions.perform(.restart, on: workspace, surface: .detail)
        await until { actions.confirmation != nil }
        #expect(actions.confirmation?.title == "Restart your workspace?")
        actions.confirm(try #require(actions.confirmation))
        await until { actions.sequences.isEmpty }
        #expect(log.calls == ["stop \(workspace.id)", "poll \(stopNumber)"])
        #expect(listStatus(cache) == .running)
        #expect(actions.toast == nil)
    }

    @Test("A failed start after the stop says the workspace is stopped")
    func restartStartFails() async throws {
        let workspace = try Fixture.workspace()
        var stub = service(workspace, log: CallLog())
        stub.start = { _, _ in throw APIError.http(status: 500, response: APIErrorResponse(message: "boom"), body: nil) }
        let actions = model(stub)
        actions.perform(.restart, on: workspace, surface: .list)
        actions.confirm(try #require(actions.confirmation))
        await until { actions.toast != nil }
        #expect(actions.toast?.text == "boom")
        #expect(actions.toast?.description == "The workspace was stopped and is still stopped.")
    }

    // MARK: Update

    @Test("Update reads the active version, stops a running workspace and changes version")
    func update() async throws {
        let workspace = try Fixture.workspace { $0.outdated = true }
        let log = CallLog()
        let actions = model(service(workspace, log: log))
        actions.perform(.update, on: workspace, surface: .detail)
        #expect(actions.confirmation?.title == "Update workspace?")
        actions.confirm(try #require(actions.confirmation))
        await until { actions.sequences.isEmpty }
        #expect(log.calls == [
            "template \(workspace.templateID)", "stop \(workspace.id)", "poll \(workspace.latestBuild.buildNumber + 1)", "change active-version",
        ])
    }

    @Test("Update of a stopped workspace skips the stop")
    func updateStopped() async throws {
        let workspace = try Fixture.workspace {
            $0.outdated = true
            $0.latestBuild.status = .stopped
        }
        let log = CallLog()
        let actions = model(service(workspace, log: log))
        actions.perform(.update, on: workspace, surface: .list)
        actions.confirm(try #require(actions.confirmation))
        await until { actions.sequences.isEmpty }
        #expect(log.calls == ["template \(workspace.templateID)", "change active-version"])
    }

    @Test("Update that needs parameters offers the form on the active version")
    func updateNeedsParametersOpensFormOnActiveVersion() async throws {
        let workspace = try Fixture.workspace { $0.outdated = true }
        var stub = service(workspace, log: CallLog())
        stub.changeVersion = { _, _ in
            throw APIError.http(status: 400, response: APIErrorResponse(
                message: "bad", validations: [ValidationError(field: "region", detail: "required")]
            ), body: nil)
        }
        let actions = model(stub)
        actions.perform(.update, on: workspace, surface: .list)
        actions.confirm(try #require(actions.confirmation))
        await until { actions.buildError != nil }
        let prompt = try #require(actions.buildError)
        #expect(prompt.title == "Update workspace parameters")
        #expect(prompt.lines.first == "This workspace has 1 parameter that must be configured to complete the update.")
        #expect(prompt.parameters == WorkspaceParametersRequest(
            workspaceID: workspace.id, ownerName: workspace.ownerName, workspaceName: workspace.name, templateVersionID: "active-version"
        ))
        #expect(actions.toast == nil)
    }

    @Test("A stopped update is rejected with the web's message when the stop is canceled")
    func updateStopCanceled() async throws {
        let workspace = try Fixture.workspace { $0.outdated = true }
        let script = BuildScript([workspace.latestBuild.buildNumber + 1: [.canceled]])
        let actions = model(service(workspace, log: CallLog(), script: script))
        actions.perform(.update, on: workspace, surface: .list)
        actions.confirm(try #require(actions.confirmation))
        await until { actions.toast != nil }
        #expect(actions.toast?.text == "Workspace stop was canceled.")
    }

    // MARK: Resume

    @Test("A sequence persisted before suspension resumes with its start step")
    func resume() async throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .stopping
            $0.latestBuild.transition = .stop
            $0.latestBuild.buildNumber = 7
        }
        let store = WorkspaceSequenceStore.memory()
        store.save([PendingWorkspaceSequence(
            kind: .restart, surface: .list, workspaceID: workspace.id, ownerName: workspace.ownerName,
            workspaceName: workspace.name, templateVersionID: "v1", stopBuildNumber: 7
        )])
        let log = CallLog()
        let actions = model(service(workspace, log: log), store: store)
        actions.resumePendingSequences()
        await until { actions.sequences.isEmpty && !log.calls.isEmpty }
        #expect(log.calls.prefix(2) == ["poll 7", "start v1"])
        #expect(store.load().isEmpty)
    }

    @Test("A sequence in progress is persisted until its start is sent")
    func persisted() async throws {
        let workspace = try Fixture.workspace()
        let store = WorkspaceSequenceStore.memory()
        var stub = service(workspace, log: CallLog())
        let gate = AsyncStream<Void>.makeStream()
        let base = stub.build
        stub.build = { owner, name, number in
            for await _ in gate.stream { break }
            return try await base(owner, name, number)
        }
        let actions = model(stub, store: store)
        actions.perform(.restart, on: workspace, surface: .detail)
        await until { actions.confirmation != nil }
        actions.confirm(try #require(actions.confirmation))
        await until { store.load().first?.stopBuildNumber != nil }
        #expect(store.load().first?.stopBuildNumber == workspace.latestBuild.buildNumber + 1)
        gate.continuation.finish()
        await until { actions.sequences.isEmpty }
        #expect(store.load().isEmpty)
    }

    // MARK: Retry

    @Test("Retry on the page cleans up a failed start; the list re-sends the transition")
    func retry() async throws {
        let failed = try Fixture.workspace {
            $0.latestBuild.status = .failed
            $0.latestBuild.transition = .start
        }
        let pageLog = CallLog()
        let page = model(service(failed, log: pageLog))
        page.perform(.retry, on: failed, surface: .detail)
        await until { pageLog.calls.count == 3 }
        #expect(pageLog.calls == ["stop \(failed.id)", "poll \(failed.latestBuild.buildNumber + 1)", "start \(failed.latestBuild.templateVersionID)"])

        let listLog = CallLog()
        let list = model(service(failed, log: listLog))
        list.perform(.retry, on: failed, surface: .list)
        await until { !listLog.calls.isEmpty }
        #expect(listLog.calls == ["start \(failed.latestBuild.templateVersionID)"])
    }

    @Test("Page errors: 400 opens the build error dialog, others toast with the workspace name")
    func pageErrors() async throws {
        let workspace = try Fixture.workspace { $0.latestBuild.status = .stopped }
        var stub = service(workspace, log: CallLog())
        stub.start = { _, _ in throw APIError.http(status: 400, response: APIErrorResponse(message: "Invalid", detail: "why"), body: nil) }
        let actions = model(stub)
        actions.perform(.start, on: workspace, surface: .detail)
        await until { actions.buildError != nil }
        #expect(actions.buildError?.title == "Error building workspace")
        #expect(actions.buildError?.lines == ["Message: Invalid", "Detail: why"])

        var other = service(workspace, log: CallLog())
        other.start = { _, _ in throw URLError(.timedOut) }
        let second = model(other)
        second.perform(.start, on: workspace, surface: .detail)
        await until { second.toast != nil }
        #expect(second.toast?.text == "Failed to build workspace \"\(workspace.name)\".")
        second.perform(.start, on: workspace, surface: .list)
        await until { second.toast?.text == "Failed to perform action." }
    }

    @Test("Review workspace settings opens the form on the version the web's page would edit")
    func reviewSettingsUsesParametersVersion() async throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .stopped
            $0.outdated = true
            $0.templateRequireActiveVersion = true
            $0.templateActiveVersionID = "active-version"
        }
        var stub = service(workspace, log: CallLog())
        stub.start = { _, _ in throw APIError.http(status: 400, response: APIErrorResponse(message: "Invalid"), body: nil) }
        let held = model(stub)
        held.perform(.start, on: workspace, surface: .detail)
        await until { held.buildError != nil }
        #expect(held.buildError?.buttonLabel == "Review workspace settings")
        #expect(held.buildError?.parameters == WorkspaceParametersRequest(
            workspaceID: workspace.id, ownerName: workspace.ownerName, workspaceName: workspace.name, templateVersionID: "active-version"
        ))

        let cache = QueryCache()
        cache.setData(.workspacePermissions(workspaceID: workspace.id), as: AuthorizationResponse.self) { _ in
            [AuthorizationRequest.WorkspacePermission.updateWorkspaceVersion: true]
        }
        let admin = model(stub, cache: cache)
        admin.perform(.start, on: workspace, surface: .detail)
        await until { admin.buildError != nil }
        #expect(admin.buildError?.parameters.templateVersionID == workspace.latestBuild.templateVersionID)
    }

    // MARK: Download logs

    @Test("Download logs zips the build log and each agent's log; a build log failure toasts")
    func downloadLogs() async throws {
        let workspace = try Fixture.workspace()
        let line = #"{"id":1,"created_at":"2026-11-20T12:00:00Z","log_source":"provisioner","log_level":"info","stage":"Plan","output":"Terraform 1.9.8"}"#
        let buildLog = try WireJSON.decoder.decode(ProvisionerJobLog.self, from: Data(line.utf8))
        let log = CallLog()
        var stub = service(workspace, log: log)
        stub.buildLogs = { id in
            log.append("build logs \(id)")
            return [buildLog]
        }
        stub.agentLogs = { id in
            log.append("agent logs \(id)")
            throw URLError(.timedOut)
        }
        let actions = model(stub)
        actions.downloadLogs(workspace)
        await until { actions.logsArchive != nil }
        let archive = try #require(actions.logsArchive).url
        #expect(archive.lastPathComponent == "\(workspace.name)-logs.zip")
        #expect(try Data(contentsOf: archive).prefix(2) == Data("PK".utf8))
        #expect(log.calls.contains("build logs \(workspace.latestBuild.id)"))
        #expect(actions.downloadingLogs.isEmpty)

        stub.buildLogs = { _ in throw URLError(.timedOut) }
        let failing = model(stub)
        failing.downloadLogs(workspace)
        await until { failing.toast != nil }
        #expect(failing.toast?.text == "Error downloading workspace \"\(workspace.name)\" logs.")
        #expect(failing.logsArchive == nil)
    }
}
