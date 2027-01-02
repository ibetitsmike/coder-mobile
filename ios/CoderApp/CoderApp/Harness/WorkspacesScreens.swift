#if DEBUG
import CoderAPI
import CoderModels
import CoderRealtime
import DesignKit
import PortsFeature
import QueryCache
import SwiftUI
import TerminalKit
import WorkspacesFeature

/// Screens 19 to 23 inside the real tab bar, on `WorkspacesHarness` data.
struct HarnessWorkspaces: View {
    enum Variant {
        case list
        case filter
        case actions
        case detail(String)
        /// The detail screen with its full-screen terminal open, the
        /// workspace changed by `edit`.
        case terminal(String, edit: (@Sendable (inout Workspace) -> Void)? = nil)
        /// A stopped workspace's page that taps Start once loaded, behind
        /// template parameters of which some may be ephemeral.
        case start(String, parameters: [PreviewParameter])
        /// The detail screen of a sample workspace changed by `edit`.
        case edited(String, edit: @Sendable (inout Workspace) -> Void)
        /// The list under an applied query.
        case query(String)
        /// A running workspace's page that confirms Restart once loaded; its
        /// stop stays in progress, and the template allows Cancel.
        case restarting(String)
        /// The page of a workspace a template admin may orphan; a delete is
        /// refused with a 400.
        case deleteRefused(String)
    }

    let variant: Variant
    /// Offers "Debug with Coder Agents" on a failed build.
    let debugsBuilds: Bool
    let startupLogs: HarnessStartupLogs?
    let sharing: HarnessSharing?
    let schedule: HarnessSchedule?
    let ports: HarnessPorts?
    let builds: HarnessBuilds?
    let notices: HarnessNotices?
    let batch: HarnessBatch?
    @State private var list: WorkspacesListModel
    @State private var actions: WorkspaceActionsModel
    @State private var batchModel: WorkspaceBatchModel?
    @State private var path: [String]
    private let service: WorkspacesService

    init(variant: Variant, debugsBuilds: Bool = false, terminal: TerminalService = PanelHarness.sampleTerminal, startupLogs: HarnessStartupLogs? = nil, sharing: HarnessSharing? = nil, schedule: HarnessSchedule? = nil, ports: HarnessPorts? = nil, builds: HarnessBuilds? = nil, notices: HarnessNotices? = nil, buildLog: [ProvisionerJobLog]? = nil, proxies: WorkspaceProxyModel? = nil, batch: HarnessBatch? = nil) {
        self.variant = variant
        self.batch = batch
        self.notices = notices
        self.debugsBuilds = debugsBuilds
        self.startupLogs = startupLogs
        self.sharing = sharing
        self.schedule = schedule
        self.ports = ports
        self.builds = builds
        var service = WorkspacesHarness.service(now: .now)
        sharing?.apply(to: &service)
        schedule?.apply(to: &service)
        ports?.apply(to: &service)
        if let startupLogs {
            service.watchAgentLogs = WorkspacesHarness.watchAgentLogs(now: .now, startupLogs.logs)
        }
        if let buildLog {
            service.buildLogs = { _ in buildLog }
            service.watchBuildLogs = { _, _ in
                AsyncStream<RealtimeEvent> { continuation in
                    continuation.yield(.open)
                    continuation.finish()
                }
            }
        }
        if case .start(_, let parameters) = variant {
            service.dynamicParameters = { _, _ in DynamicParametersResponse(id: 1, parameters: parameters) }
            let lookup = service.workspace
            service.start = { id, _ in
                var build = try await lookup("jordan", "gpu-sandbox").latestBuild
                build.buildNumber += 1
                build.transition = .start
                build.status = .starting
                build.createdAt = Timestamp(date: .now)
                build.updatedAt = Timestamp(date: .now)
                build.job.startedAt = Timestamp(date: .now)
                return build
            }
        }
        if let (name, edit) = Self.edit(for: variant) {
            let workspace = service.workspace
            let workspaces = service.workspaces
            let apply: @Sendable (Workspace) -> Workspace = { value in
                var value = value
                if value.name == name { edit(&value) }
                return value
            }
            service.workspace = { owner, name in apply(try await workspace(owner, name)) }
            service.workspaces = { q, limit, offset in
                var page = try await workspaces(q, limit, offset)
                page.workspaces = page.workspaces.map(apply)
                return page
            }
        }
        if case .deleteRefused = variant {
            service.permissions = { _ in ["updateWorkspace": true, "deleteFailedWorkspace": true] }
            service.delete = { _, _ in
                throw APIError.http(status: 400, response: APIErrorResponse(message: "The template version is no longer available."), body: nil)
            }
        }
        if case .restarting(let name) = variant {
            let lookup = service.workspace
            let stopSent = LockedValue(false)
            let stopping: @Sendable (Workspace) -> Workspace = { value in
                var value = value
                guard value.name == name else { return value }
                value.templateAllowUserCancelWorkspaceJobs = true
                guard stopSent.value else { return value }
                value.latestBuild.buildNumber += 1
                value.latestBuild.transition = .stop
                value.latestBuild.status = .stopping
                value.latestBuild.job.status = .running
                value.latestBuild.job.startedAt = Timestamp(date: .now)
                value.latestBuild.createdAt = Timestamp(date: .now)
                value.latestBuild.updatedAt = Timestamp(date: .now)
                return value
            }
            service.workspace = { owner, name in stopping(try await lookup(owner, name)) }
            service.stop = { _ in
                stopSent.withLock { $0 = true }
                return stopping(try await lookup("jordan", name)).latestBuild
            }
            service.build = { owner, name, _ in stopping(try await lookup(owner, name)).latestBuild }
        }
        builds?.apply(to: &service)
        notices?.apply(to: &service)
        batch?.apply(to: &service)
        if Self.ownerSearch != nil {
            service.canViewUsers = { true }
            service.users = { text in
                [("alex", "Alex Rivera"), ("jordan", "Jordan Lee"), ("morgan", "Morgan Chen"), ("ci-runner", "")]
                    .filter { text.isEmpty || $0.0.contains(text.lowercased()) }
                    .map { MinimalUser(id: $0.0, username: $0.0, name: $0.1) }
            }
        }
        let cache = QueryCache()
        let list = WorkspacesListModel(cache: cache, service: service, canUseAgents: true)
        list.setQuery(Self.query(for: variant))
        _list = State(initialValue: list)
        let actions = WorkspaceActionsModel(
            cache: cache,
            service: service,
            deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false,
            currentUserID: AgentsHarness.userID,
            terminalService: terminal,
            fileConnector: FilesHarness.sampleConnector,
            proxies: proxies
        )
        _actions = State(initialValue: actions)
        _batchModel = State(initialValue: batch.map { _ in WorkspaceBatchModel(list: list, actions: actions) })
        switch variant {
        case .detail(let name), .terminal(let name, _), .start(let name, _), .edited(let name, _), .restarting(let name), .deleteRefused(let name):
            _path = State(initialValue: [name])
        default: _path = State(initialValue: [])
        }
        self.service = service
    }

