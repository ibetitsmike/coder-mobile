import CoderModels
import Foundation
import QueryCache

/// The new chat page without the page, for Siri and Shortcuts. It drives a `NewChatModel` through its loads,
/// so a chat started by voice sends the same request as the composer: the
/// remembered organization, workspace, model, effort and MCP servers.
@MainActor
public enum QuickChat {
    /// What a voice request can choose; anything nil keeps the composer's
    /// current choice.
    public struct Choices: Sendable, Equatable {
        public var workspaceID: String?
        public var project: ChatProject?
        public var modelID: String?

        public init(workspaceID: String? = nil, project: ChatProject? = nil, modelID: String? = nil) {
            self.workspaceID = workspaceID
            self.project = project
            self.modelID = modelID
        }
    }

    /// The choices the composer offers right now.
    public struct Options: Sendable {
        public var workspaces: [Workspace]
        public var projects: [ChatProject]
        public var models: [ModelSelectorOption]
    }

    public enum Failure: Error, Equatable {
        /// No organization lets the user create chats.
        case denied
        /// The workspace, project or model is not offered to this user.
        case unavailable
        /// The page's loads did not settle in time.
        case timedOut
        /// A load or the create failed, with the message the page shows.
        case failed(String)

        public var message: String {
            switch self {
            case .denied: L10n.string("quickChat.error.denied")
            case .unavailable: L10n.string("quickChat.error.unavailable")
            case .timedOut: L10n.string("quickChat.error.timedOut")
            case .failed(let message): message
            }
        }
    }

    /// Creates the chat with `prompt` and returns it.
    public static func create(
        prompt: String,
        choices: Choices = Choices(),
        service: NewChatService,
        cache: QueryCache,
        storage: DraftStorage = .userDefaults,
        timeout: Duration = .seconds(20)
    ) async throws(Failure) -> Chat {
        let model = NewChatModel(service: service, cache: cache, storage: storage.readOnly, entryProject: choices.project)
        try await withLoadedPage(model, timeout: timeout, waitsForWorkspaces: choices.workspaceID != nil) { () throws(Failure) in
            if let project = choices.project, model.selectedProject?.id != project.id { throw .unavailable }
            if let workspaceID = choices.workspaceID {
                guard let workspace = model.workspaceOptions.first(where: { $0.id == workspaceID }) else { throw .unavailable }
                if model.selectedWorkspaceID != workspace.id { model.toggleWorkspace(workspace) }
            }
            if let modelID = choices.modelID {
                guard model.modelOptions.contains(where: { $0.id == modelID }) else { throw .unavailable }
                model.selectModel(modelID)
            }
        }
        // A prefilled prompt replaces the stored draft, chips included
        // (`useEmptyStateDraft`, `AgentCreateForm.tsx:130-147`).
        model.text = prompt
        model.chips = []
        if let chat = await model.send() { return chat }
        if let createError = model.createError { throw .failed(createError.message) }
        if let notice = model.notice { throw .failed(notice.text) }
        throw .failed(L10n.string("composer.error.unexpected"))
    }

    /// The workspaces, projects and models the composer offers.
    public static func options(
        service: NewChatService,
        cache: QueryCache,
        storage: DraftStorage = .userDefaults,
        timeout: Duration = .seconds(20)
    ) async throws(Failure) -> Options {
        let model = NewChatModel(service: service, cache: cache, storage: storage.readOnly)
        try await withLoadedPage(model, timeout: timeout, waitsForProjects: true, waitsForWorkspaces: true) {}
        return Options(workspaces: model.workspaceOptions, projects: model.projectOptions, models: model.modelOptions)
    }

    /// Runs the page's loads, as the view's tasks do, and calls `body` once
    /// the form is ready; the loads stop when it returns.
    private static func withLoadedPage(
        _ model: NewChatModel,
        timeout: Duration,
        waitsForProjects: Bool = false,
        waitsForWorkspaces: Bool = false,
        _ body: () throws(Failure) -> Void
    ) async throws(Failure) {
        let page = Task { await model.load() }
        var organization: Task<Void, Never>?
        defer {
            page.cancel()
            organization?.cancel()
        }
        let deadline = ContinuousClock.now + timeout
        while true {
            if organization == nil, model.isOrganizationSettled {
                if model.isDenied { throw .denied }
                organization = Task { await model.loadOrganization() }
            }
            if let error = loadError(model) { throw .failed(error) }
            if organization != nil, !model.isModelCatalogLoading, model.modelOptions.isEmpty { throw .failed(L10n.string("quickChat.error.noModels")) }
            if organization != nil, !model.isInputDisabled, !(waitsForProjects && model.isProjectsLoading),
               !(waitsForWorkspaces && model.isWorkspacesLoading) { break }
            guard ContinuousClock.now < deadline, !Task.isCancelled else { throw .timedOut }
            try? await Task.sleep(for: .milliseconds(20))
        }
        try body()
    }

    /// Counts a query error only while that query has no data. The web form
    /// shows its alert beside cached data but gates Send on
    /// `data === undefined` (`AgentCreateForm.tsx:390-391, 433-434, 532-533`), and a
    /// request made outside the page has no alert to show.
    private static func loadError(_ model: NewChatModel) -> String? {
        (model.permittedOrganizationsData == nil ? model.permissionsError : nil)
            ?? (model.workspaces == nil ? model.workspacesError : nil)
            ?? (model.modelCatalog == nil ? model.modelsError : nil)
            ?? (model.isOverridesUnresolved ? model.overridesError : nil)
            ?? model.mcpServersError
    }
}

extension DraftStorage {
    /// Reads through and drops every write, so a request made outside the
    /// page leaves the page's draft and remembered choices as they were.
    var readOnly: DraftStorage {
        DraftStorage(read: read, write: { _, _ in })
    }
}
