import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import PortsFeature
import QueryCache
import TerminalKit

/// Where an action starts. The list and the workspace page differ in
/// confirmations, retry and error handling (docs/08 section 3.3).
public enum WorkspaceActionSurface: String, Codable, Sendable {
    case list
    case detail
}

/// The mutations a menu item or button runs.
public enum WorkspaceCommand: String, Codable, Sendable {
    case start
    case stop
    case restart
    case update
    case cancel
    case retry
    case activate
    /// Opens `WorkspaceDeleteSheet`, never a confirmation dialog.
    case delete
}

/// One button or menu item for the actions matrix (docs/08 sections 3.1 and 3.2).
public struct WorkspaceActionItem: Identifiable, Equatable, Sendable {
    /// Nil for the disabled placeholders that only name the running transition.
    public var command: WorkspaceCommand?
    public var label: String
    public var subtitle: String?
    public var destructive: Bool

    public var id: String { command?.rawValue ?? "placeholder.\(label)" }
    public var disabled: Bool { command == nil }
}

/// A `.confirmationDialog` with the web's copy (docs/08 section 3.3).
public struct WorkspaceConfirmation: Identifiable, Equatable, Sendable {
    public var command: WorkspaceCommand
    public var workspace: Workspace
    public var surface: WorkspaceActionSurface
    public var title: String
    public var message: String
    public var confirmLabel: String
    public var destructive: Bool
    /// The update dialog appends the new version's `message` as markdown.
    public var versionMessage: String?
    /// The message at accessibility sizes, where the dialog is a narrow
    /// column and the web's copy ran past Cancel.
    public var shortMessage: String?

    public var id: String { "\(command.rawValue).\(workspace.id)" }
}

/// The open `WorkspaceDeleteDialog` (`WorkspaceDeleteDialog.tsx`).
public struct WorkspaceDeletePrompt: Identifiable, Equatable, Sendable {
    public var workspace: Workspace
    public var surface: WorkspaceActionSurface

    public var id: String { workspace.id }
}

/// A workspace's parameters form on a template version, as the web's
/// `settings/parameters?templateVersionId=` link opens it.
public struct WorkspaceParametersRequest: Identifiable, Hashable, Sendable {
    public var workspaceID: String
    public var ownerName: String
    public var workspaceName: String
    public var templateVersionID: String

    public var id: String { workspaceID + "/" + templateVersionID }
}

/// The dialogs that open the parameters form: `UpdateBuildParametersDialog`
/// and `WorkspaceErrorDialog` (`WorkspaceUpdateDialogs.tsx:152-190`,
/// `WorkspaceErrorDialog.tsx:43-82`).
public struct WorkspaceBuildErrorPrompt: Identifiable, Equatable, Sendable {
    public var title: String
    public var lines: [String]
    public var buttonLabel: String
    public var parameters: WorkspaceParametersRequest

    public var id: String { parameters.id + title }
}

/// `EphemeralParametersDialog` (`EphemeralParametersDialog.tsx:44-88`).
public struct EphemeralParametersPrompt: Identifiable, Equatable, Sendable {
    /// What Continue does (`WorkspaceReadyPage.tsx:419-430`).
    public enum Action: Sendable {
        case start
        case restart
    }

    public let id = UUID()
    public var action: Action
    public var workspace: Workspace
    public var parameters: [PreviewParameter]
}

/// A gathered logs zip waiting for the share sheet.
public struct WorkspaceLogsArchive: Identifiable, Equatable, Sendable {
    public var url: URL
    public var id: URL { url }
}

/// A restart or update in progress, persisted so the start step survives
/// suspension (docs/10 screen 21).
public struct PendingWorkspaceSequence: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case restart
        case update
    }

    public var kind: Kind
    public var surface: WorkspaceActionSurface
    public var workspaceID: String
    public var ownerName: String
    public var workspaceName: String
    /// The version the start build uses.
    public var templateVersionID: String
    /// The stop build to wait for; nil when an update starts a workspace
    /// that was not running, or while the stop request has no reply yet.
    public var stopBuildNumber: Int?
    /// The latest build number when the stop was requested. Set until the
    /// stop's reply is handled, so a resume after a kill or a lost reply can
    /// tell whether the stop reached the server.
    public var afterBuildNumber: Int?
}

/// Where pending sequences live between launches.
public struct WorkspaceSequenceStore: Sendable {
    public var load: @Sendable () -> [PendingWorkspaceSequence]
    public var save: @Sendable ([PendingWorkspaceSequence]) -> Void

    public init(
        load: @escaping @Sendable () -> [PendingWorkspaceSequence],
        save: @escaping @Sendable ([PendingWorkspaceSequence]) -> Void
    ) {
        self.load = load
        self.save = save
    }

    public static func userDefaults(_ key: String = "workspaces.pendingSequences") -> WorkspaceSequenceStore {
        WorkspaceSequenceStore(
            load: {
                guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
                return (try? JSONDecoder().decode([PendingWorkspaceSequence].self, from: data)) ?? []
            },
            save: { sequences in
                if sequences.isEmpty {
                    UserDefaults.standard.removeObject(forKey: key)
                } else if let data = try? JSONEncoder().encode(sequences) {
                    UserDefaults.standard.set(data, forKey: key)
                }
            }
        )
    }

    public static func memory() -> WorkspaceSequenceStore {
        let storage = LockedValue<[PendingWorkspaceSequence]>([])
        return WorkspaceSequenceStore(load: { storage.value }, save: { value in storage.withLock { $0 = value } })
    }
}

