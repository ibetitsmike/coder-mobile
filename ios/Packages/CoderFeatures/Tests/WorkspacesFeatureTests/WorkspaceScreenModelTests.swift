import CoderAPI
import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import PortsFeature
import QueryCache
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Workspaces list")
struct WorkspacesListModelTests {
    func model(
        log: CallLog, total: Int = 1, status: WorkspaceStatus = .running, fail: Bool = false,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .seconds(3600)) }
    ) throws -> WorkspacesListModel {
        let workspace = try Fixture.workspace { $0.latestBuild.status = status }
        let service = WorkspacesService(
            workspaces: { q, limit, offset in
                log.append("list \(q) \(limit) \(offset)")
                if fail { throw APIError.http(status: 400, response: APIErrorResponse(message: "Invalid workspace search query.", validations: [ValidationError(field: "q", detail: "bad key")]), body: nil) }
                return WorkspacesResponse(workspaces: offset == 0 ? [workspace] : [], count: total)
            },
            workspace: { _, _ in workspace },
            chatsByWorkspace: { ids in
                log.append("chats \(ids.count)")
                return [workspace.id: "chat-1"]
            }
        )
        return WorkspacesListModel(cache: QueryCache(), service: service, canUseAgents: true, sleep: sleep)
    }

    @Test("The first load sends the web's fallback query and page size, then looks up chats")
    func firstLoad() async throws {
        let log = CallLog()
        let list = try model(log: log)
        list.start()
        await until { list.workspaces != nil && list.chatsByWorkspace.count == 1 }
        #expect(log.calls.first == "list owner:me 25 0")
        #expect(list.totalCount == 1)
        #expect(list.count(for: .all) == 1)
        #expect(list.count(for: .running) == 1)
        #expect(list.count(for: .failed) == 0)

        list.cache.removeChatFromChatsByWorkspace("chat-1")
        #expect(list.chatsByWorkspace.isEmpty)
    }

    @Test("Segments and search edit the query the way the filter box does")
    func query() async throws {
        let log = CallLog()
        let list = try model(log: log)
        list.start()
        list.selectSegment(.failed)
        #expect(list.query == "owner:me status:failed")
        #expect(list.segment == .failed)
        list.setSearchText("dev box")
        #expect(list.query == "owner:me status:failed dev box")
        list.selectSegment(.all)
        #expect(list.query == "owner:me dev box")
        list.resetFilter()
        #expect(list.query == "owner:me")
    }

    /// Debounce sleeps take `debounce`; poll sleeps never end.
    static func searchSleep(debounce: Duration = .zero, durations: CallLog? = nil) -> @Sendable (Duration) async throws -> Void {
        { duration in
            durations?.append("\(duration)")
            guard duration == WorkspacesListModel.searchDebounce else { return try await Task.sleep(for: .seconds(3600)) }
            try await Task.sleep(for: debounce)
        }
    }

    @Test("Typing applies the search after the web's 300 ms debounce, once per pause")
    func typingDebounces() async throws {
        let log = CallLog()
        let durations = CallLog()
        let list = try model(log: log, sleep: Self.searchSleep(durations: durations))
        list.start()
        for text in ["d", "de", "dev"] { list.typeSearchText(text) }
        await until { list.query == "owner:me dev" }
        await until { log.calls.contains("list owner:me dev 25 0") }
        #expect(!log.calls.contains { $0.hasPrefix("list owner:me d ") || $0.hasPrefix("list owner:me de ") })
        #expect(durations.calls.contains("\(Duration.milliseconds(300))"))
    }

    @Test("A key:value token still being typed waits for a trailing space")
    func partialChipWithheld() async throws {
        let list = try model(log: CallLog(), sleep: Self.searchSleep())
        list.typeSearchText("dev status:runn")
        await until { list.query == "owner:me dev" }
        list.typeSearchText("dev status:running ")
        await until { list.query == "owner:me status:running dev" }
        #expect(WorkspacesListModel.settledSearchText("has-agent:conn") == "")
        #expect(WorkspacesListModel.settledSearchText("jordan/dev") == "jordan/dev")
    }

    @Test("Return and Clear apply at once and drop a pending debounce")
    func submitCancelsDebounce() async throws {
        let list = try model(log: CallLog(), sleep: Self.searchSleep(debounce: .milliseconds(50)))
        list.typeSearchText("dev")
        list.setSearchText("box")
        #expect(list.query == "owner:me box")
        list.typeSearchText("dev")
        list.setSearchText("")
        #expect(list.query == "owner:me")
        try await Task.sleep(for: .milliseconds(200))
        #expect(list.query == "owner:me")
    }

    @Test("Typed chips replace the applied chip of their key")
    func typedChipsReplace() async throws {
        let list = try model(log: CallLog())
        list.setSearchText("status:running")
        list.setSearchText("status:stopped dev")
        #expect(list.query == "owner:me status:stopped dev")
        list.setSearchText("owner:alice dev")
        #expect(list.query == "owner:alice status:stopped dev")
    }

    @Test("Polling is 5 seconds during a transition, 30 otherwise, and stops on error")
    func polling() async throws {
        let running = try model(log: CallLog())
        #expect(running.pollInterval == .seconds(5))
        running.start()
        await until { running.workspaces != nil }
        #expect(running.pollInterval == .seconds(30))

        let starting = try model(log: CallLog(), status: .starting)
        starting.start()
        await until { starting.workspaces != nil }
        #expect(starting.pollInterval == .seconds(5))

        let failing = try model(log: CallLog(), fail: true)
        failing.start()
        await until { failing.listState.error != nil }
        #expect(failing.pollInterval == nil)
        #expect(failing.queryValidationMessage == "bad key")
    }

    @Test("More pages load while the count exceeds the loaded rows")
    func paging() async throws {
        let log = CallLog()
        let list = try model(log: log, total: 30)
        list.start()
        await until { list.workspaces != nil }
        #expect(list.listState.hasNextPage)
        list.loadMore()
        await until { log.calls.contains("list owner:me 25 25") }
    }

    @Test("Status counts wait for every page; All shows the server count")
    func partialTally() async throws {
        let list = try model(log: CallLog(), total: 30)
        list.start()
        await until { list.unfilteredTally != nil }
        #expect(list.count(for: .all) == 30)
        #expect(list.count(for: .running) == nil)
        #expect(list.count(for: .failed) == nil)
    }

    @Test("Counts from one base query are not shown for another")
    func tallyPerBaseQuery() async throws {
        let list = try model(log: CallLog())
        list.start()
        await until { list.unfilteredTally != nil }
        list.selectSegment(.failed)
        #expect(list.count(for: .running) == 1)
        list.setQuery("owner:alice status:failed")
        #expect(list.count(for: .all) == nil)
        #expect(list.count(for: .running) == nil)
    }
}

