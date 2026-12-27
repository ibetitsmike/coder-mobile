import CoderAPI
import CoderModels
import CoderRealtime
import DesignKit
import Foundation
import Observation
import PortsFeature
import QueryCache

/// One workspace, kept live the web's way (docs/08 section 4, docs/10
/// screens 22 and 23): the workspace query fed by the watch socket, the
/// template and permissions, agent metadata, listening ports and the build log.
@MainActor
@Observable
public final class WorkspaceDetailModel {
    public let ownerName: String
    public let workspaceName: String
    public let actions: WorkspaceActionsModel
    public let buildLog: BuildLogModel
    /// The latest build's timeline, under the agents.
    public let timings: BuildTimingsModel

    public private(set) var metadata: [String: [AgentMetadataItem]] = [:]
    public private(set) var ports: [String: [WorkspaceAgentListeningPort]] = [:]
    public var regions: [Region] { actions.proxies.regions }
    /// The agent whose startup logs are open, pushed on a phone and in a
    /// sheet on a wide screen (DECISIONS P21).
    public var startupLogs: AgentLogsModel?
    /// The open "Workspace sharing" sheet.
    public var sharing: WorkspaceSharingModel?
    /// The open schedule form.
    public var schedule: WorkspaceScheduleModel?
    public var asksScheduleRestart = false
    private var scheduleNeedsRestart = false
    /// The open Ports sheet of one agent (DECISIONS P24).
    public var portsSheet: PortsModel?
    /// The open build history, pushed on a phone and in a sheet on a wide
    /// screen like the startup logs.
    public var buildHistory: BuildHistoryModel?
    /// The open read-only parameters, presented like the build history.
    public var parameters: WorkspaceParametersModel?
    /// A queued build's notice shows once the build waited
    /// `WorkspaceNotices.pendingDelay` (DECISIONS P26).
    public private(set) var showsPendingNotice = false
    public let portPreferences: PortProtocolPreference

    @ObservationIgnored let service: WorkspacesService
    @ObservationIgnored private let canUseAgents: Bool
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var agentTasks: [String: [Task<Void, Never>]] = [:]
    @ObservationIgnored private var dependentsLoaded = false
    /// The shared `chatsByWorkspace` lookup the list also reads, so archive
    /// and delete reach this screen too.
    private var chatLookupKey: QueryKey?
    @ObservationIgnored private var observedChatID: String?
    @ObservationIgnored private var extendTask: Task<Void, Never>?
    @ObservationIgnored private var deadlineBeforeExtend: Timestamp??
    @ObservationIgnored private var changeBeforeExtend: WorkspaceDeadlineChange?
    @ObservationIgnored private var sharingSettingsKey: QueryKey?
    /// The latest version and `resolve-autostart`, observed only while a
    /// notice needs them.
    @ObservationIgnored private var noticeKeys: Set<QueryKey> = []
    @ObservationIgnored private var pendingNoticeTask: Task<Void, Never>?

    public init(
        ownerName: String,
        workspaceName: String,
        actions: WorkspaceActionsModel,
        service: WorkspacesService,
        canUseAgents: Bool,
        portPreferences: PortProtocolPreference = .shared,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.ownerName = ownerName
        self.portPreferences = portPreferences
        self.workspaceName = workspaceName
        self.actions = actions
        self.service = service
        self.canUseAgents = canUseAgents
        self.sleep = sleep
        self.now = now
        buildLog = BuildLogModel(service: service)
        timings = BuildTimingsModel(service: service, sleep: sleep)
    }

    isolated deinit {
        tasks.forEach { $0.cancel() }
        agentTasks.values.flatMap { $0 }.forEach { $0.cancel() }
        extendTask?.cancel()
        pendingNoticeTask?.cancel()
        buildLog.stop()
        timings.stop()
    }

    public var cache: QueryCache { actions.cache }
    public var key: QueryKey { .workspaceByOwnerAndName(owner: ownerName, name: workspaceName) }
    public var workspace: Workspace? { cache.data(key, as: Workspace.self) }
    public var state: QueryState { cache.state(key) }
    public var isOffline: Bool { actions.isOffline }
    /// When the server last confirmed what is on screen.
    public var shownConfirmedAt: Date? { state.dataUpdatedAt }