/// Runs workspace actions for the list, its context menu and the detail
/// screen: the web's requests and orchestration (docs/08 section 3.3), its
/// confirmations and toasts.
@MainActor
@Observable
public final class WorkspaceActionsModel {
    public let cache: QueryCache
    public let deploymentURL: URL
    /// The user holds the site role `owner` (`WorkspaceActions.tsx:69`).
    public var isOwner: Bool
    /// Only the workspace's owner may favorite it (`WorkspaceActions.tsx:181-188`).
    public var currentUserID: String
    @ObservationIgnored let service: WorkspacesService
    @ObservationIgnored private let registry: WorkspaceSequenceRegistry
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let backgroundTask: @MainActor (String) -> @MainActor () -> Void
    @ObservationIgnored private let ephemeralCheckTimeout: Duration
    /// Set by the app: the server cannot be reached (DECISIONS.md P82).
    @ObservationIgnored public var isServerUnreachable: @MainActor () -> Bool = { false }
    public var isOffline: Bool { isServerUnreachable() }
    /// Set by the app: the workspace as the list has it.
    @ObservationIgnored public var listed: @MainActor (_ owner: String, _ name: String) -> (workspace: Workspace, confirmedAt: Date)? = { _, _ in nil }

    public var toast: CoderToast?
    public var confirmation: WorkspaceConfirmation?
    public var deletePrompt: WorkspaceDeletePrompt?
    public var buildError: WorkspaceBuildErrorPrompt?
    public var ephemeralPrompt: EphemeralParametersPrompt?
    /// A parameters form to open. The shell shows the workspace's detail,
    /// which takes the request and opens the form.
    public var parametersRequest: WorkspaceParametersRequest?
    @ObservationIgnored private var parametersAfterPrompt: WorkspaceParametersRequest?
    /// Restart and update sequences running in this process, by workspace ID.
    public var sequences: [String: PendingWorkspaceSequence.Kind] { registry.running }
    /// Single-request mutations in flight, by workspace ID.
    public private(set) var inFlight: [String: WorkspaceCommand] = [:]
    /// Workspaces whose logs are being gathered for download.
    public private(set) var downloadingLogs: Set<String> = []
    /// A finished logs archive waiting for the share sheet.
    public var logsArchive: WorkspaceLogsArchive?
    /// The full-screen terminal on screen.
    public var terminal: WorkspaceTerminalRequest?
    /// The full-screen files page on screen.
    public var files: FilesRequest?
    /// Nil hides the terminal entry points.
    @ObservationIgnored public let terminalService: TerminalService?
    /// Nil hides the files entry points.
    @ObservationIgnored public let fileConnector: (@Sendable () -> FileConnector)?
    @ObservationIgnored let fileTransfers: FileTransfers?
    /// The region the session's links and terminals go through.
    public let proxies: WorkspaceProxyModel

