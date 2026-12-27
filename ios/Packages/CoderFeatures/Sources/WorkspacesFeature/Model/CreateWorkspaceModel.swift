import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// The create workspace form (`CreateWorkspacePage.tsx`): a name, a preset,
/// the template's parameters and the external sign-ins it needs.
///
/// As in the parameters form, the values live only in memory.
@MainActor
@Observable
public final class CreateWorkspaceModel: Hashable {
    public enum Phase: Equatable {
        case loading
        case loaded
        case failed
    }

    /// `ExternalAuthPollingState` (`useExternalAuth.ts`).
    public enum SignIn: Equatable {
        case idle
        case waiting
        /// No sign-in after a minute; the user can check again.
        case abandoned
    }

    public enum Blocker: Equatable, Sendable {
        case name
        case invalidName
        case signIn(id: String, name: String)
        case missingParameter(name: String, title: String)
        case invalidParameter(name: String, title: String)
        case form
    }

    public private(set) var template: Template
    public private(set) var phase: Phase = .loading
    public private(set) var error: (any Error)?
    public private(set) var presets: [TemplateVersionPreset] = []
    public private(set) var selectedPresetID: String?
    /// "Show preset parameters".
    public var showsPresetParameters = false
    public private(set) var externalAuth: [TemplateVersionExternalAuth] = []
    public private(set) var signIns: [String: SignIn] = [:]
    public var name = "" {
        didSet { if name != oldValue { submitError = nil } }
    }
    public private(set) var suggestedName = WorkspaceNameGenerator.make()
    public private(set) var isCreating = false
    public private(set) var submitError: (any Error)?
    /// The screen closes and hands it on.
    public private(set) var created: Workspace?
    public let form: ParameterForm

    @ObservationIgnored private let userID: String
    @ObservationIgnored private let deploymentURL: URL
    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var polls: [String: Task<Void, Never>] = [:]

    public init(
        template: Template,
        userID: String,
        deploymentURL: URL,
        service: WorkspacesService,
        cache: QueryCache,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.template = template
        self.userID = userID
        self.deploymentURL = deploymentURL
        self.service = service
        self.cache = cache
        self.sleep = sleep
        form = ParameterForm(
            templateVersionID: template.activeVersionID, ownerID: userID, service: service, creates: true, sleep: sleep, slowSleep: sleep
        )
        form.isForm = { true }
        form.canEdit = { [weak self] in self?.canEdit == true }
    }

    isolated deinit {
        task?.cancel()
        for poll in polls.values { poll.cancel() }
    }

    public nonisolated static func == (lhs: CreateWorkspaceModel, rhs: CreateWorkspaceModel) -> Bool { lhs === rhs }

    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    // MARK: State

    public var canEdit: Bool { phase == .loaded && !isCreating && created == nil }

    /// The web's form, for what this one leaves out: another owner or
    /// template version, and a control the app does not know.
    public var dashboardURL: URL {
        deploymentURL.appending(path: "templates/\(template.organizationName)/\(template.name)/workspace")
    }

    public var needsDashboard: Bool {
        form.parameters.contains { ParameterForm.control($0) == .readOnly }
    }

    /// A preset's parameters stay out of the way unless asked for, or
    /// something is wrong with them (`CreateWorkspacePageView.tsx:845-852`).
    public var rows: [ParameterForm.Row] {
        form.rows.filter { !$0.preset || showsPresetParameters || $0.missingRequired || !$0.diagnostics.isEmpty }
    }

    /// The switch does nothing for a preset that sets no parameter here.
    public var offersPresetParameters: Bool { form.rows.contains(where: \.preset) }

    /// `nameValidator` (`formUtils.ts:119-132`); an empty name says nothing
    /// until the user submits, and submit waits for one.
    public var nameError: String? {
        guard !name.isEmpty else { return nil }
        if name.wholeMatch(of: /[a-zA-Z0-9]+(?:-[a-zA-Z0-9]+)*/) == nil { return L10n.string("create.name.characters") }
        return name.count > Self.maxNameLength ? L10n.format("create.name.tooLong", Self.maxNameLength) : nil
    }