    /// Shows the list's row while the server cannot be reached and the page has nothing.
    public func showListed() {
        guard isOffline, workspace == nil, let row = actions.listed(ownerName, workspaceName) else { return }
        cache.setData(key, as: Workspace.self, updatedAt: row.confirmedAt) { _ in row.workspace }
    }

    /// The chat bound to this workspace, from the shared lookup.
    public var chat: Chat? {
        linkedChatID.flatMap { cache.data(.chatEntity(chatID: $0), as: Chat.self) }
    }

    private var linkedChatID: String? {
        guard let chatLookupKey, let workspace else { return nil }
        return cache.data(chatLookupKey, as: [String: String].self)?[workspace.id]
    }

    public var template: Template? {
        workspace.flatMap { cache.data(.template(templateID: $0.templateID), as: Template.self) }
    }

    public var permissions: AuthorizationResponse? {
        workspace.flatMap { cache.data(.workspacePermissions(workspaceID: $0.id), as: AuthorizationResponse.self) }
    }

    /// The schedule controls need `updateWorkspace` (docs/08 section 5.2).
    public var canUpdateSchedule: Bool {
        permissions?[AuthorizationRequest.WorkspacePermission.updateWorkspace] == true
    }

    /// `ShareButton` shows for `shareWorkspace`. A reader without it gets a
    /// read-only "View access" only when the organization's sharing setting
    /// loaded and allows sharing, so a deployment without the enterprise
    /// route or with sharing off shows no entry (DECISIONS P23).
    public var sharingAccess: WorkspaceSharingAccess? {
        guard let workspace, let permissions else { return nil }
        if permissions[AuthorizationRequest.WorkspacePermission.shareWorkspace] == true { return .manage }
        guard permissions[AuthorizationRequest.WorkspacePermission.readWorkspace] == true,
              let settings = cache.data(.workspaceSharingSettings(organizationID: workspace.organizationID), as: WorkspaceSharingSettings.self),
              !settings.sharingDisabled else { return nil }
        return .view
    }

    public func showSharing() {
        guard let workspace, let access = sharingAccess else { return }
        sharing = WorkspaceSharingModel(workspace: workspace, access: access, service: service, cache: cache)
    }

    /// The region the app and port links go through (`useAppLink.ts:40-70`).
    public var region: Region? {
        actions.proxies.region
    }

    // MARK: Ports

    public func portHost(_ agent: WorkspaceAgent) -> PortForwardHost? {
        workspace.flatMap { PortForwardHost(agent: agent, workspace: $0, deployment: actions.deploymentURL, region: region) }
    }

    /// The web's `canShowPortForwarding` gates the inline port rows and the
    /// Ports row alike (DECISIONS P24).
    public func showsPorts(_ agent: WorkspaceAgent) -> Bool {
        agent.status == .connected && PortsModel.isAvailable(agent: agent, host: portHost(agent))
    }

    /// A listening port's URL with the workspace's listening protocol.
    public func portURL(_ port: Int, agent: WorkspaceAgent) -> URL? {
        guard let workspace else { return nil }
        return portHost(agent)?.url(port: port, https: portPreferences.value(workspaceID: workspace.id) == .https)
    }

    public func showPorts(_ agent: WorkspaceAgent) {
        guard let workspace, showsPorts(agent), let host = portHost(agent) else { return }
        portsSheet = PortsModel(
            workspace: workspace,
            agent: agent,
            host: host,
            listeningPorts: ports[agent.id],
            service: service.ports,
            cache: cache,
            preferences: portPreferences,
            sleep: sleep
        )
    }

    // MARK: Debug with Coder Agents

    /// `WorkspaceBuildFailedAlert` shows whenever the latest build's job has
    /// an error, whatever the status (`Workspace.tsx:191-193`).
    public var buildError: String? {
        guard let error = workspace?.latestBuild.job.error, !error.isEmpty else { return nil }
        return error
    }

    /// `handleDebugClick` (`WorkspaceBuildFailedAlert.tsx:25-27`): a fresh
    /// click ID per tap, never awaited, and a failure is not shown.
    public func reportDebugClick(_ build: WorkspaceBuild) {
        let service = service
        let buildID = build.id
        let clickID = UUID().uuidString.lowercased()
        Task { try? await service.reportBuildDebugClick(buildID, clickID) }
    }