    public init(
        cache: QueryCache,
        service: WorkspacesService,
        deploymentURL: URL,
        isOwner: Bool,
        currentUserID: String = "",
        registry: WorkspaceSequenceRegistry = WorkspaceSequenceRegistry(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        backgroundTask: @escaping @MainActor (String) -> @MainActor () -> Void = { _ in {} },
        terminalService: TerminalService? = nil,
        fileConnector: (@Sendable () -> FileConnector)? = nil,
        fileTransfers: FileTransfers? = nil,
        proxies: WorkspaceProxyModel? = nil,
        ephemeralCheckTimeout: Duration = .seconds(5)
    ) {
        self.terminalService = terminalService
        self.fileConnector = fileConnector
        self.fileTransfers = fileTransfers
        self.proxies = proxies ?? WorkspaceProxyModel(service: WorkspaceProxyService(regions: service.regions))
        self.ephemeralCheckTimeout = ephemeralCheckTimeout
        self.cache = cache
        self.service = service
        self.deploymentURL = deploymentURL
        self.isOwner = isOwner
        self.currentUserID = currentUserID
        self.registry = registry
        self.sleep = sleep
        self.backgroundTask = backgroundTask
        registry.owner = self
    }

    // MARK: Items

    public func abilities(_ workspace: Workspace) -> WorkspaceAbilities {
        // The list and the app never enable Debug (`WorkspacesTable.tsx:422-425`).
        WorkspaceAbilities(workspace, canDebug: false, isOwner: isOwner)
    }

    /// The one action a Duo closed row shows inline: cancel, retry, start or
    /// stop, in that preference (docs/11 "Duo closed versus iPhone").
    public func inlineAction(for workspace: Workspace) -> WorkspaceActionItem? {
        let items = items(for: workspace, surface: .list)
        for command in [WorkspaceCommand.cancel, .retry, .start, .stop] {
            if let item = items.first(where: { $0.command == command }) { return item }
        }
        return nil
    }

    /// The status-derived items in the web's order, then Cancel.
    public func items(
        for workspace: Workspace, surface: WorkspaceActionSurface, excluding: Set<WorkspaceCommand> = []
    ) -> [WorkspaceActionItem] {
        if isOffline { return [] }
        let abilities = abilities(workspace)
        var items: [WorkspaceActionItem]
        if let kind = sequences[workspace.id] {
            // `WorkspaceActions.tsx:171-179`: one button for the whole
            // sequence, and Cancel next to it.
            let label = kind == .update ? L10n.string("action.updating") : L10n.string("action.restarting")
            items = [WorkspaceActionItem(command: nil, label: label, destructive: false)]
        } else {
            items = abilities.actions.compactMap { item($0, surface: surface) }
        }
        if abilities.canCancel {
            let key = surface == .list ? "action.list.cancel" : "action.cancel"
            items.append(WorkspaceActionItem(command: .cancel, label: L10n.string(key), destructive: true))
        }
        if !excluding.isEmpty {
            items.removeAll { item in item.command.map(excluding.contains) ?? false }
        }
        guard let running = inFlight[workspace.id] else { return items }
        // A request in flight disables the items, the way the web's buttons
        // show their loading state.
        return items.map { item in
            var item = item
            if item.command == .activate, running == .activate { item.label = L10n.string("action.activating") }
            item.command = nil
            return item
        }
    }

    private func item(_ action: WorkspaceActionType, surface: WorkspaceActionSurface) -> WorkspaceActionItem? {
        let list = surface == .list
        func make(_ command: WorkspaceCommand?, _ key: String, subtitle: String? = nil) -> WorkspaceActionItem {
            WorkspaceActionItem(command: command, label: L10n.string(key), subtitle: subtitle.map(L10n.string), destructive: false)
        }
        switch action {
        case .start: return make(.start, list ? "action.list.start" : "action.start")
        case .updateAndStart: return make(.update, list ? "action.list.updateAndStart" : "action.updateAndStart")
        case .updateAndStartRequireActiveVersion:
            return make(.update, list ? "action.list.updateAndStart" : "action.updateAndStart", subtitle: "action.requireActiveVersion.start")
        case .stop: return make(.stop, list ? "action.list.stop" : "action.stop")
        case .restart: return make(.restart, list ? "action.list.restart" : "action.restart")
        case .updateAndRestart: return make(.update, list ? "action.list.updateAndRestart" : "action.updateAndRestart")
        case .updateAndRestartRequireActiveVersion:
            return make(.update, list ? "action.list.updateAndRestart" : "action.updateAndRestart", subtitle: "action.requireActiveVersion.restart")
        case .retry: return make(.retry, list ? "action.list.retry" : "action.retry")
        // `WorkspaceActionsCell` has no Activate branch (docs/08 section 3.2).
        case .activate: return list ? nil : make(.activate, "action.activate")
        case .debug: return nil
        // The list row shows no placeholders; the page shows them disabled.
        case .starting: return list ? nil : make(nil, "action.starting")
        case .stopping: return list ? nil : make(nil, "action.stopping")
        case .restarting: return list ? nil : make(nil, "action.restarting")
        case .updating: return list ? nil : make(nil, "action.updating")
        case .activating: return list ? nil : make(nil, "action.activating")
        case .deleting: return list ? nil : make(nil, "action.deleting")
        case .canceling: return list ? nil : make(nil, "action.canceling")
        case .deleted: return list ? nil : make(nil, "action.deleted")
        case .pending: return list ? nil : make(nil, "action.pending")
        }
    }

    // MARK: Running

    /// Starts an action, asking first where the web asks.
    public func perform(_ command: WorkspaceCommand, on workspace: Workspace, surface: WorkspaceActionSurface) {
        guard sequences[workspace.id] == nil || command == .cancel else { return }
        if command == .delete {
            if canDelete(workspace) { deletePrompt = WorkspaceDeletePrompt(workspace: workspace, surface: surface) }
            return
        }
        if surface == .detail, let action = ephemeralAction(for: command) {
            checkEphemeralParameters(command, workspace: workspace, action: action)
            return
        }
        proceed(command, on: workspace, surface: surface)
    }

    private func proceed(_ command: WorkspaceCommand, on workspace: Workspace, surface: WorkspaceActionSurface) {
        if let confirmation = confirmation(for: command, workspace: workspace, surface: surface) {
            self.confirmation = confirmation
            if command == .update { loadVersionMessage(for: workspace) }
            return
        }
        run(command, on: workspace, surface: surface)
    }

    // MARK: Ephemeral parameters

    /// The workspace page checks before Start, Restart and Retry
    /// (`WorkspaceReadyPage.tsx:258-288`, `326-356`). Retry's dialog is a
    /// start dialog whatever the last transition was, as on the web.
    private func ephemeralAction(for command: WorkspaceCommand) -> EphemeralParametersPrompt.Action? {
        switch command {
        case .start, .retry: .start
        case .restart: .restart
        case .stop, .update, .cancel, .activate, .delete: nil
        }
    }

    /// `checkEphemeralParameters` (`WorkspaceReadyPage.tsx:235-256`). The web
    /// waits for the evaluate call with no limit; here a call that takes
    /// longer than the timeout counts as failed, which proceeds as if no
    /// parameter were ephemeral.
    private func checkEphemeralParameters(_ command: WorkspaceCommand, workspace: Workspace, action: EphemeralParametersPrompt.Action) {
        inFlight[workspace.id] = command
        let service = service
        let timeout = ephemeralCheckTimeout
        Task {
            let parameters = await withTaskGroup(of: [PreviewParameter]?.self) { group in
                group.addTask {
                    let response = try? await service.dynamicParameters(workspace.latestBuild.templateVersionID, workspace.ownerID)
                    return response?.parameters.filter(\.ephemeral) ?? []
                }
                group.addTask {
                    try? await Task.sleep(for: timeout)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first ?? []
            }
            inFlight[workspace.id] = nil
            guard sequences[workspace.id] == nil else { return }
            if parameters.isEmpty {
                proceed(command, on: workspace, surface: .detail)
            } else {
                ephemeralPrompt = EphemeralParametersPrompt(action: action, workspace: workspace, parameters: parameters)
            }
        }
    }

    /// Continue: a start runs the start build; a restart asks the page's
    /// restart confirmation (`WorkspaceReadyPage.tsx:419-430`).
    public func continueAfterEphemeralPrompt(_ prompt: EphemeralParametersPrompt) {
        ephemeralPrompt = nil
        guard sequences[prompt.workspace.id] == nil else { return }
        switch prompt.action {
        case .start: run(.start, on: prompt.workspace, surface: .detail)
        case .restart: proceed(.restart, on: prompt.workspace, surface: .detail)
        }
    }

    /// "Go to workspace parameters" (`EphemeralParametersDialog.tsx:36-41`):
    /// the form on the latest build's version, asked for once the sheet is
    /// gone, so it never meets the form's own sheet on a wide screen.
    public func goToParameters(from prompt: EphemeralParametersPrompt) {
        let workspace = prompt.workspace
        parametersAfterPrompt = WorkspaceParametersRequest(
            workspaceID: workspace.id, ownerName: workspace.ownerName, workspaceName: workspace.name,
            templateVersionID: workspace.latestBuild.templateVersionID
        )
        ephemeralPrompt = nil
    }

    public func ephemeralPromptDismissed() {
        guard let request = parametersAfterPrompt else { return }
        parametersAfterPrompt = nil
        parametersRequest = request
    }

    public func confirm(_ confirmation: WorkspaceConfirmation) {
        self.confirmation = nil
        guard sequences[confirmation.workspace.id] == nil || confirmation.command == .cancel else { return }
        run(confirmation.command, on: confirmation.workspace, surface: confirmation.surface)
    }

    /// A restart the page asked about itself, as the web's schedule page does, so no other question follows.
    public func restartNow(_ workspace: Workspace) {
        guard sequences[workspace.id] == nil else { return }
        run(.restart, on: workspace, surface: .detail)
    }

    private func confirmation(for command: WorkspaceCommand, workspace: Workspace, surface: WorkspaceActionSurface) -> WorkspaceConfirmation? {
        let list = surface == .list
        func make(_ prefix: String, formatName: Bool, destructive: Bool) -> WorkspaceConfirmation {
            WorkspaceConfirmation(
                command: command,
                workspace: workspace,
                surface: surface,
                title: L10n.string("\(prefix).title"),
                message: formatName ? L10n.format("\(prefix).message", workspace.name) : L10n.string("\(prefix).message"),
                confirmLabel: L10n.string("\(prefix).confirm"),
                destructive: destructive
            )
        }
        switch command {
        case .stop:
            guard list else { return nil }
            var confirmation = make("confirm.stop", formatName: true, destructive: true)
            confirmation.shortMessage = L10n.format("confirm.stop.shortMessage", workspace.name)
            return confirmation
        case .restart:
            return list ? make("confirm.restart", formatName: true, destructive: false) : make("confirm.restartPage", formatName: false, destructive: false)
        case .update: return make("confirm.update", formatName: false, destructive: false)
        case .cancel:
            let prefix = workspace.latestBuild.status == .pending ? "confirm.cancelPending" : "confirm.cancel"
            return make(prefix, formatName: true, destructive: true)
        case .start, .retry, .activate, .delete: return nil
        }
    }

    /// `templateVersion(workspace.template_active_version_id)`, fetched only
    /// when outdated (`WorkspaceReadyPage.tsx:128-131`).
    private func loadVersionMessage(for workspace: Workspace) {
        guard workspace.outdated else { return }
        let service = service
        let versionID = workspace.templateActiveVersionID
        Task {
            guard let version = try? await service.templateVersion(versionID), !version.message.isEmpty,
                  confirmation?.command == .update, confirmation?.workspace.id == workspace.id else { return }
            confirmation?.versionMessage = version.message
        }
    }

    private func run(_ command: WorkspaceCommand, on workspace: Workspace, surface: WorkspaceActionSurface) {
        guard !isOffline else {
            show(.error, L10n.string("offline.action"))
            return
        }
        switch command {
        case .delete: return // `confirmDelete` sends it.
        case .start:
            single(command, workspace, surface) { [service] in
                try await service.start(workspace.id, workspace.latestBuild.templateVersionID)
            }
        case .stop:
            single(command, workspace, surface) { [service] in try await service.stop(workspace.id) }
        case .retry:
            retry(workspace, surface: surface)
        case .cancel:
            cancel(workspace, surface: surface)
        case .activate:
            activate(workspace)
        case .restart:
            // `restartWorkspaceMutation.onMutate` (`WorkspacesTable.tsx:449-465`).
            let rollback = surface == .list
                ? cache.setOptimisticWorkspaceListBuildStatus(workspaceID: workspace.id, status: .stopping, transition: .stop)
                : nil
            beginSequence(.restart, workspace: workspace, surface: surface, rollback: rollback)
        case .update:
            beginSequence(.update, workspace: workspace, surface: surface, rollback: nil)
        }
    }

    /// One build request, then `updateWorkspaceBuild` and the list refetch.
    private func single(
        _ command: WorkspaceCommand,
        _ workspace: Workspace,
        _ surface: WorkspaceActionSurface,
        _ request: @escaping @Sendable () async throws -> WorkspaceBuild
    ) {
        inFlight[workspace.id] = command
        Task {
            defer { inFlight[workspace.id] = nil }
            do {
                let build = try await request()
                buildSucceeded(build)
            } catch {
                fail(error, workspace: workspace, surface: surface, deleting: command == .delete)
            }
        }
    }

    private func buildSucceeded(_ build: WorkspaceBuild) {
        cache.updateWorkspaceBuild(build)
        cache.invalidateWorkspaceListQueries()
    }

    /// Detail: `retryWorkspace` for a start, else the same transition
    /// (`WorkspaceReadyPage.tsx:274-287`). List: the same transition directly
    /// (`WorkspacesTable.tsx:515-527`).
    private func retry(_ workspace: Workspace, surface: WorkspaceActionSurface) {
        let service = service
        let build = workspace.latestBuild
        let cleanup = surface == .detail && build.transition == .start && build.status == .failed
        single(.retry, workspace, surface) { [weak self] in
            switch build.transition {
            case .start:
                if cleanup {
                    let stop = try await service.stop(workspace.id)
                    let job = try await self?.waitForBuild(stop)
                    if job?.status == .canceled { throw SequenceError.cleanupStopCanceled }
                }
                return try await service.start(workspace.id, build.templateVersionID)
            case .stop:
                return try await service.stop(workspace.id)
            case .delete, .unknown:
                return try await service.delete(workspace.id, nil)
            }
        }
    }

    /// `cancelBuild` (`queries/workspaces.ts:424-439`).
    private func cancel(_ workspace: Workspace, surface: WorkspaceActionSurface) {
        let status = workspace.latestBuild.status
        let expect: String? = status == .pending || status == .running ? status.rawValue : nil
        let service = service
        inFlight[workspace.id] = .cancel
        Task {
            defer { inFlight[workspace.id] = nil }
            do {
                try await service.cancel(workspace.latestBuild.id, expect)
                cache.invalidate(.workspaceBuilds(workspaceID: workspace.id))
                cache.invalidateWorkspaceListQueries()
            } catch {
                fail(error, workspace: workspace, surface: surface)
            }
        }
    }

    /// `activate` (`queries/workspaces.ts:442-454`, `WorkspaceReadyPage.tsx:361-375`).
    private func activate(_ workspace: Workspace) {
        let service = service
        inFlight[workspace.id] = .activate
        Task {
            defer { inFlight[workspace.id] = nil }
            do {
                cache.setWorkspace(try await service.activate(workspace.id))
                cache.invalidateWorkspaceListQueries()
            } catch {
                show(.error, errorMessage(error, fallback: L10n.format("error.activate", workspace.name)), description: errorDetail(error))
            }
        }
    }

    /// `toggleFavorite` (`queries/workspaces.ts:485-508`).
    public func toggleFavorite(_ workspace: Workspace) {
        let service = service
        Task {
            do {
                try await service.setFavorite(workspace.id, !workspace.favorite)
                var flipped = workspace
                flipped.favorite.toggle()
                cache.setWorkspace(flipped)
                cache.invalidate(.key(.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name)))
            } catch {
                // `toggleFavoriteMutation.onError` is the page's `handleError`.
                fail(error, workspace: workspace, surface: .detail)
            }
        }
    }

    // MARK: Delete

    /// The web disables the whole menu without `canAcceptJobs` and leaves the
    /// permission to the server (`WorkspaceMoreActions.tsx`, DECISIONS O13).
    public func canDelete(_ workspace: Workspace) -> Bool {
        !isOffline && abilities(workspace).canAcceptJobs
            && workspace.latestBuild.status != .deleted && !activeBuildStatuses.contains(workspace.latestBuild.status)
            && sequences[workspace.id] == nil && inFlight[workspace.id] == nil
    }

    /// `canOrphan` (`WorkspaceDeleteDialog.tsx:69-73`), false until the
    /// permissions load.
    func canOrphan(_ workspace: Workspace) -> Bool {
        let permissions = cache.data(.workspacePermissions(workspaceID: workspace.id), as: AuthorizationResponse.self)
        return Self.isOrphanStatus(workspace)
            && permissions?[AuthorizationRequest.WorkspacePermission.deleteFailedWorkspace] == true
    }

    private static func isOrphanStatus(_ workspace: Workspace) -> Bool {
        workspace.latestBuild.status == .failed || workspace.latestBuild.status == .canceled
    }

    /// Loads the permissions the open dialog needs; a list row has none yet.
    func observeDeletePermissions(_ workspace: Workspace) async {
        guard Self.isOrphanStatus(workspace) else { return }
        let key = QueryKey.workspacePermissions(workspaceID: workspace.id)
        let service = service
        cache.observe(QueryDefinition(key: key, options: QueryOptions(staleTime: .seconds(Int64.max / 2))) {
            try await service.permissions(workspace)
        })
        defer { cache.release(key) }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// `deleteWorkspaceMutation` (`WorkspaceMoreActions.tsx:99-112`).
    func confirmDelete(_ prompt: WorkspaceDeletePrompt, typedName: String, orphan: Bool) {
        let workspace = prompt.workspace
        guard typedName == workspace.deletionName(viewerID: currentUserID) else { return }
        deletePrompt = nil
        guard canDelete(workspace) else { return }
        let orphan = orphan && canOrphan(workspace)
        single(.delete, workspace, prompt.surface) { [service] in try await service.delete(workspace.id, orphan) }
    }

    // MARK: Batch

    /// A batch's start or stop of one workspace: the request with the row
    /// busy, the build into the cache. The batch refetches the list once at
    /// its end and reports the error itself.
    func batchBuild(_ command: WorkspaceCommand, _ workspace: Workspace) async throws {
        inFlight[workspace.id] = command
        defer { inFlight[workspace.id] = nil }
        let build = command == .start
            ? try await service.start(workspace.id, workspace.latestBuild.templateVersionID)
            : try await service.stop(workspace.id)
        cache.updateWorkspaceBuild(build)
    }

    func batchDelete(_ workspace: Workspace) async throws {
        inFlight[workspace.id] = .delete
        defer { inFlight[workspace.id] = nil }
        let build = try await service.delete(workspace.id, nil)
        cache.updateWorkspaceBuild(build)
    }

    func batchSetFavorite(_ workspace: Workspace, _ favorite: Bool) async throws {
        try await service.setFavorite(workspace.id, favorite)
        var changed = workspace
        changed.favorite = favorite
        cache.setWorkspace(changed)
        cache.invalidate(.key(.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name)))
    }

    /// The batch's toast, which replaces the single actions'.
    func showBatchToast(_ text: String) {
        show(.success, text)
    }

    // MARK: Download logs

    /// `DownloadLogsDialog.tsx`: the build log and every unique agent's log
    /// as text files in `{name}-logs.zip`. The share sheet stands in for
    /// the web's save dialog. An agent whose log fails to load is left
    /// out, as the web lets an unhealthy workspace download what it can.
    public func downloadLogs(_ workspace: Workspace) {
        guard !downloadingLogs.contains(workspace.id) else { return }
        downloadingLogs.insert(workspace.id)
        let service = service
        Task {
            defer { downloadingLogs.remove(workspace.id) }
            do {
                let buildLogs = try await service.buildLogs(workspace.latestBuild.id)
                var files = [(name: "\(workspace.name)-build-logs.txt", text: buildLogs.map(\.output).joined(separator: "\n"))]
                var seen: Set<String> = []
                for agent in workspaceAgents(workspace) where seen.insert(agent.id).inserted {
                    guard let logs = try? await service.agentLogs(agent.id), !logs.isEmpty else { continue }
                    files.append((name: "\(agent.name)-logs.txt", text: logs.map(\.output).joined(separator: "\n")))
                }
                let archive = try Self.writeLogsArchive(name: "\(workspace.name)-logs", files: files)
                logsArchive = WorkspaceLogsArchive(url: archive)
            } catch {
                show(.error, L10n.format("error.downloadLogs", workspace.name), description: errorDetail(error))
            }
        }
    }

    nonisolated static func writeLogsArchive(name: String, files: [(name: String, text: String)]) throws -> URL {
        try FileExport.zip(named: name, files: files.map { (path: $0.name, text: $0.text) }).url
    }

    // MARK: Restart and update

    enum SequenceError: Error {
        case stopCanceled
        case cleanupStopCanceled
        case jobFailed
    }

    /// How a sequence ended, for a caller that reports it itself (a batch);
    /// a single action reports it with a toast or a dialog.
    enum SequenceOutcome {
        /// The start build was posted.
        case started
        /// Another build took over, or a restart's stop was canceled.
        case superseded
        /// Kept in the store for the next resume (a transport error).
        case suspended
        case failed(any Error, leftStopped: Bool)
        /// The start needs parameters the user has to fill in.
        case needsParameters(count: Int)
    }

    private func beginSequence(
        _ kind: PendingWorkspaceSequence.Kind,
        workspace: Workspace,
        surface: WorkspaceActionSurface,
        rollback: (() -> Void)?
    ) {
        registry.running[workspace.id] = kind
        let end = backgroundTask("workspace.\(kind.rawValue)")
        Task {
            defer { end() }
            _ = await runSequence(kind, workspace: workspace, surface: surface, rollback: rollback, reports: true)
        }
    }

    /// One update of a batch: the update sequence, awaited, with its outcome
    /// returned instead of shown. `onWaitingForStop` runs while it waits for
    /// a running workspace's stop.
    func batchUpdate(_ workspace: Workspace, onWaitingForStop: @escaping @MainActor () -> Void) async -> SequenceOutcome {
        registry.running[workspace.id] = .update
        return await runSequence(
            .update, workspace: workspace, surface: .list, rollback: nil, reports: false, onWaitingForStop: onWaitingForStop
        )
    }

    private func runSequence(
        _ kind: PendingWorkspaceSequence.Kind,
        workspace: Workspace,
        surface: WorkspaceActionSurface,
        rollback: (() -> Void)?,
        reports: Bool,
        onWaitingForStop: (@MainActor () -> Void)? = nil
    ) async -> SequenceOutcome {
        var sequence = PendingWorkspaceSequence(
            kind: kind,
            surface: surface,
            workspaceID: workspace.id,
            ownerName: workspace.ownerName,
            workspaceName: workspace.name,
            templateVersionID: workspace.latestBuild.templateVersionID
        )
        do {
            if kind == .update {
                // `updateWorkspace` (`api.ts:2785-2797`).
                sequence.templateVersionID = try await service.template(workspace.templateID).activeVersionID
            }
            // Restart always stops; update only stops a running workspace
            // (`stopWorkspaceIfRunning`, `api.ts:2740-2752`).
            if kind == .restart || workspace.latestBuild.status == .running {
                // Persisted before the request: a kill or a lost reply
                // can leave a stop on the server that only the next
                // resume finds.
                sequence.afterBuildNumber = workspace.latestBuild.buildNumber
                persist(sequence)
                let stop: WorkspaceBuild
                do {
                    stop = try await service.stop(workspace.id)
                } catch {
                    if keepsEntry(after: error) {
                        cache.invalidateWorkspaceListQueries()
                        suspend(sequence)
                        return .suspended
                    }
                    unpersist(sequence)
                    throw error
                }
                cache.updateWorkspaceBuild(stop)
                sequence.stopBuildNumber = stop.buildNumber
                sequence.afterBuildNumber = nil
            }
        } catch {
            rollback?()
            registry.running[workspace.id] = nil
            if reports { fail(error, workspace: workspace, surface: surface) }
            return .failed(error, leftStopped: false)
        }
        persist(sequence)
        return await continueSequence(
            sequence, workspace: workspace, rollback: rollback, reports: reports, onWaitingForStop: onWaitingForStop
        )
    }

    /// How a parameters submit ended.
    enum ParametersOutcome {
        case started
        /// The restart's stop was canceled, so nothing was started
        /// (`WorkspaceParametersPage.tsx:218-221`).
        case stopCanceled
        case failed(any Error, leftStopped: Bool)
    }

    /// `startWithParameters` and `restartWithParameters`
    /// (`WorkspaceParametersPage.tsx:200-233`). Unlike a restart sequence it
    /// is never persisted (DECISIONS P33): the values can hold masked
    /// secrets, so a kill between the stop and the start leaves the
    /// workspace stopped. A restart shows as Restarting meanwhile.
    func submitParameters(
        _ values: [WorkspaceBuildParameter],
        workspace: Workspace,
        templateVersionID: String,
        restart: Bool
    ) async -> ParametersOutcome {
        let end = backgroundTask("workspace.parameters")
        defer { end() }
        if restart {
            registry.running[workspace.id] = .restart
        } else {
            inFlight[workspace.id] = .start
        }
        defer {
            if restart { registry.running[workspace.id] = nil } else { inFlight[workspace.id] = nil }
        }
        var stopped = false
        do {
            if restart {
                let stop = try await service.stop(workspace.id)
                cache.updateWorkspaceBuild(stop)
                if try await waitForBuild(stop).status == .canceled { return .stopCanceled }
                stopped = true
            }
            let build = try await service.startWithParameters(workspace.id, templateVersionID, values)
            buildSucceeded(build)
            return .started
        } catch {
            if stopped { cache.invalidate(.key(.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name))) }
            return .failed(error, leftStopped: stopped)
        }
    }