    static let maxNameLength = 32

    public var hasRequiredSignIns: Bool { externalAuth.allSatisfy { $0.optional == true || $0.authenticated } }

    /// `CreateWorkspacePageView.tsx:463-475`.
    public var canSubmit: Bool {
        canEdit && !name.isEmpty && nameError == nil && hasRequiredSignIns && !form.hasUnevaluatedValues && form.isValid
    }

    /// The first thing on the page that keeps the workspace from being created, from top to bottom.
    /// Nil when submission is possible, the form is not editable, or values are
    /// awaiting an evaluation with no evaluation error.
    public var blocker: Blocker? {
        if canSubmit || !canEdit || (form.hasUnevaluatedValues && form.evaluationError == nil) { return nil }
        if form.evaluationError != nil { return .form }
        if name.isEmpty { return .name }
        if nameError != nil { return .invalidName }
        if let auth = externalAuth.first(where: { $0.optional != true && !$0.authenticated }) {
            return .signIn(id: auth.id, name: auth.displayName)
        }
        if form.diagnostics.contains(where: { $0.severity == .error }) { return .form }
        if let row = form.rows.first(where: { row in
            row.missingRequired && form.parameters.contains { parameter in
                parameter.name == row.name && parameter.diagnostics.contains {
                    $0.code == "required" && $0.severity == .error
                }
            }
        }) {
            return .missingParameter(name: row.name, title: row.title)
        }
        if let row = form.rows.first(where: { form.isInvalid($0.name) }) {
            return .invalidParameter(name: row.name, title: row.title)
        }
        return nil
    }

    public var blockerText: String? {
        guard let blocker else { return nil }
        return switch blocker {
        case .name: L10n.string("create.blocker.name")
        case .invalidName: L10n.string("create.blocker.invalidName")
        case .signIn(_, let name): L10n.format("create.blocker.signIn", name)
        case .missingParameter(_, let title): L10n.format("create.blocker.missingParameter", title)
        case .invalidParameter(_, let title): L10n.format("create.blocker.invalidParameter", title)
        case .form: L10n.string("create.blocker.form")
        }
    }

    public var errorText: (title: String, detail: String?)? {
        guard let error else { return nil }
        return (errorMessage(error, fallback: L10n.string("create.loadFailed")), errorDetail(error))
    }

    /// A submit's error, else a failed evaluation's.
    public var formErrorText: (title: String, detail: String?)? {
        if let submitError {
            return (errorMessage(submitError, fallback: L10n.string("create.failed")), errorDetail(submitError))
        }
        guard let evaluationError = form.evaluationError else { return nil }
        return (errorMessage(evaluationError, fallback: L10n.string("parameters.evaluateFailed")), errorDetail(evaluationError))
    }

    // MARK: Load

    public func load() {
        guard task == nil, phase != .loaded else { return }
        phase = .loading
        error = nil
        let templateID = template.id
        let userID = userID
        let service = service
        task = Task { [weak self] in
            do {
                // The list can be older than the template's active version.
                let template = try await service.template(templateID)
                let versionID = template.activeVersionID
                async let presets = service.presets(versionID)
                async let externalAuth = service.externalAuth(versionID, userID)
                async let response = service.evaluateParameters(versionID, userID, [])
                let loaded = try await (presets, externalAuth, response)
                guard let self, !Task.isCancelled else { return }
                self.template = template
                self.form.templateVersionID = versionID
                self.presets = loaded.0
                self.externalAuth = loaded.1
                self.form.start(loaded.2, built: [])
                self.phase = .loaded
                self.selectPreset(loaded.0.first(where: \.isDefault)?.id)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.error = error
                self.phase = .failed
            }
            self?.task = nil
        }
    }

    // MARK: Edit

    public func useSuggestedName() {
        guard canEdit else { return }
        name = suggestedName
        suggestedName = WorkspaceNameGenerator.make()
    }