    /// `canDebugWithAgents` (`WorkspaceBuildFailedAlert.tsx:22-23`).
    public static func canDebugBuilds(experiments: [Experiment], canCreateChat: Bool?) -> Bool {
        canCreateChat == true && experiments.contains(.enableAIWorkspaceDebug)
    }

    // MARK: Lifecycle

    public func start() {
        guard tasks.isEmpty else { return }
        let fetch = service.workspace
        let owner = ownerName
        let name = workspaceName
        cache.observe(QueryDefinition(key: key) {
            try await fetch(owner, name)
        })
        showListed()
        tasks.append(Task { [weak self] in
            await waitUntil { [weak self] in self.map { $0.workspace != nil } ?? true }
            guard let self, !Task.isCancelled, let workspace = self.workspace else { return }
            self.loadDependents(workspace)
        })
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        agentTasks.values.flatMap { $0 }.forEach { $0.cancel() }
        agentTasks = [:]
        buildLog.stop()
        timings.stop()
        buildHistory?.openBuild?.stop()
        buildHistory?.stop()
        cache.release(key)
        if let workspace {
            cache.release(.template(templateID: workspace.templateID))
            cache.release(.workspacePermissions(workspaceID: workspace.id))
        }
        if let sharingSettingsKey { cache.release(sharingSettingsKey) }
        sharingSettingsKey = nil
        if dependentsLoaded { cache.release(.entitlements) }
        noticeKeys.forEach(cache.release)
        noticeKeys = []
        pendingNoticeTask?.cancel()
        pendingNoticeTask = nil
        observeChat(nil)
        if let chatLookupKey { cache.release(chatLookupKey) }
        chatLookupKey = nil
        dependentsLoaded = false
    }

    public func refresh() async {
        await cache.refetch(key)
        changed()
    }

    public func retry() {
        cache.invalidate(.key(key))
    }

    /// Template, permissions, regions, the watch socket and the chat lookup
    /// (`WorkspacePage.tsx:36-43`), once the workspace is known.
    private func loadDependents(_ workspace: Workspace) {
        guard !dependentsLoaded else { return }
        dependentsLoaded = true
        let service = service
        cache.observe(QueryDefinition(key: .template(templateID: workspace.templateID)) {
            try await service.template(workspace.templateID)
        })
        // `staleTime: Infinity` (`queries/workspaces.ts:586`).
        cache.observe(QueryDefinition(
            key: .workspacePermissions(workspaceID: workspace.id),
            options: QueryOptions(staleTime: .seconds(Int64.max / 2))
        ) {
            try await service.permissions(workspace)
        })
        // The dormant notice needs `advanced_template_scheduling`.
        cache.observe(QueryDefinition(key: .entitlements) { try await service.ports.entitlements() })
        tasks.append(Task { [proxies = actions.proxies] in await proxies.load() })
        tasks.append(Task { [weak self] in await self?.watch(workspace.id) })
        tasks.append(Task { [weak self] in
            await waitUntil { [weak self] in self.map { $0.permissions != nil } ?? true }
            guard let self, !Task.isCancelled else { return }
            self.observeSharingSettingsForReader(workspace)
        })
        if canUseAgents {
            let key = QueryKey.chatsByWorkspace(workspaceIDs: [workspace.id])
            chatLookupKey = key
            cache.observe(QueryDefinition(key: key) { try await service.chatsByWorkspace([workspace.id]) })
            tasks.append(Task { [weak self] in
                for await chatID in Observations({ [weak self] in self?.linkedChatID }) {
                    guard !Task.isCancelled else { break }
                    self?.observeChat(chatID)
                }
            })
        }
        changed()
    }

    /// Only a reader who cannot share needs the setting before the sheet
    /// opens; the sheet loads it for a sharer.
    private func observeSharingSettingsForReader(_ workspace: Workspace) {
        guard let permissions, sharingSettingsKey == nil,
              permissions[AuthorizationRequest.WorkspacePermission.shareWorkspace] != true,
              permissions[AuthorizationRequest.WorkspacePermission.readWorkspace] == true else { return }
        let key = QueryKey.workspaceSharingSettings(organizationID: workspace.organizationID)
        sharingSettingsKey = key
        let service = service
        let organizationID = workspace.organizationID
        cache.observe(QueryDefinition(key: key) { try await service.sharingSettings(organizationID) })
    }