    /// Reports a submit the parameters screen was closed before it ended.
    func reportParametersFailure(_ error: any Error, workspace: Workspace, leftStopped: Bool) {
        fail(error, workspace: workspace, surface: .detail, leftStopped: leftStopped)
    }

    /// Picks up sequences a previous run of the app began, for example after
    /// the system suspended it between the stop and the start.
    public func resumePendingSequences() {
        for sequence in registry.store.load() where sequences[sequence.workspaceID] == nil {
            registry.running[sequence.workspaceID] = sequence.kind
            let end = backgroundTask("workspace.\(sequence.kind.rawValue)")
            let service = service
            Task {
                defer { end() }
                guard let workspace = try? await service.workspace(sequence.ownerName, sequence.workspaceName) else {
                    // Offline: keep it for the next foreground.
                    registry.running[sequence.workspaceID] = nil
                    return
                }
                var sequence = sequence
                if sequence.stopBuildNumber == nil, let after = sequence.afterBuildNumber {
                    // The stop's reply was never handled. The latest build is
                    // ours only if it is a stop this user began after the tap;
                    // another client's stop by the same user looks the same.
                    let latest = workspace.latestBuild
                    guard latest.transition == .stop, latest.buildNumber > after, latest.initiatorID == currentUserID else {
                        unpersist(sequence)
                        registry.running[sequence.workspaceID] = nil
                        return
                    }
                    sequence.stopBuildNumber = latest.buildNumber
                    sequence.afterBuildNumber = nil
                    persist(sequence)
                }
                _ = await continueSequence(sequence, workspace: workspace, rollback: nil, reports: true)
            }
        }
    }

