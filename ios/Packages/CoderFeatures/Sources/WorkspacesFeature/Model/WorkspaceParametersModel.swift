import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// The workspace's parameters (`WorkspaceParametersPage.tsx`): the latest
/// build's values evaluated against the template version, as a form for a
/// user with `updateWorkspace` and read-only for anyone else (DECISIONS P33).
///
/// The form's values live only in this model and in the submit's task;
/// nothing writes them to disk or to a log, masked or not.
@MainActor
@Observable
public final class WorkspaceParametersModel: Identifiable, Hashable {
    public enum Phase: Equatable {
        case loading
        case loaded
        case failed
    }

    /// The submit in flight, named as the web's button names it.
    public enum Submission: Equatable {
        /// A restart, "Stopping workspace" all the way, as on the web.
        case restarting
        case starting
    }

    public nonisolated let workspaceID: String
    public let dashboardURL: URL
    public private(set) var phase: Phase = .loading
    public private(set) var error: (any Error)?
    public private(set) var submission: Submission?
    /// A tag typed last is evaluated before the submit goes on.
    public private(set) var isEvaluatingSubmit = false
    /// A submit's error, shown above the form.
    public private(set) var submitError: (any Error)?
    /// "Restart your workspace?" is on screen.
    public var confirmingRestart = false
    /// The submit ended: the screen closes, as the web navigates back.
    public private(set) var finished = false
    /// The name of the template version the form edits, read only when it
    /// is not the latest build's.
    public private(set) var templateVersionName: String?
    public let form: ParameterForm

    @ObservationIgnored private let workspace: Workspace
    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let actions: WorkspaceActionsModel?
    @ObservationIgnored private let permissions: @MainActor () -> AuthorizationResponse?
    @ObservationIgnored private let requestedVersionID: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pendingRestart: [WorkspaceBuildParameter] = []
    @ObservationIgnored private var submitLeftStopped = false

    /// `actions` and `permissions` make the screen a form; without them it
    /// stays read-only. `requestedVersionID` is the web's
    /// `?templateVersionId=`: a form on a newer version is an update.
    public init(
        workspace: Workspace,
        service: WorkspacesService,
        dashboardURL: URL,
        actions: WorkspaceActionsModel? = nil,
        permissions: @escaping @MainActor () -> AuthorizationResponse? = { nil },
        requestedVersionID: String? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        workspaceID = workspace.id
        self.workspace = workspace
        self.requestedVersionID = requestedVersionID
        self.service = service
        self.dashboardURL = dashboardURL
        self.actions = actions
        self.permissions = permissions
        form = ParameterForm(
            templateVersionID: workspace.latestBuild.templateVersionID, ownerID: workspace.ownerID, service: service, sleep: sleep
        )
        form.isForm = { [weak self] in self?.isForm == true }
        form.canEdit = { [weak self] in self?.canEdit == true }
    }

    isolated deinit {
        task?.cancel()
    }

    public nonisolated var id: String { workspaceID }

    public nonisolated static func == (lhs: WorkspaceParametersModel, rhs: WorkspaceParametersModel) -> Bool { lhs === rhs }

    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    // MARK: State