@MainActor
@Suite("Workspace detail")
struct WorkspaceDetailModelTests {
    struct Harness {
        let detail: WorkspaceDetailModel
        let watch: AsyncStream<RealtimeEvent>.Continuation
        let metadata: AsyncStream<RealtimeEvent>.Continuation
        let log: CallLog
    }

    static let defaultSleep: @Sendable (Duration) async throws -> Void = { duration in
        if duration > .seconds(1) { try await Task.sleep(for: .seconds(3600)) }
    }

    func harness(
        _ workspace: Workspace, extendFails: Bool = false, permissions: AuthorizationResponse = ["updateWorkspace": true], wildcard: String = "",
        sleep: @escaping @Sendable (Duration) async throws -> Void = defaultSleep,
        now: @escaping @Sendable () -> Date = { Date() },
        savedRegion: ProxyChoice? = nil,
        configure: (inout WorkspacesService, CallLog) -> Void = { _, _ in }
    ) -> Harness {
        let log = CallLog()
        let watch = AsyncStream<RealtimeEvent>.makeStream()
        let metadata = AsyncStream<RealtimeEvent>.makeStream()
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in workspace }
        )
        service.watchWorkspace = { _ in watch.stream }
        service.watchAgentMetadata = { _ in metadata.stream }
        service.permissions = { _ in permissions }
        service.template = { id in
            log.append("template \(id)")
            return Template(id: id, organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "v")
        }
        service.setAutostart = { _, schedule in log.append("autostart \(schedule)") }
        service.setAutostop = { _, ttl in log.append("ttl \(ttl.map { String($0) } ?? "nil")") }
        service.listeningPorts = { _ in try decodeJSON(WorkspaceAgentListeningPortsResponse.self, ["ports": [["process_name": "node", "network": "tcp", "port": 3000]]]) }
        service.regions = {
            try decodeJSON(RegionsResponse.self, ["regions": [[
                "id": "r-1", "name": "primary", "display_name": "Default", "icon_url": "", "healthy": true,
                "path_app_url": "https://coder.example.com", "wildcard_hostname": wildcard,
            ]]])
        }
        service.timings = { id in
            log.append("timings \(id)")
            return WorkspaceBuildTimings()
        }
        service.extend = { _, deadline in
            log.append("extend \(Int(deadline.timeIntervalSince1970))")
            if extendFails { throw APIError.http(status: 400, response: APIErrorResponse(message: "Cannot extend workspace beyond max deadline."), body: nil) }
        }
        configure(&service, log)
        let cache = QueryCache()
        let actions = WorkspaceActionsModel(
            cache: cache, service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false, sleep: { _ in },
            proxies: WorkspaceProxyModel(service: WorkspaceProxyService(regions: service.regions), store: .inMemory(savedRegion))
        )
        let detail = WorkspaceDetailModel(
            ownerName: workspace.ownerName, workspaceName: workspace.name, actions: actions, service: service, canUseAgents: false,
            portPreferences: PortProtocolPreference(read: { _ in nil }, write: { _, _ in }),
            sleep: sleep,
            now: now
        )
        return Harness(detail: detail, watch: watch.continuation, metadata: metadata.continuation, log: log)
    }

    func frame(_ object: some Encodable, type: String = "data") throws -> RealtimeEvent {
        let data = try WireJSON.encoder.encode(object)
        let json = "{\"type\":\"\(type)\",\"data\":\(String(decoding: data, as: UTF8.self))}"
        return .frame(.text(json))
    }

    @Test("Watch frames replace the cached workspace")
    func watch() async throws {
        let workspace = try Fixture.workspace()
        let h = harness(workspace)
        h.detail.start()
        await until { h.detail.workspace != nil && h.detail.permissions != nil }
        var next = workspace
        next.latestBuild.status = .stopping
        h.watch.yield(try frame(next))
        await until { h.detail.workspace?.latestBuild.status == .stopping }
        h.watch.yield(.frame(.text("{not json")))
        await until { h.detail.actions.toast != nil }
        #expect(h.detail.actions.toast?.text == "Unable to process latest data for workspace \"\(workspace.name)\".")
    }

    @Test("The timeline follows the latest build and reads it once its job completed")
    func timelineLoadsForLatestBuild() async throws {
        let stopped = try Fixture.workspace {
            $0.latestBuild.transition = .stop
            $0.latestBuild.status = .stopped
            $0.latestBuild.job.status = .succeeded
            $0.latestBuild.job.completedAt = Timestamp(date: Date())
        }
        let h = harness(stopped)
        h.detail.start()
        await until { h.detail.timings.timeline != nil }
        #expect(h.detail.timings.buildID == stopped.latestBuild.id)
        for status in [WorkspaceStatus.starting, .running] {
            var next = stopped
            next.latestBuild.id = "build-\(status.rawValue)"
            next.latestBuild.transition = .start
            next.latestBuild.status = status
            next.latestBuild.job.status = status == .running ? .succeeded : .running
            next.latestBuild.job.completedAt = status == .running ? Timestamp(date: Date()) : nil
            h.watch.yield(try frame(next))
            await until { h.detail.workspace?.latestBuild.status == status }
            if status == .starting {
                #expect(h.detail.timings.buildID == "build-starting")
                #expect(h.detail.timings.timeline == nil)
            }
        }
        await until { h.detail.timings.timeline != nil }
        #expect(h.detail.timings.buildID == "build-running")
        #expect(h.log.calls.contains("timings \(stopped.latestBuild.id)"))
        #expect(h.log.calls.contains("timings build-running"))
        #expect(!h.log.calls.contains("timings build-starting"))
    }

    @Test("Build history opens the workspace's builds from the detail")
    func historyEntryOpensList() async throws {
        let workspace = try Fixture.workspace()
        let h = harness(workspace)
        h.detail.showBuildHistory()
        #expect(h.detail.buildHistory == nil)
        h.detail.start()
        await until { h.detail.workspace != nil }
        h.detail.showBuildHistory()
        #expect(h.detail.buildHistory?.workspaceID == workspace.id)
        h.detail.stop()
    }

    @Test("The parameters entry opens the latest build's read-only parameters")
    func parametersEntryOpensScreen() async throws {
        let workspace = try Fixture.workspace()
        let h = harness(workspace, configure: { service, log in
            service.buildParameters = { id in
                log.append("parameters \(id)")
                return [WorkspaceBuildParameter(name: "region", value: "eu")]
            }
            service.evaluateParameters = { _, _, _ in
                DynamicParametersResponse(id: 1, parameters: [PreviewParameter(name: "region", ephemeral: false, value: NullHCLString(value: "eu", valid: true))])
            }
        })
        h.detail.showParameters()
        #expect(h.detail.parameters == nil)
        h.detail.start()
        await until { h.detail.workspace != nil }
        h.detail.showParameters()
        let parameters = try #require(h.detail.parameters)
        #expect(parameters.workspaceID == workspace.id)
        parameters.load()
        await until { parameters.form.rows.map(\.value) == ["eu"] }
        #expect(h.log.calls.contains("parameters \(workspace.latestBuild.id)"))
        h.detail.stop()
    }

    /// Records the notice queries the detail sends.
    func noticeHarness(_ workspace: Workspace, mismatch: Bool = true, entitled: Bool = true) -> Harness {
        harness(workspace, configure: { service, log in
            service.templateVersion = { id in
                log.append("version \(id)")
                return TemplateVersion(id: id, name: "v2", message: "Adds **Node 22**.")
            }
            service.resolveAutostart = { id in
                log.append("resolve \(id)")
                return ResolveAutostartResponse(parameterMismatch: mismatch)
            }
            service.ports.entitlements = {
                Entitlements(features: ["advanced_template_scheduling": Feature(entitlement: .entitled, enabled: entitled)], hasLicense: true)
            }
        })
    }

    @Test("resolve-autostart is read only while an update is required for a scheduled autostart")
    func resolveAutostartReadOnlyWhenItMatters() async throws {
        let plain = try Fixture.workspace { $0.outdated = true }
        let h = noticeHarness(plain)
        h.detail.start()
        await until { h.detail.notices.first?.kind == .updateAvailable }
        #expect(!h.log.calls.contains { $0.hasPrefix("resolve") })

        var required = plain
        required.automaticUpdates = .always
        required.autostartSchedule = "CRON_TZ=UTC 30 9 * * 1-5"
        h.watch.yield(try frame(required))
        await until { h.detail.notices.first?.kind == .autostartDisabled }
        #expect(h.log.calls.filter { $0.hasPrefix("resolve") } == ["resolve \(plain.id)"])
        h.detail.stop()
    }

    @Test("The active version is read only while the workspace is outdated")
    func latestVersionReadOnlyWhileOutdated() async throws {
        let current = try Fixture.workspace()
        let h = noticeHarness(current)
        h.detail.start()
        await until { h.detail.template != nil && h.detail.permissions != nil }
        #expect(h.detail.notices.isEmpty)
        #expect(!h.log.calls.contains { $0.hasPrefix("version") })

        var outdated = current
        outdated.outdated = true
        h.watch.yield(try frame(outdated))
        await until { h.detail.notices.first?.kind == .updateAvailable }
        #expect(h.log.calls.filter { $0.hasPrefix("version") } == ["version \(current.templateActiveVersionID)"])
        #expect(h.detail.notices.first?.detail == .markdown("Adds **Node 22**."))
        h.detail.stop()
    }

    @Test("Notice buttons run the page's update, restart and activate, and open troubleshooting")
    func noticeActionsRunCommands() async throws {
        let workspace = try Fixture.workspace()
        let h = harness(workspace, configure: { service, log in
            service.activate = { id in
                log.append("activate \(id)")
                return workspace
            }
        })
        h.detail.start()
        await until { h.detail.workspace != nil }
        h.detail.runNoticeAction(.update) { _ in }
        #expect(h.detail.actions.confirmation?.command == .update)
        h.detail.actions.confirmation = nil
        h.detail.runNoticeAction(.restart) { _ in }
        await until { h.detail.actions.confirmation != nil }
        #expect(h.detail.actions.confirmation?.command == .restart)
        h.detail.actions.confirmation = nil
        h.detail.runNoticeAction(.activate) { _ in }
        await until { h.log.calls.contains("activate \(workspace.id)") }
        var opened: [URL] = []
        let help = URL(string: "https://coder.com/docs/troubleshooting")!
        h.detail.runNoticeAction(.troubleshooting(help)) { opened.append($0) }
        #expect(opened == [help])
        h.detail.stop()
    }

    @Test("A queued build's notice appears five seconds after it was created with no new event")
    func pendingAppearsAfterDelayWithoutNewEvent() async throws {
        let clock = TestClock(referenceNow)
        let queued = try Fixture.workspace {
            $0.latestBuild.status = .pending
            $0.latestBuild.job.status = .pending
            $0.latestBuild.job.completedAt = nil
            $0.latestBuild.job.queuePosition = 1
            $0.latestBuild.job.queueSize = 2
            $0.latestBuild.createdAt = Timestamp(date: referenceNow.addingTimeInterval(-1))
        }
        let slept = CallLog()
        let h = harness(queued, sleep: { duration in
            if duration == .milliseconds(4000) {
                slept.append("\(duration)")
                try await Task.sleep(for: .milliseconds(20))
                clock.advance(4)
                return
            }
            try await Self.defaultSleep(duration)
        }, now: { clock.now })
        h.detail.start()
        await until { h.detail.workspace != nil }
        #expect(!h.detail.showsPendingNotice)
        await until { h.detail.showsPendingNotice }
        #expect(slept.calls.count == 1)
        #expect(h.detail.notices.map(\.kind) == [.pending])
        h.detail.stop()
    }

    @Test("Notices follow workspace updates: running hides pending, unhealthy shows")
    func noticesFollowWorkspaceUpdates() async throws {
        let queued = try Fixture.workspace {
            $0.latestBuild.status = .pending
            $0.latestBuild.job.status = .pending
            $0.latestBuild.job.completedAt = nil
            $0.latestBuild.job.queueSize = 2
            $0.latestBuild.createdAt = Timestamp(date: Date().addingTimeInterval(-60))
        }
        let h = harness(queued)
        h.detail.start()
        await until { h.detail.notices.map(\.kind) == [.pending] }

        var running = try Fixture.workspace()
        h.watch.yield(try frame(running))
        await until { h.detail.workspace?.latestBuild.status == .running }
        #expect(h.detail.notices.isEmpty)

        let agentID = try #require(running.latestBuild.agents.first).id
        running.health = try decodeJSON(WorkspaceHealth.self, ["healthy": false, "failing_agents": [agentID]])
        h.watch.yield(try frame(running))
        await until { h.detail.notices.map(\.kind) == [.agentsNeedAttention] }
        h.detail.stop()
    }

    @Test("Connected agents stream metadata and poll ports")
    func agents() async throws {
        let workspace = try Fixture.workspace()
        let agent = try #require(workspace.latestBuild.agents.first)
        let h = harness(workspace)
        h.detail.start()
        await until { h.detail.ports[agent.id] != nil }
        #expect(h.detail.ports[agent.id]?.first?.port == 3000)
        let items: [[String: Any]] = [[
            "result": ["collected_at": Timestamp(date: Date()).rawValue, "age": 1, "value": "34%", "error": ""],
            "description": ["display_name": "CPU", "key": "cpu", "script": "", "interval": 10, "timeout": 1],
        ]]
        let payload = try JSONSerialization.data(withJSONObject: ["type": "data", "data": items])
        h.metadata.yield(.frame(.binary(payload)))
        await until { h.detail.metadata[agent.id]?.first?.meter == 0.34 }
    }

    func onWithDeadline(_ deadline: Date) throws -> Workspace {
        try Fixture.workspace {
            $0.latestBuild.transition = .start
            $0.latestBuild.job.status = .succeeded
            $0.latestBuild.deadline = Timestamp(date: deadline)
            $0.latestBuild.updatedAt = Timestamp(date: Date())
        }
    }

    @Test("+1 hour moves the deadline at once and confirms with the web's toast")
    func extend() async throws {
        let deadline = Date().addingTimeInterval(2 * 3600).rounded()
        let h = harness(try onWithDeadline(deadline))
        h.detail.start()
        await until { h.detail.canAddHour }
        h.detail.addHour()
        #expect(h.detail.deadline == deadline.addingTimeInterval(3600))
        await until { h.detail.actions.toast != nil }
        #expect(h.log.calls.filter { $0.hasPrefix("extend") } == ["extend \(Int(deadline.timeIntervalSince1970) + 3600)"])
        #expect(h.detail.actions.toast?.text.hasPrefix("Shutdown time for") == true)
    }

    @Test("-1 hour moves the deadline back the same way")
    func shorten() async throws {
        let deadline = Date().addingTimeInterval(3 * 3600).rounded()
        let h = harness(try onWithDeadline(deadline))
        h.detail.start()
        await until { h.detail.canSubtractHour }
        h.detail.subtractHour()
        #expect(h.detail.deadline == deadline.addingTimeInterval(-3600))
        await until { h.detail.actions.toast != nil }
        #expect(h.log.calls.filter { $0.hasPrefix("extend") } == ["extend \(Int(deadline.timeIntervalSince1970) - 3600)"])
        #expect(h.detail.actions.toast?.text.hasPrefix("Shutdown time for") == true)
    }

    @Test("A rejected extension rolls the deadline back")
    func extendFails() async throws {
        let deadline = Date().addingTimeInterval(2 * 3600).rounded()
        let h = harness(try onWithDeadline(deadline), extendFails: true)
        h.detail.start()
        await until { h.detail.canAddHour }
        h.detail.addHour()
        await until { h.detail.actions.toast != nil }
        #expect(h.detail.actions.toast?.text == "Cannot extend workspace beyond max deadline.")
        #expect(h.detail.deadline == deadline)
    }

    @Test("Moving the stop time drops the old reason")
    func movingTheStopTimeDropsTheOldReason() async throws {
        let deadline = Date().addingTimeInterval(2 * 3600).rounded()
        var workspace = try onWithDeadline(deadline)
        let object: [String: Any] = [
            "reason": "user_changed",
            "changed_at": Timestamp(date: deadline).rawValue,
            "changed_by": ["username": "ada"],
            "sources": [],
        ]
        workspace.latestBuild.deadlineChange = try decodeJSON(WorkspaceDeadlineChange.self, object)
        let h = harness(workspace)
        h.detail.start()
        await until { h.detail.canAddHour }
        h.detail.addHour()
        #expect(h.detail.workspace?.latestBuild.deadlineChange == nil)
    }

    @Test("A failed move brings the old reason back")
    func aFailedMoveBringsTheReasonBack() async throws {
        let deadline = Date().addingTimeInterval(2 * 3600).rounded()
        var workspace = try onWithDeadline(deadline)
        let object: [String: Any] = [
            "reason": "user_changed",
            "changed_at": Timestamp(date: deadline).rawValue,
            "changed_by": ["username": "ada"],
            "sources": [],
        ]
        let change = try decodeJSON(WorkspaceDeadlineChange.self, object)
        workspace.latestBuild.deadlineChange = change
        let h = harness(workspace, extendFails: true)
        h.detail.start()
        await until { h.detail.canAddHour }
        h.detail.addHour()
        #expect(h.detail.workspace?.latestBuild.deadlineChange == nil)
        await until { h.detail.actions.toast != nil }
        #expect(h.detail.workspace?.latestBuild.deadlineChange == change)
        #expect(h.detail.deadline == deadline)
    }

    @Test("Without updateWorkspace there is no +1 or -1 hour")
    func noPermission() async throws {
        let h = harness(try onWithDeadline(Date().addingTimeInterval(7200)), permissions: ["updateWorkspace": false])
        h.detail.start()
        await until { h.detail.permissions != nil }
        #expect(!h.detail.canAddHour)
        #expect(!h.detail.canSubtractHour)
    }

    @Test func aSavedScheduleShowsAndAsksAboutARestart() async throws {
        let workspace = try Fixture.workspace()
        let stopped = build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .stop, job: .succeeded)
        let h = harness(workspace, configure: { service, log in
            service.stop = { id in
                log.append("stop \(id)")
                return stopped
            }
            service.build = { _, _, _ in stopped }
        })
        h.detail.start()
        await until { h.detail.workspace != nil }
        h.detail.showSchedule()
        let schedule = try #require(h.detail.schedule)
        await schedule.load()
        schedule.autostop = AutostopForm(isOn: true, hours: "2")
        let saved = await schedule.save()
        h.detail.scheduleSaved(try #require(saved))
        #expect(h.detail.workspace?.ttlMs == 7_200_000)
        #expect(h.detail.schedule == nil)
        #expect(!h.detail.asksScheduleRestart)
        h.detail.scheduleClosed()
        #expect(h.detail.asksScheduleRestart)
        h.detail.restartForSchedule()
        await until { h.log.calls.contains("stop \(workspace.id)") && h.detail.actions.sequences.isEmpty }
        #expect(h.detail.actions.confirmation == nil)
    }

    @Test func anAutostartChangeAsksNothing() async throws {
        let workspace = try Fixture.workspace { $0.autostartSchedule = "CRON_TZ=UTC 30 9 * * 1-5" }
        let h = harness(workspace)
        h.detail.start()
        await until { h.detail.workspace != nil }
        h.detail.showSchedule()
        let schedule = try #require(h.detail.schedule)
        await schedule.load()
        schedule.autostart.time = ClockTime(hour: 10, minute: 0)
        let saved = await schedule.save()
        h.detail.scheduleSaved(try #require(saved))
        h.detail.scheduleClosed()
        #expect(!h.detail.asksScheduleRestart)
    }

    @Test func aStoppedWorkspaceIsNotAsked() async throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.transition = .stop
            $0.latestBuild.status = .stopped
            $0.latestBuild.job.status = .succeeded
        }
        let h = harness(workspace)
        h.detail.start()
        await until { h.detail.workspace != nil }
        h.detail.showSchedule()
        let schedule = try #require(h.detail.schedule)
        await schedule.load()
        schedule.autostop = AutostopForm(isOn: true, hours: "2")
        let saved = await schedule.save()
        h.detail.scheduleSaved(try #require(saved))
        h.detail.scheduleClosed()
        #expect(!h.detail.asksScheduleRestart)
    }

    @Test("The port rows and the Ports row need a wildcard host, the agent's port forwarding app and a connection")
    func portsEntryNeedsWildcardAndHelper() async throws {
        let workspace = try Fixture.workspace()
        let agent = try #require(workspace.latestBuild.agents.first)
        let h = harness(workspace, wildcard: "*.apps.example.com")
        h.detail.start()
        await until { h.detail.region != nil && h.detail.workspace != nil }
        #expect(h.detail.showsPorts(agent))
        var withoutHelper = agent
        withoutHelper.displayApps.removeAll { $0 == .portForwardingHelper }
        #expect(!h.detail.showsPorts(withoutHelper))
        var disconnected = agent
        disconnected.status = .disconnected
        #expect(!h.detail.showsPorts(disconnected))

        let noWildcard = harness(workspace)
        noWildcard.detail.start()
        await until { noWildcard.detail.region != nil && noWildcard.detail.workspace != nil }
        #expect(!noWildcard.detail.showsPorts(agent))
        noWildcard.detail.showPorts(agent)
        #expect(noWildcard.detail.portsSheet == nil)
    }

    @Test("App and port links go through the chosen region")
    func appAndPortLinksFollowRegion() async throws {
        let workspace = try Fixture.workspace()
        let agent = try #require(workspace.latestBuild.agents.first)
        let h = harness(workspace, wildcard: "*.apps.example.com", savedRegion: ProxyChoice(id: "r-2", auto: false)) { service, _ in
            service.regions = {
                try decodeJSON(RegionsResponse.self, ["regions": [
                    ["id": "r-1", "name": "primary", "display_name": "Default", "icon_url": "", "healthy": true,
                     "path_app_url": "https://coder.example.com", "wildcard_hostname": "*.apps.example.com"],
                    ["id": "r-2", "name": "sydney", "display_name": "Sydney", "icon_url": "", "healthy": true,
                     "path_app_url": "https://sydney.example.com", "wildcard_hostname": "*.syd.example.com"],
                ]])
            }
        }
        h.detail.start()
        await until { h.detail.region != nil && h.detail.workspace != nil }
        #expect(h.detail.region?.id == "r-2")
        #expect(h.detail.portURL(3000, agent: agent)?.host() == "3000--main--maintainer--jordan.syd.example.com")
    }

    @Test("The Ports row opens the agent's sheet with the ports already polled and the listening protocol")
    func portsSheetOpensForConnectedAgent() async throws {
        let workspace = try Fixture.workspace()
        let agent = try #require(workspace.latestBuild.agents.first)
        let h = harness(workspace, wildcard: "*.apps.example.com")
        h.detail.start()
        await until { h.detail.region != nil && h.detail.ports[agent.id] != nil }
        h.detail.portPreferences.set(.https, workspaceID: workspace.id)
        #expect(h.detail.portURL(3000, agent: agent)?.absoluteString == "https://3000s--main--maintainer--jordan.apps.example.com/")
        h.detail.showPorts(agent)
        let sheet = try #require(h.detail.portsSheet)
        #expect(sheet.agent.id == agent.id)
        #expect(sheet.hasLoadedListeningPorts)
        #expect(sheet.listeningPorts.map(\.port) == [3000])
        #expect(sheet.listeningProtocol == .https)
    }
}