    /// Waits for the stop, then starts (`restartWorkspace`, `api.ts:1485-1505`;
    /// `changeWorkspaceVersion`, `api.ts:2754-2783`).
    @discardableResult
    private func continueSequence(
        _ sequence: PendingWorkspaceSequence,
        workspace: Workspace,
        rollback: (() -> Void)?,
        reports: Bool,
        onWaitingForStop: (@MainActor () -> Void)? = nil
    ) async -> SequenceOutcome {
        var kept = false
        defer { if !kept { registry.running[sequence.workspaceID] = nil } }
        var stopped = false
        var pending = true
        do {
            if let number = sequence.stopBuildNumber {
                onWaitingForStop?()
                let job = try await waitForBuild(owner: sequence.ownerName, name: sequence.workspaceName, number: number)
                if job.status == .canceled {
                    unpersist(sequence)
                    rollback?()
                    if sequence.kind == .update { throw SequenceError.stopCanceled }
                    return .superseded
                }
                stopped = true
                // Another client may have built since: a start now would
                // be a second one.
                let current = try await service.workspace(sequence.ownerName, sequence.workspaceName)
                guard current.latestBuild.buildNumber == number, current.latestBuild.transition == .stop else {
                    unpersist(sequence)
                    refresh(current)
                    return .superseded
                }
            }
            let build: WorkspaceBuild
            switch sequence.kind {
            case .restart:
                build = try await service.start(sequence.workspaceID, sequence.templateVersionID)
            case .update:
                do {
                    build = try await service.changeVersion(sequence.workspaceID, sequence.templateVersionID)
                } catch let error as APIError {
                    if case .http(400, let response?, _) = error, let validations = response.validations, !validations.isEmpty {
                        unpersist(sequence)
                        if reports { buildError = parametersPrompt(sequence, count: validations.count) }
                        return .needsParameters(count: validations.count)
                    }
                    throw error
                }
            }
            unpersist(sequence)
            pending = false
            stopped = false
            buildSucceeded(build)
            if sequence.kind == .restart {
                _ = try await waitForBuild(build)
            }
            return .started
        } catch let error as APIError where pending && error.status == 409 {
            // Another build is running, so the workspace is not "still
            // stopped"; whoever started it owns it now.
            unpersist(sequence)
            cache.invalidate(.key(.workspaceByOwnerAndName(owner: sequence.ownerName, name: sequence.workspaceName)))
            cache.invalidateWorkspaceListQueries()
            return .superseded
        } catch where pending && keepsEntry(after: error) {
            kept = true
            suspend(sequence)
            return .suspended
        } catch {
            unpersist(sequence)
            rollback?()
            if reports { fail(error, workspace: workspace, surface: sequence.surface, leftStopped: stopped) }
            return .failed(error, leftStopped: stopped)
        }
    }