    private static func edit(for variant: Variant) -> (String, @Sendable (inout Workspace) -> Void)? {
        switch variant {
        case .edited(let name, let edit): (name, edit)
        case .terminal(let name, let edit?): (name, edit)
        default: nil
        }
    }

    /// The design's query labels (screens 19 and 20).
    private static func query(for variant: Variant) -> String {
        if case .filter = variant { return "owner:me status:running" }
        if case .query(let query) = variant { return query }
        return "owner:me"
    }

    var body: some View {
        NavigationStack(path: $path) {
            WorkspacesListView(
                model: list,
                actions: actions,
                onOpenWorkspace: { path = [$0.name] },
                onAttachToChat: { _ in },
                onOpenChat: { _ in },
                batch: batchModel
            )
            .toolbarVisibility(batchModel?.isSelecting == true ? .hidden : .automatic, for: .tabBar)
            .navigationDestination(for: String.self) { name in
                HarnessWorkspaceDetail(name: name, actions: actions, service: service, debugsBuilds: debugsBuilds, startupLogs: startupLogs, sharing: sharing, schedule: schedule, ports: ports, builds: builds, notices: notices)
                    .toolbarVisibility(.hidden, for: .tabBar)
            }
        }
        .workspaceActionsPresentations(actions)
        .harnessBottomBar(.workspaces, create: "New workspace", icon: Image(.newWorkspace))
        .sheet(isPresented: .constant(isFilter)) {
            if Self.ownerSearch == "page" {
                NavigationStack { WorkspaceOwnerPicker(model: list) }
            } else {
                WorkspaceFilterSheet(model: list)
            }
        }
        .task {
            if let batch, let batchModel { await batch.run(batchModel) }
            if case .terminal(let name, _) = variant, let workspace = try? await service.workspace("jordan", name) {
                try? await Task.sleep(for: .seconds(0.5))
                actions.openTerminal(workspace)
            }
            if case .start(let name, _) = variant, let workspace = try? await service.workspace("jordan", name) {
                try? await Task.sleep(for: .seconds(1.5))
                actions.perform(.start, on: workspace, surface: .detail)
            }
            if case .restarting(let name) = variant, let workspace = try? await service.workspace("jordan", name) {
                try? await Task.sleep(for: .seconds(1))
                actions.perform(.restart, on: workspace, surface: .detail)
                for _ in 0..<80 where actions.confirmation == nil { try? await Task.sleep(for: .milliseconds(100)) }
                if let confirmation = actions.confirmation { actions.confirm(confirmation) }
            }
            guard case .actions = variant else { return }
            try? await Task.sleep(for: .seconds(1.5))
            // gpu-sandbox, the fourth row after the segment section.
            ContextMenuPresenter.present(at: IndexPath(item: 3, section: 1))
        }
    }