    private func observeChat(_ chatID: String?) {
        guard chatID != observedChatID else { return }
        if let observedChatID { cache.release(.chatEntity(chatID: observedChatID)) }
        observedChatID = chatID
        guard let chatID else { return }
        let fetch = service.chat
        cache.observe(QueryDefinition(key: .chatEntity(chatID: chatID)) { try await fetch(chatID) })
    }

    // MARK: Watch (docs/08 section 4.2)

    private func watch(_ workspaceID: String) async {
        for await event in service.watchWorkspace(workspaceID) {
            switch event {
            case .open:
                // Covers events missed while disconnected.
                Task { await self.refresh() }
            case .frame(let frame):
                do {
                    let message = try WireJSON.decoder.decode(WatchMessage.self, from: frame.data)
                    if message.type == "data", let next = message.data { apply(next) }
                } catch {
                    actions.show(
                        .error,
                        L10n.format("watch.parseError", workspaceName),
                        description: L10n.string("watch.parseError.detail")
                    )
                }
            case .disconnected, .unauthorized, .closed:
                break
            }
        }
    }

    /// `WorkspacePage.tsx:55-69`: replace the cached workspace and refetch
    /// the builds when the latest build changed.
    private func apply(_ next: Workspace) {
        let previous = workspace
        cache.setWorkspace(next)
        if previous?.latestBuild.id != next.latestBuild.id || previous?.latestBuild.status != next.latestBuild.status {
            cache.invalidate(.workspaceBuilds(workspaceID: next.id))
            cache.invalidateWorkspaceListQueries()
        }
        changed()
    }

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

    // MARK: Following the workspace

    /// Re-syncs everything that depends on the workspace's current state.
    private func changed() {
        guard let workspace else { return }
        syncAgents(workspace)
        syncBuildLog(workspace)
        timings.follow(workspace.latestBuild, isLatest: true)
        syncNoticeQueries(workspace)
        syncPendingNotice(workspace)
    }

    // MARK: Notices (DECISIONS P26)

    /// The web's workspace notifications, warnings first.
    public var notices: [WorkspaceNotice] {
        guard let workspace else { return [] }
        return WorkspaceNotices.notices(
            workspace: workspace,
            template: template,
            latestVersion: workspace.outdated
                ? cache.data(.templateVersion(versionID: workspace.templateActiveVersionID), as: TemplateVersion.self) : nil,
            resolveAutostart: cache.data(.workspaceResolveAutostart(workspaceID: workspace.id), as: ResolveAutostartResponse.self),
            canUpdateWorkspace: canUpdateSchedule,
            advancedScheduling: cache.data(.entitlements, as: Entitlements.self)?
                .features[FeatureName.advancedTemplateScheduling.rawValue]?.enabled == true,
            showsPending: showsPendingNotice,
            now: now()
        )
    }

    /// A notice's button: the page's own update, restart and activate, or
    /// the agent's troubleshooting page.
    public func runNoticeAction(_ action: WorkspaceNotice.Action, openURL: (URL) -> Void) {
        guard let workspace else { return }
        if let command = action.command {
            actions.perform(command, on: workspace, surface: .detail)
        } else if case .troubleshooting(let url) = action {
            openURL(url)
        }
    }

    /// `WorkspaceReadyPage.tsx:128-131` reads the active version only while
    /// the workspace is outdated; `resolve-autostart` only matters when an
    /// update is required for autostart.
    private func syncNoticeQueries(_ workspace: Workspace) {
        guard dependentsLoaded else { return }
        var wanted: Set<QueryKey> = []
        if workspace.outdated { wanted.insert(.templateVersion(versionID: workspace.templateActiveVersionID)) }
        if WorkspaceNotices.needsResolveAutostart(workspace) { wanted.insert(.workspaceResolveAutostart(workspaceID: workspace.id)) }
        noticeKeys.subtracting(wanted).forEach(cache.release)
        let service = service
        for key in wanted.subtracting(noticeKeys) {
            switch key {
            case .templateVersion(let versionID):
                cache.observe(QueryDefinition(key: key) { try await service.templateVersion(versionID) })
            case .workspaceResolveAutostart(let workspaceID):
                cache.observe(QueryDefinition(key: key) { try await service.resolveAutostart(workspaceID) })
            default:
                break
            }
        }
        noticeKeys = wanted
    }