    /// A transport error leaves the entry for the next resume, as resume
    /// itself does offline. So does any error once a newer model took over:
    /// a replaced session's requests fail, and the entry is the new
    /// session's.
    private func keepsEntry(after error: any Error) -> Bool {
        if case APIError.transport = error { return true }
        return registry.owner !== self
    }

    private func suspend(_ sequence: PendingWorkspaceSequence) {
        registry.running[sequence.workspaceID] = nil
        if let owner = registry.owner, owner !== self { owner.resumePendingSequences() }
    }

    private func refresh(_ workspace: Workspace) {
        cache.setWorkspace(workspace)
        cache.invalidateWorkspaceListQueries()
    }

    private func parametersPrompt(_ sequence: PendingWorkspaceSequence, count: Int) -> WorkspaceBuildErrorPrompt {
        WorkspaceBuildErrorPrompt(
            title: L10n.string("parameters.title"),
            lines: [L10n.format(count == 1 ? "parameters.count.one" : "parameters.count.other", count), L10n.string("parameters.question")],
            buttonLabel: L10n.string("parameters.open"),
            parameters: WorkspaceParametersRequest(
                workspaceID: sequence.workspaceID, ownerName: sequence.ownerName, workspaceName: sequence.workspaceName,
                templateVersionID: sequence.templateVersionID
            )
        )
    }