    /// The workspace as the cache holds it now, else as it was opened.
    private var current: Workspace {
        actions?.cache.data(.workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name), as: Workspace.self) ?? workspace
    }

    /// The user may change this workspace's parameters.
    public var isForm: Bool {
        actions != nil && permissions()?[AuthorizationRequest.WorkspacePermission.updateWorkspace] == true
    }

    /// The form takes input now: loaded, nothing submitting, and the
    /// workspace can take a build.
    public var canEdit: Bool {
        guard isForm, let actions, phase == .loaded, submission == nil, !isEvaluatingSubmit else { return false }
        let current = current
        guard actions.sequences[current.id] == nil, actions.inFlight[current.id] == nil else { return false }
        return actions.abilities(current).canAcceptJobs
    }

    /// A build that was asked for goes on without the screen.
    public var asksBeforeLeaving: Bool {
        isForm && submission == nil && !finished && form.hasEdits
    }

    /// The web's button label (`WorkspaceParametersPage.tsx:287-294`).
    public var submitLabel: String {
        switch submission {
        case .restarting: L10n.string("parameters.submit.stopping")
        case .starting: L10n.string("parameters.submit.starting")
        case nil: L10n.string(current.latestBuild.status == .running ? "parameters.submit.restart" : "parameters.submit.start")
        }
    }

    /// `WorkspaceParametersPageView.tsx:296-311`: values the server has
    /// evaluated, no error diagnostic, and every value passing its
    /// validation.
    public var canSubmit: Bool {
        canEdit && !form.parameters.isEmpty && !form.hasUnevaluatedValues && form.isValid
    }

    /// "Workspace update blocked" (`WorkspaceParametersPageView.tsx:151-197`):
    /// an immutable parameter has a diagnostic, which the user cannot fix.
    public var isBlocked: Bool {
        form.parameters.contains { !$0.mutable && !$0.diagnostics.isEmpty }
    }

    /// "Updating to template version v13." when the form edits a version
    /// other than the latest build's.
    public var versionNote: String? {
        guard form.templateVersionID != workspace.latestBuild.templateVersionID, let templateVersionName else { return nil }
        return L10n.format("parameters.updatingTo", templateVersionName)
    }

    /// A mutable parameter the app cannot edit yet keeps the dashboard link.
    public var needsDashboard: Bool {
        !isForm || form.parameters.contains { $0.mutable && ParameterForm.control($0) == .readOnly }
    }

    /// The server's message and detail when it sent them, as `ErrorAlert` shows.
    public var errorText: (title: String, detail: String?)? {
        guard let error else { return nil }
        return (errorMessage(error, fallback: L10n.string("parameters.loadFailed")), errorDetail(error))
    }

    /// A submit's error, else a failed evaluation's.
    public var formErrorText: (title: String, detail: String?)? {
        if let submitError {
            let stopped = submitLeftStopped ? L10n.string("error.leftStopped") : nil
            let detail = [errorDetail(submitError), stopped].compactMap(\.self).joined(separator: "\n")
            return (errorMessage(submitError, fallback: L10n.format("error.build", workspace.name)), detail.isEmpty ? nil : detail)
        }
        guard let evaluationError = form.evaluationError else { return nil }
        return (errorMessage(evaluationError, fallback: L10n.string("parameters.evaluateFailed")), errorDetail(evaluationError))
    }

    // MARK: Load

    public func load() {
        guard task == nil else { return }
        if case .loaded = phase { return }
        phase = .loading
        error = nil
        let versionID = resolvedTemplateVersionID()
        form.templateVersionID = versionID
        let service = service
        let buildID = workspace.latestBuild.id
        let ownerID = workspace.ownerID
        let readsVersion = versionID != workspace.latestBuild.templateVersionID
        task = Task { [weak self] in
            do {
                async let readName = readsVersion ? Self.versionName(versionID, service: service) : nil
                let built = try await service.buildParameters(buildID)
                let response = try await service.evaluateParameters(versionID, ownerID, built)
                let name = await readName
                guard let self, !Task.isCancelled else { return }
                self.templateVersionName = name
                self.form.start(response, built: built)
                self.phase = .loaded
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.error = error
                self.phase = .failed
            }
            self?.task = nil
        }
    }

    /// The note is a nicety: a failed read leaves it out.
    private nonisolated static func versionName(_ versionID: String, service: WorkspacesService) async -> String? {
        try? await service.templateVersion(versionID).name
    }

    public func retry() {
        task?.cancel()
        task = nil
        phase = .loading
        load()
    }

    /// `resolveTemplateVersionId` (`WorkspaceParametersPage.tsx:31-52`): a
    /// user who must stay on the active version edits against it, whatever
    /// was asked for. The web's warning for a form on another version
    /// (`WorkspaceParametersPageView.tsx:69-76`) can therefore never show,
    /// and the app leaves it out (DECISIONS P34).
    private func resolvedTemplateVersionID() -> String {
        let canChangeVersions = permissions()?[AuthorizationRequest.WorkspacePermission.updateWorkspaceVersion] == true
        if workspace.templateRequireActiveVersion, !canChangeVersions { return workspace.templateActiveVersionID }
        return requestedVersionID ?? workspace.latestBuild.templateVersionID
    }

    // MARK: Submit

    /// `handleSubmit` (`WorkspaceParametersPage.tsx:237-266`): only mutable
    /// parameters are sent; a running workspace asks before it restarts.
    public func submit() {
        guard canSubmit else { return }
        // A tap on the button does not end editing on iOS, as clicking it
        // blurs the web's `TagInput` first, so text still being typed in a
        // tag field is added here, before the confirmation and the build.
        // The template then sees the tag first.
        form.commitTagDrafts()
        if !form.hasUnevaluatedValues {
            continueSubmit()
            return
        }
        isEvaluatingSubmit = true
        let form = form
        Task { [weak self] in
            let evaluated = await form.commitTagDraftsAndEvaluate()
            guard let self else { return }
            self.isEvaluatingSubmit = false
            if evaluated { self.continueSubmit() }
        }
    }

    private func continueSubmit() {
        guard canEdit else { return }
        let submitted = form.buildParameters { $0.mutable }
        if current.latestBuild.status == .running {
            pendingRestart = submitted
            confirmingRestart = true
        } else {
            run(submitted, restart: false)
        }
    }

    public func confirmRestart() {
        confirmingRestart = false
        let submitted = pendingRestart
        pendingRestart = []
        guard canEdit else { return }
        run(submitted, restart: true)
    }

    public func cancelRestart() {
        confirmingRestart = false
        pendingRestart = []
    }

    private func run(_ submitted: [WorkspaceBuildParameter], restart: Bool) {
        guard let actions else { return }
        guard !actions.isOffline else { actions.show(.error, L10n.string("offline.action")); return }
        submission = restart ? .restarting : .starting
        submitError = nil
        let workspace = current
        let versionID = form.templateVersionID
        // Not cancelled with the screen: the build goes on once asked for.
        Task { [weak self] in
            let outcome = await actions.submitParameters(submitted, workspace: workspace, templateVersionID: versionID, restart: restart)
            guard let self else {
                if case .failed(let error, let leftStopped) = outcome {
                    actions.reportParametersFailure(error, workspace: workspace, leftStopped: leftStopped)
                }
                return
            }
            self.submission = nil
            switch outcome {
            case .started, .stopCanceled:
                self.finished = true
            case .failed(let error, let leftStopped):
                self.submitLeftStopped = leftStopped
                self.submitError = error
            }
        }
    }
}