    /// `-CoderOwnerSearch row` or `page`: the filter of a user who may list users.
    private static let ownerSearch = UserDefaults.standard.string(forKey: "CoderOwnerSearch")

    private var isFilter: Bool {
        if case .filter = variant { return true }
        return false
    }
}

/// coder-dev-jordan's startup logs: how they stream, and whether the
/// page opens them once loaded, searched for `search`.
struct HarnessStartupLogs {
    var logs: WorkspacesHarness.StartupLogs = .full
    var opens = true
    var search = ""

    /// Changes coder-dev-jordan's agent.
    static func agent(_ edit: @escaping @Sendable (inout WorkspaceAgent) -> Void) -> @Sendable (inout Workspace) -> Void {
        { workspace in
            for index in workspace.latestBuild.resources.indices {
                guard var agents = workspace.latestBuild.resources[index].agents else { continue }
                for agentIndex in agents.indices { edit(&agents[agentIndex]) }
                workspace.latestBuild.resources[index].agents = agents
            }
        }
    }

    /// The agent starting, its startup script and code-server still running.
    static let starting = agent { agent in
        agent.lifecycleState = .starting
        for index in agent.scripts.indices where agent.scripts[index].displayName != "Install dotfiles" {
            agent.scripts[index].exitCode = nil
            agent.scripts[index].status = nil
        }
    }

    /// "Install dotfiles" exited with 1.
    static let failing = agent { agent in
        for index in agent.scripts.indices where agent.scripts[index].displayName == "Install dotfiles" {
            agent.scripts[index].exitCode = 1
            agent.scripts[index].status = .exitFailure
        }
    }
}

struct HarnessWorkspaceDetail: View {
    @State private var model: WorkspaceDetailModel
    let debugsBuilds: Bool
    let startupLogs: HarnessStartupLogs?
    let sharing: HarnessSharing?
    let schedule: HarnessSchedule?
    let ports: HarnessPorts?
    let builds: HarnessBuilds?
    let notices: HarnessNotices?

    init(
        name: String,
        actions: WorkspaceActionsModel,
        service: WorkspacesService,
        debugsBuilds: Bool = false,
        startupLogs: HarnessStartupLogs? = nil,
        sharing: HarnessSharing? = nil,
        schedule: HarnessSchedule? = nil,
        ports: HarnessPorts? = nil,
        builds: HarnessBuilds? = nil,
        notices: HarnessNotices? = nil
    ) {
        self.builds = builds
        self.notices = notices
        self.debugsBuilds = debugsBuilds
        self.startupLogs = startupLogs
        self.sharing = sharing
        self.schedule = schedule
        self.ports = ports
        _model = State(initialValue: WorkspaceDetailModel(
            ownerName: "jordan",
            workspaceName: name,
            actions: actions,
            service: service,
            canUseAgents: true,
            portPreferences: ports?.preferences ?? .inMemory()
        ))
    }

    var body: some View {
        WorkspaceDetailView(model: model, onAttachToChat: { _ in }, onOpenChat: { _ in }, onDebugBuild: debugsBuilds ? { _ in } : nil)
            .task {
                if let builds { await builds.open(model) }
                if let notices { await notices.open(model) }
                if let sharing, sharing.opens {
                    for _ in 0..<50 where model.sharingAccess == nil { try? await Task.sleep(for: .milliseconds(100)) }
                    try? await Task.sleep(for: .seconds(0.5))
                    model.showSharing()
                }
                if let schedule, schedule.opens {
                    for _ in 0..<50 where model.template == nil || model.permissions == nil { try? await Task.sleep(for: .milliseconds(100)) }
                    try? await Task.sleep(for: .seconds(0.5))
                    model.showSchedule()
                }
                if let ports, ports.opens {
                    for _ in 0..<50 where model.workspace == nil || model.regions.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                    try? await Task.sleep(for: .seconds(0.5))
                    let agents = model.workspace?.latestBuild.agents ?? []
                    if let agent = agents.first(where: model.showsPorts) {
                        model.showPorts(agent)
                        model.portsSheet?.query = ports.query
                    }
                }
                guard let startupLogs, startupLogs.opens else { return }
                for _ in 0..<50 where model.workspace == nil { try? await Task.sleep(for: .milliseconds(100)) }
                try? await Task.sleep(for: .seconds(0.8))
                model.showStartupLogs(agentID: WorkspacesHarness.coderDevAgentID)
                model.startupLogs?.search = startupLogs.search
            }
    }
}
#endif