    /// `parametersVersionId` (`WorkspaceReadyPage.tsx:98-102`): the active
    /// version for a user held to it, else the latest build's.
    func parametersVersionID(_ workspace: Workspace) -> String {
        let permissions = cache.data(.workspacePermissions(workspaceID: workspace.id), as: AuthorizationResponse.self)
        let canChangeVersions = permissions?[AuthorizationRequest.WorkspacePermission.updateWorkspaceVersion] == true
        return workspace.templateRequireActiveVersion && !canChangeVersions
            ? workspace.templateActiveVersionID
            : workspace.latestBuild.templateVersionID
    }

    /// `waitForBuild` (`api.ts:1362-1389`): polls every second until the job
    /// succeeded or was canceled; a failed job rejects.
    func waitForBuild(_ build: WorkspaceBuild) async throws -> ProvisionerJob {
        try await waitForBuild(owner: build.workspaceOwnerName, name: build.workspaceName, number: build.buildNumber)
    }

    func waitForBuild(owner: String, name: String, number: Int) async throws -> ProvisionerJob {
        while true {
            let job = try await service.build(owner, name, number).job
            if job.status == .failed { throw SequenceError.jobFailed }
            if job.status == .succeeded || job.status == .canceled { return job }
            try await sleep(.seconds(1))
        }
    }