@MainActor
@Suite("Build log")
struct BuildLogModelTests {
    nonisolated static func line(_ id: Int64, _ stage: String = "Planning") -> String {
        "{\"id\":\(id),\"created_at\":\"2026-11-20T10:00:0\(id % 10)Z\",\"log_source\":\"provisioner\",\"log_level\":\"info\",\"stage\":\"\(stage)\",\"output\":\"line \(id)\"}"
    }

    nonisolated static func decoded(_ id: Int64, _ stage: String = "Planning") throws -> ProvisionerJobLog {
        try WireJSON.decoder.decode(ProvisionerJobLog.self, from: Data(line(id, stage).utf8))
    }

    struct Streaming {
        let log: BuildLogModel
        let socket: AsyncStream<RealtimeEvent>.Continuation
        /// The `after` the socket asks for when it reconnects.
        let after: @Sendable () async -> Int64?
        let calls: CallLog
    }

    func streaming(
        finalRead: [ProvisionerJobLog] = [],
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async -> Streaming {
        let stream = AsyncStream<RealtimeEvent>.makeStream()
        let calls = CallLog()
        let afterBox = AfterBox()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in throw URLError(.badURL) })
        service.watchBuildLogs = { _, after in
            afterBox.set(after)
            Task { calls.append("after \(await after() ?? 0)") }
            return stream.stream
        }
        service.buildLogs = { _ in finalRead }
        let log = BuildLogModel(service: service, sleep: sleep)
        log.show(buildID: "b1", jobFinished: false)
        await until { calls.calls == ["after -1"] }
        return Streaming(log: log, socket: stream.continuation, after: afterBox.get()!, calls: calls)
    }

    func send(_ ids: [Int64], to socket: AsyncStream<RealtimeEvent>.Continuation) {
        for id in ids { socket.yield(.frame(.text(Self.line(id)))) }
    }

    @Test("A running job streams from after=-1 and the final read fills what the stream missed")
    func stream() async throws {
        let s = await streaming(finalRead: [try Self.decoded(1), try Self.decoded(3, "Applying")])
        send([1, 2, 2], to: s.socket)
        await until { s.log.logs.count == 2 }
        s.log.show(buildID: "b1", jobFinished: true)
        await until { s.log.logs.count == 3 }
        #expect(s.log.logs.map(\.id) == [1, 2, 3])
        #expect(s.log.stages(jobStatus: .succeeded).map(\.name) == ["Planning", "Applying"])
    }

    @Test("Lines that arrive before a flush are applied at once, in order")
    func onePerFlush() async throws {
        let gate = FlushGate()
        let s = await streaming(sleep: gate.sleep)
        let changes = ChangeCounter { _ = s.log.logs }
        send(Array(1...50), to: s.socket)
        // The socket's events arrive in order, so once `.open` is handled
        // every line before it waits for the flush.
        s.socket.yield(.open)
        await until { !s.log.isLoading && gate.calls > 0 }
        #expect(gate.calls == 1)
        #expect(s.log.logs.isEmpty)
        gate.open()
        await until { s.log.logs.count == 50 }
        #expect(changes.count == 1)
        #expect(s.log.logs.map(\.id) == Array(1...50))

        send([51, 52], to: s.socket)
        await until { gate.calls == 2 }
        gate.open()
        await until { s.log.logs.count == 52 }
        #expect(changes.count == 2)
    }

    @Test("A reconnect resumes after the last line and its replay adds no repeats")
    func reconnect() async throws {
        let s = await streaming()
        send([1, 2, 3], to: s.socket)
        await until { s.log.logs.count == 3 }
        #expect(await s.after() == 3)
        s.socket.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: Date())))
        s.socket.yield(.open)
        send([2, 3, 4, 5], to: s.socket)
        await until { s.log.logs.count == 5 }
        #expect(s.log.logs.map(\.id) == [1, 2, 3, 4, 5])
    }

    @Test("Lines out of order or overlapping the log land in id order")
    func overlap() async throws {
        let s = await streaming()
        send([4, 2], to: s.socket)
        await until { s.log.logs.count == 2 }
        send([3, 1, 4, 6, 5], to: s.socket)
        await until { s.log.logs.count == 6 }
        #expect(s.log.logs.map(\.id) == [1, 2, 3, 4, 5, 6])
        #expect(s.log.chunks.flatMap(\.lines) == s.log.logs)
    }

    @Test("Stage rows match the web's grouping for any order the lines arrive in")
    func stagesProperty() async throws {
        var random = SeededRandom(seed: 100)
        let names = ["Setting up", "Planning", "Applying", "Starting"]
        for _ in 0..<25 {
            var all: [ProvisionerJobLog] = []
            var time = Date(timeIntervalSince1970: 1_800_000_000)
            for id in 1...Int64.random(in: 1...60, using: &random) {
                time.addTimeInterval(Double.random(in: 0...2.5, using: &random))
                let object: [String: Any] = [
                    "id": id, "created_at": Timestamp(date: time).rawValue, "log_source": "provisioner", "log_level": "info",
                    "stage": names[Int.random(in: 0..<names.count, using: &random)], "output": "line \(id)",
                ]
                all.append(try decodeJSON(ProvisionerJobLog.self, object))
            }
            let s = await streaming()
            var sent: Set<Int64> = []
            while sent.count < all.count {
                // Mostly the next lines in order, sometimes a replay or a shuffle.
                let batch: [ProvisionerJobLog] = switch Int.random(in: 0..<4, using: &random) {
                case 0: Array(all.shuffled(using: &random).prefix(Int.random(in: 1...5, using: &random)))
                default: Array(all.drop { sent.contains($0.id) }.prefix(Int.random(in: 1...8, using: &random)))
                }
                for line in batch { s.socket.yield(.frame(.binary(try WireJSON.encoder.encode(line)))) }
                sent.formUnion(batch.map(\.id))
                await until { s.log.logs.count == sent.count }
            }
            #expect(s.log.logs == all)
            for status in [ProvisionerJobStatus.running, .succeeded, .failed, .canceling] {
                let expected = BuildLogStage.stages(all, jobStatus: status)
                let shown = s.log.stages(jobStatus: status)
                #expect(shown.map(\.name) == expected.map(\.name))
                #expect(shown.map(\.state) == expected.map(\.state))
                #expect(shown.map { BuildStageRow.tint($0.state) } == expected.map { BuildStageRow.tint($0.state) })
                #expect(shown.map(\.durationText) == expected.map { $0.durationSeconds.map { "\($0)s" } })
            }
            s.log.stop()
        }
    }
}