    /// Shows the pending notice once the queued build is old enough, and
    /// checks again then when no workspace event arrives before.
    private func syncPendingNotice(_ workspace: Workspace) {
        pendingNoticeTask?.cancel()
        pendingNoticeTask = nil
        guard let remaining = WorkspaceNotices.pendingRemaining(workspace, now: now()) else {
            showsPendingNotice = false
            return
        }
        showsPendingNotice = remaining <= 0
        guard remaining > 0 else { return }
        let sleep = sleep
        pendingNoticeTask = Task { [weak self] in
            do { try await sleep(.milliseconds(Int((remaining * 1000).rounded(.up)))) } catch { return }
            guard let self, !Task.isCancelled, let workspace = self.workspace else { return }
            self.syncPendingNotice(workspace)
        }
    }

    /// One metadata socket per agent, and the listening ports polled every
    /// 5 seconds while the agent is connected (docs/08 sections 4.6 and 4.8).
    private func syncAgents(_ workspace: Workspace) {
        let agents = workspaceAgents(workspace)
        let connected = Set(agents.filter { $0.status == .connected }.map(\.id))
        for (id, running) in agentTasks where !connected.contains(id) {
            running.forEach { $0.cancel() }
            agentTasks[id] = nil
            ports[id] = nil
        }
        for agent in agents where connected.contains(agent.id) && agentTasks[agent.id] == nil {
            agentTasks[agent.id] = [
                Task { [weak self] in await self?.watchMetadata(agent.id) },
                Task { [weak self] in await self?.pollPorts(agent.id) },
            ]
        }
    }

    private func watchMetadata(_ agentID: String) async {
        for await event in service.watchAgentMetadata(agentID) {
            guard case .frame(let frame) = event,
                  let message = try? WireJSON.decoder.decode(MetadataMessage.self, from: frame.data),
                  message.type == "data", let items = message.data else { continue }
            metadata[agentID] = items.map(AgentMetadataItem.init)
        }
    }

    private struct MetadataMessage: Decodable {
        var type: String
        var data: [WorkspaceAgentMetadata]?

