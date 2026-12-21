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

    /// The control a parameter's `form_type` maps to (`DynamicParameter.tsx:246-470`).
    public enum Control: Equatable, Sendable {
        case text(masked: Bool)
        case number(min: Int?, max: Int?)
        case textArea(masked: Bool)
        case dropdown([PreviewParameterOption])
        case radio([PreviewParameterOption])
        case toggle
        case checkbox(label: String)
        case slider(min: Int, max: Int)
        /// A JSON string array of options (`MultiSelectCombobox`).
        case multiSelect([PreviewParameterOption])
        /// A JSON string array of free text (`TagInput`).
        case tags
        /// `form_type: error`: the parameter's diagnostics take its place.
        case error
        /// A form type the app does not know.
        case readOnly
    }

    /// One parameter as `DynamicParameter.tsx` labels it.
    public struct Row: Identifiable, Equatable, Sendable {
        public var name: String
        public var title: String
        public var required: Bool
        public var description: String
        /// The value as shown: an option's name in place of its value, empty
        /// when the form has none.
        public var value: String
        /// The value the form holds and submits.
        public var rawValue: String
        /// `styling.mask_input`: the value is never shown or spoken.
        public var masked: Bool
        public var immutable: Bool
        public var ephemeral: Bool
        public var control: Control
        public var placeholder: String
        /// The field takes no input: immutable, styled disabled, or the form
        /// is not editable now.
        public var disabled: Bool
        /// The server's `required` diagnostic, shown as a badge.
        public var missingRequired: Bool
        /// The other diagnostics, shown under the field.
        public var diagnostics: [FriendlyDiagnostic]

        public var id: String { name }

        /// What VoiceOver reads for the label: the title, then the badges
        /// and the description.
        public var accessibilityTitle: String {
            [
                title,
                required ? L10n.string("parameters.required") : nil,
                immutable ? L10n.string("parameters.immutable") : nil,
                ephemeral ? L10n.string("parameters.ephemeral") : nil,
                description.isEmpty ? nil : description,
            ]
            .compactMap(\.self)
            .joined(separator: ", ")
        }

        /// What VoiceOver reads for the value.
        public var accessibilityValue: String {
            if masked { return L10n.string("parameters.hiddenValue") }
            return value.isEmpty ? L10n.string("parameters.noValue") : value
        }
    }

    public nonisolated let workspaceID: String
    public let dashboardURL: URL
    public private(set) var phase: Phase = .loading
    public private(set) var error: (any Error)?
    /// The latest evaluation's form-wide diagnostics.
    public private(set) var diagnostics: [FriendlyDiagnostic] = []
    public private(set) var submission: Submission?
    /// A submit's error, shown above the form.
    public private(set) var submitError: (any Error)?
    /// The latest evaluation failed; the next change sends another.
    public private(set) var evaluationError: (any Error)?
    /// "Restart your workspace?" is on screen.
    public var confirmingRestart = false
    /// The submit ended: the screen closes, as the web navigates back.
    public private(set) var finished = false
    /// The name of the template version the form edits, read only when it
    /// is not the latest build's.
    public private(set) var templateVersionName: String?
    /// Text typed into a tag field and not yet a tag, by parameter name.
    public private(set) var tagDrafts: [String: String] = [:]

    /// Sorted by `order` (`WorkspaceParametersPage.tsx:268-274`).
    private var parameters: [PreviewParameter] = []
    private var values: [String: String] = [:]

    @ObservationIgnored private let workspace: Workspace
    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let actions: WorkspaceActionsModel?
    @ObservationIgnored private let permissions: @MainActor () -> AuthorizationResponse?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let requestedVersionID: String?
    @ObservationIgnored private var templateVersionID: String
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var evaluation: Task<Void, Never>?
    /// Names the user or the build set; a response leaves their values alone
    /// (`WorkspaceParametersPageView.tsx:102-127`, `useSyncFormParameters.ts`).
    @ObservationIgnored private var editedNames: Set<String> = []
    /// The newest evaluation sent. The evaluate endpoint answers every
    /// request with id 0 (`coderd/parameters.go:125-139`), so each request
    /// keeps its own number and a response to an older one is dropped.
    @ObservationIgnored private var latestRequest = 0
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
        templateVersionID = workspace.latestBuild.templateVersionID
        self.service = service
        self.dashboardURL = dashboardURL
        self.actions = actions
        self.permissions = permissions
        self.sleep = sleep
    }

    isolated deinit {
        task?.cancel()
        debounce?.cancel()
        evaluation?.cancel()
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
        guard isForm, let actions, phase == .loaded, submission == nil else { return false }
        let current = current
        guard actions.sequences[current.id] == nil, actions.inFlight[current.id] == nil else { return false }
        return actions.abilities(current).canAcceptJobs
    }

    public var rows: [Row] {
        let canEdit = canEdit
        return parameters.map { row($0, canEdit: canEdit) }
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
        guard canEdit, !parameters.isEmpty, !hasUnevaluatedValues else { return false }
        guard !diagnostics.contains(where: { $0.severity == .error }) else { return false }
        guard !parameters.contains(where: { $0.diagnostics.contains { $0.severity == .error } }) else { return false }
        return parameters.allSatisfy { Self.passesValidation($0, value: values[$0.name] ?? "") }
    }

    /// "Workspace update blocked" (`WorkspaceParametersPageView.tsx:151-197`):
    /// an immutable parameter has a diagnostic, which the user cannot fix.
    public var isBlocked: Bool {
        parameters.contains { !$0.mutable && !$0.diagnostics.isEmpty }
    }

    /// "Updating to template version v13." when the form edits a version
    /// other than the latest build's.
    public var versionNote: String? {
        guard templateVersionID != workspace.latestBuild.templateVersionID, let templateVersionName else { return nil }
        return L10n.format("parameters.updatingTo", templateVersionName)
    }

    /// A mutable parameter the app cannot edit yet keeps the dashboard link.
    public var needsDashboard: Bool {
        !isForm || parameters.contains { $0.mutable && Self.control($0) == .readOnly }
    }

    /// `hasUnsyncedParameters`: a debounce or a request is still pending.
    private var hasUnevaluatedValues: Bool {
        values.contains { name, value in
            guard let parameter = parameters.first(where: { $0.name == name }) else { return true }
            return value != Self.validValue(parameter.value)
        }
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
        guard let evaluationError else { return nil }
        return (errorMessage(evaluationError, fallback: L10n.string("parameters.evaluateFailed")), errorDetail(evaluationError))
    }

    // MARK: Load

    public func load() {
        guard task == nil else { return }
        if case .loaded = phase { return }
        phase = .loading
        error = nil
        templateVersionID = resolvedTemplateVersionID()
        let service = service
        let buildID = workspace.latestBuild.id
        let versionID = templateVersionID
        let ownerID = workspace.ownerID
        latestRequest += 1
        let request = latestRequest
        let readsVersion = versionID != workspace.latestBuild.templateVersionID
        task = Task { [weak self] in
            do {
                async let readName = readsVersion ? Self.versionName(versionID, service: service) : nil
                let built = try await service.buildParameters(buildID)
                let response = try await service.evaluateParameters(versionID, ownerID, built)
                let name = await readName
                guard let self, !Task.isCancelled, request == self.latestRequest else { return }
                self.templateVersionName = name
                self.start(response, built: built)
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

    /// `getInitialParameterValues` (`DynamicParameter.tsx:665-692`): the
    /// build's value where it is still a valid option, else the evaluation's;
    /// an ephemeral parameter always starts from the evaluation's.
    private func start(_ response: DynamicParametersResponse, built: [WorkspaceBuildParameter]) {
        let parameters = Self.sorted(response.parameters)
        let builtValues = Dictionary(built.map { ($0.name, $0.value) }) { _, later in later }
        values = Dictionary(parameters.map { parameter in
            guard !parameter.ephemeral, let value = builtValues[parameter.name], Self.isValidOption(value, parameter) else {
                return (parameter.name, Self.validValue(parameter.value))
            }
            return (parameter.name, value)
        }) { _, later in later }
        editedNames = Set(built.map(\.name))
        self.parameters = parameters
        diagnostics = response.diagnostics
        phase = .loaded
    }

    // MARK: Edit

    public func value(_ name: String) -> String { values[name] ?? "" }

    /// The user changed a field: marked edited before its value changes, so
    /// a response arriving in between cannot write over it, then evaluated
    /// after 500 ms for typed fields and at once for the rest
    /// (`WorkspaceParametersPageView.tsx:78-127`).
    public func setValue(_ value: String, for name: String) {
        guard canEdit, let parameter = parameters.first(where: { $0.name == name }),
              parameter.mutable, parameter.styling.disabled != true else { return }
        editedNames.insert(name)
        values[name] = value
        debounce?.cancel()
        let typed = parameter.formType == "input" || parameter.formType == "textarea"
        let sleep = sleep
        debounce = Task { [weak self] in
            if typed {
                do { try await sleep(.milliseconds(500)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.evaluate()
        }
    }

    private func evaluate() {
        latestRequest += 1
        let request = latestRequest
        let inputs = values.sorted { $0.key < $1.key }.map { WorkspaceBuildParameter(name: $0.key, value: $0.value) }
        let service = service
        let versionID = templateVersionID
        let ownerID = workspace.ownerID
        // A newer request makes the older one's answer useless; cancelling
        // it saves the round trip a slider drag would otherwise queue.
        evaluation?.cancel()
        evaluation = Task { [weak self] in
            do {
                let response = try await service.evaluateParameters(versionID, ownerID, inputs)
                guard let self, request == self.latestRequest else { return }
                self.evaluationError = nil
                self.apply(response)
            } catch {
                guard let self, !Task.isCancelled, request == self.latestRequest else { return }
                self.evaluationError = error
            }
        }
    }

    /// `useSyncFormParameters`: the response's parameters replace the
    /// list; an edited value stays, any other takes the response's.
    func apply(_ response: DynamicParametersResponse) {
        let parameters = Self.sorted(response.parameters)
        values = Dictionary(parameters.map { parameter in
            if editedNames.contains(parameter.name), let value = values[parameter.name] { return (parameter.name, value) }
            return (parameter.name, Self.validValue(parameter.value))
        }) { _, later in later }
        self.parameters = parameters
        diagnostics = response.diagnostics
    }

    // MARK: Lists

    /// `parseStringArrayValue` (`DynamicParameter.tsx:585-603`): a value
    /// that is no JSON array is empty, and its diagnostic says why.
    static func listValues(_ raw: String) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(raw.utf8))) ?? []
    }

    /// `JSON.stringify` of the values: slashes stay as they are.
    static func listValue(_ values: [String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(values)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// A multi-select option tapped: chosen ones go, others join at the end.
    public func toggleOption(_ value: String, for name: String) {
        var values = Self.listValues(self.value(name))
        if let index = values.firstIndex(of: value) { values.remove(at: index) } else { values.append(value) }
        setValue(Self.listValue(values), for: name)
    }

    /// A tag typed into a tag-select. Unlike the web's `TagInput`, an empty
    /// or repeated tag is not added (DECISIONS P36).
    public func addTag(_ text: String, for name: String) {
        let tag = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var values = Self.listValues(value(name))
        guard !tag.isEmpty, !values.contains(tag) else { return }
        values.append(tag)
        setValue(Self.listValue(values), for: name)
    }

    /// A tag field's text: each part before a "," becomes a tag, and what
    /// follows stays in the field.
    public func setTagDraft(_ text: String, for name: String) {
        tagDrafts[name] = text.contains(",") ? takeTags(from: text, for: name) : text
    }

    /// Return or leaving the field: the text becomes a tag.
    public func commitTagDraft(for name: String) {
        guard let draft = tagDrafts.removeValue(forKey: name) else { return }
        addTag(draft, for: name)
    }

    /// The field's text after a ",": each part before the last comma is a
    /// tag, and what follows stays in the field.
    private func takeTags(from draft: String, for name: String) -> String {
        var parts = draft.components(separatedBy: ",")
        let rest = parts.removeLast()
        parts.forEach { addTag($0, for: name) }
        return rest
    }

    public func removeListValue(_ value: String, for name: String) {
        setValue(Self.listValue(Self.listValues(self.value(name)).filter { $0 != value }), for: name)
    }

    // MARK: Submit

    /// `handleSubmit` (`WorkspaceParametersPage.tsx:237-266`): only mutable
    /// parameters are sent; a running workspace asks before it restarts.
    public func submit() {
        guard canSubmit else { return }
        // A tap on the button does not end editing on iOS, as clicking it
        // blurs the web's `TagInput` first, so text still being typed in a
        // tag field is added here, before the confirmation and the build.
        for name in tagDrafts.keys.sorted() { commitTagDraft(for: name) }
        let submitted = parameters.filter(\.mutable).map { WorkspaceBuildParameter(name: $0.name, value: values[$0.name] ?? "") }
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
        submission = restart ? .restarting : .starting
        submitError = nil
        let workspace = current
        let versionID = templateVersionID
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

    // MARK: Rows

    private func row(_ parameter: PreviewParameter, canEdit: Bool) -> Row {
        let raw = values[parameter.name] ?? Self.validValue(parameter.value)
        let control = isForm ? Self.control(parameter) : .readOnly
        return Row(
            name: parameter.name,
            title: parameter.displayName.isEmpty ? parameter.name : parameter.displayName,
            required: parameter.required,
            description: parameter.description,
            value: Self.displayValue(raw, parameter: parameter),
            rawValue: raw,
            masked: parameter.styling.maskInput == true,
            immutable: !parameter.mutable,
            ephemeral: parameter.ephemeral,
            control: control,
            placeholder: parameter.styling.placeholder ?? "",
            disabled: !canEdit || !parameter.mutable || parameter.styling.disabled == true || control == .readOnly,
            missingRequired: parameter.diagnostics.contains { $0.code == "required" },
            diagnostics: parameter.diagnostics.filter { $0.code != "required" }
        )
    }

    static func control(_ parameter: PreviewParameter) -> Control {
        let validation = parameter.validations.first
        let masked = parameter.styling.maskInput == true
        switch parameter.formType {
        case "input":
            // Only text can be masked (`DynamicParameter.tsx:269-273`).
            return parameter.type == "number" ? .number(min: validation?.min, max: validation?.max) : .text(masked: masked)
        case "textarea": return .textArea(masked: masked)
        case "dropdown": return .dropdown(parameter.options)
        case "radio": return .radio(parameter.options)
        case "switch": return .toggle
        case "checkbox": return .checkbox(label: parameter.styling.label ?? "")
        case "slider": return .slider(min: validation?.min ?? 0, max: validation?.max ?? 100)
        case "multi-select": return .multiSelect(parameter.options)
        case "tag-select": return .tags
        case "error": return .error
        default: return .readOnly
        }
    }

    private static func sorted(_ parameters: [PreviewParameter]) -> [PreviewParameter] {
        parameters.enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }

    private static func validValue(_ value: NullHCLString) -> String { value.valid ? value.value : "" }

    /// `isValidParameterOption` (`DynamicParameter.tsx:698-733`).
    private static func isValidOption(_ value: String, _ parameter: PreviewParameter) -> Bool {
        let valid = Set(parameter.options.map(\.value.value))
        if parameter.formType == "multi-select" {
            guard let list = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) else { return false }
            return !valid.isEmpty && list.contains { valid.contains($0) }
        }
        return valid.isEmpty || valid.contains(value)
    }

    /// `useValidationSchemaForDynamicParameters` (`DynamicParameter.tsx:735-864`)
    /// without the monotonic check, which the page does not run either. Like
    /// the web it only holds the submit back: the evaluation reports the
    /// same failure as a diagnostic, and that is what the field shows.
    static func passesValidation(_ parameter: PreviewParameter, value: String) -> Bool {
        switch parameter.type {
        case "number":
            // JavaScript's `Number`: blank is 0, and text that is no number
            // fails no comparison.
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let number = trimmed.isEmpty ? 0 : Double(trimmed) ?? .nan
            if let min = parameter.validations.first(where: { $0.min != nil })?.min, number < Double(min) { return false }
            if let max = parameter.validations.first(where: { $0.max != nil })?.max, number > Double(max) { return false }
            return true
        case "string":
            guard let regex = parameter.validations.first(where: { !($0.regex ?? "").isEmpty })?.regex, !value.isEmpty else { return true }
            return value.range(of: regex, options: .regularExpression) != nil
        default:
            return true
        }
    }

    /// Options show their names; a multi-select's JSON array shows each.
    private static func displayValue(_ raw: String, parameter: PreviewParameter) -> String {
        let values: [String] = if parameter.formType == "multi-select" || parameter.formType == "tag-select",
                                  let list = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) {
            list
        } else {
            [raw]
        }
        let names = values.map { value in
            parameter.options.first { $0.value.value == value }?.name ?? value
        }
        return names.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