    private func persist(_ sequence: PendingWorkspaceSequence) {
        var all = registry.store.load().filter { $0.workspaceID != sequence.workspaceID }
        all.append(sequence)
        registry.store.save(all)
    }

    private func unpersist(_ sequence: PendingWorkspaceSequence) {
        registry.store.save(registry.store.load().filter { $0.workspaceID != sequence.workspaceID })
    }

    // MARK: Errors and toasts

    /// List: `Failed to perform action.` (`WorkspacesPage.tsx:224-228`).
    /// Page: a 400 opens `Error building workspace`, anything else toasts
    /// `Failed to build workspace "{name}".` (`WorkspaceReadyPage.tsx:69-86`).
    /// Delete: a 400 opens `Error deleting workspace` on both, anything else
    /// toasts (`WorkspaceMoreActions.tsx:78-95`).
    private func fail(
        _ error: any Error, workspace: Workspace, surface: WorkspaceActionSurface, leftStopped: Bool = false, deleting: Bool = false
    ) {
        let message: String
        switch error {
        case SequenceError.stopCanceled: message = L10n.string("error.stopCanceled")
        case SequenceError.cleanupStopCanceled: message = L10n.string("error.cleanupStopCanceled")
        default:
            message = errorMessage(error, fallback: deleting ? L10n.format("error.delete", workspace.name) : surface == .list
                ? L10n.string("error.list")
                : L10n.format("error.build", workspace.name))
        }
        var description = errorDetail(error)
        if leftStopped {
            let stopped = L10n.string("error.leftStopped")
            description = description.map { "\($0)\n\(stopped)" } ?? stopped
        }
        if surface == .detail || deleting, let apiError = error as? APIError, apiError.status == 400, case .http(_, let response, _) = apiError {
            var lines = [L10n.format("error.dialog.message", errorMessage(error, fallback: L10n.string("error.buildGeneric")))]
            if !deleting, let detail = response?.detail, !detail.isEmpty { lines.append(L10n.format("error.dialog.detail", detail)) }
            if let validations = response?.validations, !validations.isEmpty {
                lines.append(L10n.format("error.dialog.validations", validations.map(\.detail).joined(separator: ", ")))
            }
            if leftStopped { lines.append(L10n.string("error.leftStopped")) }
            buildError = WorkspaceBuildErrorPrompt(
                title: L10n.string(deleting ? "error.dialog.deleteTitle" : "error.dialog.title"),
                lines: lines,
                buttonLabel: L10n.string("error.dialog.review"),
                parameters: WorkspaceParametersRequest(
                    workspaceID: workspace.id, ownerName: workspace.ownerName, workspaceName: workspace.name,
                    templateVersionID: parametersVersionID(workspace)
                )
            )
            return
        }
        show(.error, message, description: description)
    }

    func show(_ style: CoderToast.Style, _ text: String, description: String? = nil, action: CoderToast.Action? = nil) {
        toast = CoderToast(style: style, text: text, description: description, action: action)
    }

    /// `/@{owner}/{name}` plus a subpath, for "Open in dashboard".
    public func dashboardURL(_ workspace: Workspace, path: String = "") -> URL {
        var components = URLComponents(url: deploymentURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.path = "/@\(workspace.ownerName)/\(workspace.name)\(path)"
        return components.url ?? deploymentURL
    }
}