    /// Nil is the web's "None".
    public func selectPreset(_ id: String?) {
        guard canEdit else { return }
        let preset = presets.first { $0.id == id }
        selectedPresetID = preset?.id
        form.applyPreset(Dictionary((preset?.parameters ?? []).map { ($0.name, $0.value) }) { _, later in later })
    }

    // MARK: External sign-ins

    /// The browser opened the provider's page: asks each second, for a
    /// minute, whether the user is signed in (`useExternalAuth.ts`).
    public func waitForSignIn(_ id: String) {
        polls[id]?.cancel()
        signIns[id] = .waiting
        let sleep = sleep
        polls[id] = Task { [weak self] in
            for _ in 0..<60 {
                do { try await sleep(.seconds(1)) } catch { return }
                await self?.refreshExternalAuth()
                guard !Task.isCancelled, let self else { return }
                if self.signIns[id] != .waiting { return }
            }
            self?.signIns[id] = .abandoned
        }
    }

    /// Also when the app comes back from the browser, as the polls stop
    /// while it is in the background.
    public func refreshExternalAuth() async {
        guard phase == .loaded, !hasRequiredSignIns || signIns.values.contains(.waiting) else { return }
        guard let answer = try? await service.externalAuth(form.templateVersionID, userID) else { return }
        externalAuth = answer
        for auth in answer where auth.authenticated { signIns[auth.id] = .idle }
    }

    // MARK: Submit

    public func submit() {
        guard canSubmit else { return }
        // The tap leaves the tag field first, and the template sees the new tag
        // before the workspace is created.
        form.commitTagDrafts()
        isCreating = true
        submitError = nil
        let name = name
        let selectedPresetID = selectedPresetID
        let form = form
        let userID = userID
        let service = service
        let cache = cache
        // Not cancelled with the screen: the server may already create it.
        Task { [weak self] in
            guard await form.commitTagDraftsAndEvaluate() else {
                self?.isCreating = false
                return
            }
            let request = CreateWorkspaceRequest(
                templateVersionID: form.templateVersionID, name: name,
                richParameterValues: form.buildParameters(), templateVersionPresetID: selectedPresetID
            )
            do {
                let workspace = try await service.createWorkspace(userID, request)
                cache.invalidateWorkspaceListQueries()
                self?.created = workspace
            } catch {
                // The answer can be lost after the server created the workspace.
                cache.invalidateWorkspaceListQueries()
                self?.submitError = error
            }
            self?.isCreating = false
        }
    }
}

/// `generateWorkspaceName` (`modules/workspaces/generateWorkspaceName.ts`):
/// a color, an animal and a number.
enum WorkspaceNameGenerator {
    static let colors = [
        "amber", "aqua", "azure", "beige", "black", "blue", "bronze", "brown", "coral", "cyan", "emerald", "gold", "gray",
        "green", "indigo", "ivory", "jade", "lavender", "lime", "magenta", "maroon", "olive", "orange", "peach", "pink",
        "plum", "purple", "red", "rose", "salmon", "scarlet", "silver", "teal", "turquoise", "violet", "white", "yellow",
    ]
    static let animals = [
        "alpaca", "badger", "bat", "bear", "beaver", "bison", "bobcat", "camel", "cat", "cheetah", "cobra", "crane", "crow",
        "deer", "dolphin", "eagle", "falcon", "ferret", "finch", "fox", "gecko", "goose", "hare", "hawk", "hedgehog",
        "heron", "ibex", "jaguar", "koala", "lemur", "leopard", "lion", "llama", "lynx", "marmot", "mole", "moose", "otter",
        "owl", "panda", "parrot", "penguin", "puffin", "rabbit", "raccoon", "raven", "seal", "shark", "sparrow", "swan",
        "tiger", "toucan", "turtle", "walrus", "whale", "wolf", "wombat", "zebra",
    ]

    static func make() -> String {
        "\(colors.randomElement() ?? "blue")-\(animals.randomElement() ?? "fox")-\(Int.random(in: 0...99))"
    }
}