/// Counts every change to what `read` reads, re-registering as each fires.
@MainActor
final class ChangeCounter {
    private(set) var count = 0
    private let read: @MainActor () -> Void

    init(_ read: @escaping @MainActor () -> Void) {
        self.read = read
        track()
    }

    private func track() {
        withObservationTracking(read) { [weak self] in
            MainActor.assumeIsolated {
                self?.count += 1
                self?.track()
            }
        }
    }
}

/// A flush wait that ends only when the test opens it.
final class FlushGate: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var count = 0

    var calls: Int { lock.withLock { count } }

    func sleep(_: Duration) async {
        await withCheckedContinuation { continuation in
            lock.withLock {
                count += 1
                waiters.append(continuation)
            }
        }
    }

    func open() {
        let opened = lock.withLock {
            defer { waiters = [] }
            return waiters
        }
        for waiter in opened { waiter.resume() }
    }
}

final class AfterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (@Sendable () async -> Int64?)?

    func get() -> (@Sendable () async -> Int64?)? { lock.withLock { value } }
    func set(_ newValue: @escaping @Sendable () async -> Int64?) { lock.withLock { value = newValue } }
}

/// SplitMix64, so the property test replays the same cases.
/// A clock the test moves by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ start: Date) { value = start }

    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value.addTimeInterval(seconds) } }
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension Date {
    func rounded() -> Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded()) }
}