        enum CodingKeys: CodingKey { case type, data }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(String.self, forKey: .type)
            data = type == "data" ? try container.decodeIfPresent([WorkspaceAgentMetadata].self, forKey: .data) : nil
        }
    }

    private func pollPorts(_ agentID: String) async {
        while !Task.isCancelled {
            if let response = try? await service.listeningPorts(agentID) {
                ports[agentID] = response.ports
            }
            do { try await sleep(.seconds(5)) } catch { return }
        }
    }

    /// The log streams while the status is not `running` and restarts when
    /// the latest build changes (`WorkspaceReadyPage.tsx:51-56`).
    private func syncBuildLog(_ workspace: Workspace) {
        let build = workspace.latestBuild
        guard build.status != .running || buildLog.buildID != nil else { return }
        buildLog.show(buildID: build.id, jobFinished: build.job.completedAt != nil)
    }

    /// The parameters form, on the latest build's version unless a dialog
    /// asked for another one (`?templateVersionId=`).
    public func showParameters(versionID: String? = nil) {
        guard let workspace else { return }
        parameters = WorkspaceParametersModel(
            workspace: workspace,
            service: service,
            dashboardURL: actions.dashboardURL(workspace, path: "/settings/parameters"),
            actions: actions,
            permissions: { [weak self] in self?.permissions },
            requestedVersionID: versionID
        )
    }

    /// Opens the form a dialog asked for, once this workspace has loaded.
    public func takeParametersRequest() {
        guard let request = actions.parametersRequest, let workspace,
              request.ownerName == workspace.ownerName, request.workspaceName == workspace.name else { return }
        actions.parametersRequest = nil
        showParameters(versionID: request.templateVersionID)
    }

    public func showBuildHistory() {
        guard let workspace else { return }
        buildHistory = BuildHistoryModel(workspaceID: workspace.id, workspaceKey: key, cache: cache, service: service, sleep: sleep)
    }

    public func showStartupLogs(agentID: String) {
        startupLogs = AgentLogsModel(agentID: agentID, service: service)
    }

    /// The open startup logs' agent as the workspace has it now.
    public func agent(_ agentID: String) -> WorkspaceAgent? {
        workspace.flatMap { workspaceAgents($0).first { $0.id == agentID } }
    }

    /// Opening the build log of a running workspace reads it once.
    public func showBuildLog() {
        guard let build = workspace?.latestBuild else { return }
        buildLog.show(buildID: build.id, jobFinished: build.job.completedAt != nil)
    }

    // MARK: Schedule (docs/08 section 5.2)

    public func showSchedule() {
        guard let workspace else { return }
        let cache = cache, key = key
        schedule = WorkspaceScheduleModel(workspace: workspace, service: service, update: { change in
            cache.setData(key, as: Workspace.self) { current in
                guard var current else { return nil }
                change(&current)
                return current
            }
        })
    }

    public func scheduleSaved(_ saved: WorkspaceScheduleModel.Saved) {
        scheduleNeedsRestart = saved.needsRestart && workspace?.latestBuild.status == .running
        actions.show(.success, L10n.format("schedule.saved", workspaceName))
        schedule = nil
    }

    public func scheduleClosed() {
        asksScheduleRestart = scheduleNeedsRestart
        scheduleNeedsRestart = false
    }

    public func restartForSchedule() {
        guard let workspace else { return }
        actions.restartNow(workspace)
    }

    public var deadline: Date? { workspace.flatMap(WorkspaceSchedule.deadline) }

    public var canAddHour: Bool {
        guard canUpdateSchedule, let workspace, let deadline else { return false }
        return WorkspaceSchedule.canAddHour(deadline: deadline, workspace: workspace)
    }

    public var canSubtractHour: Bool {
        guard canUpdateSchedule, let deadline else { return false }
        return WorkspaceSchedule.canSubtractHour(deadline: deadline, now: now())
    }

    public func addHour() {
        guard canAddHour else { return }
        changeDeadline(by: 3600)
    }

    public func subtractHour() {
        guard canSubtractHour else { return }
        changeDeadline(by: -3600)
    }

    /// The deadline moved by an hour, written optimistically and sent after
    /// a 500 ms debounce (`WorkspaceScheduleControls.tsx:147-176`).
    private func changeDeadline(by interval: TimeInterval) {
        guard let workspace, let deadline else { return }
        if deadlineBeforeExtend == nil {
            deadlineBeforeExtend = .some(workspace.latestBuild.deadline)
            changeBeforeExtend = workspace.latestBuild.deadlineChange
        }
        let next = deadline.addingTimeInterval(interval)
        cache.setData(key, as: Workspace.self) { current in
            guard var current else { return nil }
            current.latestBuild.deadline = Timestamp(date: next)
            current.latestBuild.deadlineChange = nil
            return current
        }
        extendTask?.cancel()
        let service = service
        let id = workspace.id
        let name = workspace.name
        extendTask = Task { [weak self] in
            do { try await self?.sleep(.milliseconds(500)) } catch { return }
            do {
                try await service.extend(id, next)
                guard let self else { return }
                self.deadlineBeforeExtend = nil
                self.changeBeforeExtend = nil
                self.actions.show(.success, L10n.format("schedule.extended", name))
            } catch {
                guard let self else { return }
                if case .some(let original) = self.deadlineBeforeExtend {
                    self.cache.setData(self.key, as: Workspace.self) { current in
                        guard var current else { return nil }
                        current.latestBuild.deadline = original
                        current.latestBuild.deadlineChange = self.changeBeforeExtend
                        return current
                    }
                }
                self.deadlineBeforeExtend = nil
                self.changeBeforeExtend = nil
                self.actions.show(.error, errorMessage(error, fallback: L10n.format("schedule.extendFailed", name)))
            }
        }
    }
}
